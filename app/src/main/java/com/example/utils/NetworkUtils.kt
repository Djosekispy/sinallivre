package com.example.utils

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.util.Log
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.util.Locale

/**
 * Utilitários de rede para obter o endereço IP local Wi-Fi, hotspot, broadcast
 * e associar sockets UDP/TCP à interface Wi-Fi/Hotspot activa.
 */
object NetworkUtils {

    private const val TAG = "NetworkUtils"

    private val EXCLUDED_INTERFACE_PREFIXES = listOf(
        "rmnet", "ccmni", "pdp", "seth", "clat", "v4-", "tun", "tap", "ppp", "dummy", "lo"
    )

    private val PREFERRED_WIFI_PREFIXES = listOf(
        "wlan", "ap", "softap", "swlan", "wifi", "eth", "rndis"
    )

    internal fun isExcludedInterface(name: String?): Boolean {
        val lower = name?.lowercase(Locale.US) ?: return false
        return EXCLUDED_INTERFACE_PREFIXES.any { lower.startsWith(it) }
    }

    internal fun isPreferredWifiOrHotspotInterface(name: String?): Boolean {
        val lower = name?.lowercase(Locale.US) ?: return false
        return PREFERRED_WIFI_PREFIXES.any { lower.startsWith(it) }
    }

    /**
     * Devolve o endereço IPv4 local preferindo sempre interfaces Wi-Fi / Hotspot
     * e ignorando interfaces móveis (rmnet) ou VPN (tun).
     */
    fun getLocalIpAddress(context: Context): String {
        val wifiManager = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        if (wifiManager != null) {
            @Suppress("DEPRECATION")
            val ip = wifiManager.connectionInfo.ipAddress
            if (ip != 0) {
                return String.format(
                    Locale.US,
                    "%d.%d.%d.%d",
                    ip and 0xff,
                    ip shr 8 and 0xff,
                    ip shr 16 and 0xff,
                    ip shr 24 and 0xff
                )
            }
        }

        return findBestLocalIpv4Address()?.hostAddress ?: "0.0.0.0"
    }

    private fun findBestLocalIpv4Address(): Inet4Address? {
        return try {
            val interfaces = NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
                .filter { !it.isLoopback && it.isUp && !isExcludedInterface(it.name) }
                .sortedByDescending { isPreferredWifiOrHotspotInterface(it.name) }

            for (networkInterface in interfaces) {
                for (address in networkInterface.inetAddresses) {
                    if (!address.isLoopbackAddress && address is Inet4Address) {
                        val ip = address.hostAddress
                        if (ip != null && !ip.startsWith("127.")) {
                            return address
                        }
                    }
                }
            }
            null
        } catch (e: Exception) {
            Log.w(TAG, "Erro ao obter IPv4 local: ${e.message}")
            null
        }
    }

    /**
     * Obtém o endereço de Broadcast da sub-rede Wi-Fi / Hotspot activa (ex: 192.168.1.255)
     * para transmitir para múltiplos receptores ao mesmo tempo, ignorando redes móveis/VPN.
     */
    fun getBroadcastIpAddress(context: Context): String {
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
                .filter { !it.isLoopback && it.isUp && !isExcludedInterface(it.name) }
                .sortedByDescending { isPreferredWifiOrHotspotInterface(it.name) }

            for (networkInterface in interfaces) {
                for (interfaceAddr in networkInterface.interfaceAddresses) {
                    val addr = interfaceAddr.address
                    val broadcast = interfaceAddr.broadcast
                    if (addr is Inet4Address && !addr.isLoopbackAddress && broadcast is Inet4Address) {
                        val bIp = broadcast.hostAddress
                        if (!bIp.isNullOrBlank() && !bIp.startsWith("127.")) {
                            return bIp
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }

        val local = getLocalIpAddress(context)
        val parts = local.split(".")
        return if (parts.size == 4 && local != "0.0.0.0") {
            "${parts[0]}.${parts[1]}.${parts[2]}.255"
        } else {
            "255.255.255.255"
        }
    }

    /**
     * Procura a rede Wi-Fi activa no ConnectivityManager.
     */
    fun findWifiNetwork(context: Context): Network? {
        return try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return null
            @Suppress("DEPRECATION")
            cm.allNetworks.firstOrNull { network ->
                val caps = cm.getNetworkCapabilities(network)
                caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Erro ao procurar rede Wi-Fi: ${e.message}")
            null
        }
    }

    /**
     * Encontra o endereço IPv4 local da interface Wi-Fi/Hotspot que pertence à mesma sub-rede /24
     * que um dos IPs de destino (útil especialmente quando o telemóvel emissor é o Hotspot).
     */
    internal fun findMatchingLocalIpv4(targetIps: List<String>): Inet4Address? {
        if (targetIps.isEmpty()) return null
        val targetPrefixes = targetIps.mapNotNull { ip ->
            val parts = ip.trim().split(".")
            if (parts.size == 4) "${parts[0]}.${parts[1]}.${parts[2]}." else null
        }
        if (targetPrefixes.isEmpty()) return null

        return try {
            val interfaces = NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
                .filter { !it.isLoopback && it.isUp && !isExcludedInterface(it.name) }
                .sortedByDescending { isPreferredWifiOrHotspotInterface(it.name) }

            for (ni in interfaces) {
                for (addr in ni.inetAddresses) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val host = addr.hostAddress ?: continue
                        if (targetPrefixes.any { host.startsWith(it) }) {
                            return addr
                        }
                    }
                }
            }
            null
        } catch (_: Exception) {
            null
        }
    }

    /**
     * Cria um DatagramSocket para envio UDP garantindo que o tráfego sai pela rede Wi-Fi
     * ou Hotspot activa, evitando que o Android encaminhe pacotes locais pelos Dados Móveis.
     */
    fun createBoundSenderDatagramSocket(context: Context, targetIps: List<String>): DatagramSocket {
        val matchingInterfaceAddr = findMatchingLocalIpv4(targetIps)
        val wifiNetwork = findWifiNetwork(context)

        val socket = if (matchingInterfaceAddr != null) {
            try {
                DatagramSocket(InetSocketAddress(matchingInterfaceAddr, 0))
            } catch (e: Exception) {
                Log.w(TAG, "Falha ao vincular DatagramSocket ao IP local ${matchingInterfaceAddr.hostAddress}: ${e.message}")
                DatagramSocket()
            }
        } else {
            DatagramSocket()
        }

        socket.apply {
            sendBufferSize = 1024 * 1024
            broadcast = true
        }

        // Se existe uma rede Wi-Fi no ConnectivityManager e não estamos a enviar para uma interface Hotspot separada,
        // vinculamos o socket ao Network Wi-Fi para ignorar Dados Móveis mesmo em redes Wi-Fi sem internet.
        if (wifiNetwork != null) {
            val wifiIp = try {
                val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                @Suppress("DEPRECATION")
                val ip = wm?.connectionInfo?.ipAddress ?: 0
                if (ip != 0) {
                    String.format(
                        Locale.US,
                        "%d.%d.%d.%d",
                        ip and 0xff,
                        ip shr 8 and 0xff,
                        ip shr 16 and 0xff,
                        ip shr 24 and 0xff
                    )
                } else null
            } catch (_: Exception) {
                null
            }

            val shouldBindToWifiNetwork = matchingInterfaceAddr == null ||
                wifiIp == null ||
                matchingInterfaceAddr.hostAddress == wifiIp

            if (shouldBindToWifiNetwork) {
                try {
                    wifiNetwork.bindSocket(socket)
                } catch (e: Exception) {
                    Log.w(TAG, "wifiNetwork.bindSocket falhou: ${e.message}")
                }
            }
        }

        return socket
    }

    /**
     * Cria um Socket TCP associado à rede Wi-Fi ou Hotspot activa para garantir tráfego local.
     */
    fun createBoundTcpSocket(context: Context, targetIp: String): Socket {
        if (targetIp.startsWith("127.")) {
            return Socket()
        }
        val matchingInterfaceAddr = findMatchingLocalIpv4(listOf(targetIp))
        val wifiIp = try {
            val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            @Suppress("DEPRECATION")
            val ip = wm?.connectionInfo?.ipAddress ?: 0
            if (ip != 0) {
                String.format(
                    Locale.US,
                    "%d.%d.%d.%d",
                    ip and 0xff,
                    ip shr 8 and 0xff,
                    ip shr 16 and 0xff,
                    ip shr 24 and 0xff
                )
            } else null
        } catch (_: Exception) {
            null
        }

        val isHotspotTarget = matchingInterfaceAddr != null &&
            wifiIp != null &&
            matchingInterfaceAddr.hostAddress != wifiIp

        if (!isHotspotTarget) {
            val wifiNetwork = findWifiNetwork(context)
            if (wifiNetwork != null) {
                try {
                    return wifiNetwork.socketFactory.createSocket()
                } catch (e: Exception) {
                    Log.w(TAG, "wifiNetwork.socketFactory (TCP) falhou: ${e.message}")
                }
            }
        }

        val socket = Socket()
        if (matchingInterfaceAddr != null) {
            try {
                socket.bind(InetSocketAddress(matchingInterfaceAddr, 0))
            } catch (e: Exception) {
                Log.w(TAG, "Falha ao vincular Socket TCP a ${matchingInterfaceAddr.hostAddress}: ${e.message}")
            }
        }
        return socket
    }

    /**
     * Valida se uma string é um endereço IPv4 válido.
     */
    fun isValidIpAddress(ip: String): Boolean {
        val trimmed = ip.trim()
        val parts = trimmed.split(".")
        if (parts.size != 4) return false
        return parts.all { part ->
            part.toIntOrNull()?.let { it in 0..255 } ?: false
        }
    }

    /**
     * Devolve a lista de IPs válidos separados por vírgula ou ponto-e-vírgula.
     */
    fun parseIpList(input: String): List<String> {
        return input.split(",", ";")
            .map { it.trim() }
            .filter { it.isNotEmpty() && isValidIpAddress(it) }
            .distinct()
    }

    /**
     * Valida se a entrada contém pelo menos um endereço IPv4 válido (suporta vários separados por vírgula).
     */
    fun isValidIpList(input: String): Boolean {
        val tokens = input.split(",", ";").map { it.trim() }.filter { it.isNotEmpty() }
        return tokens.isNotEmpty() && tokens.all { isValidIpAddress(it) }
    }
}
