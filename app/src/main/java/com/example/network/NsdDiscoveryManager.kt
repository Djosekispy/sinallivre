package com.example.network

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.util.Log
import com.example.audio.AudioConstants
import com.example.audio.PcMediaMode
import com.example.utils.NetworkUtils
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.SocketTimeoutException

enum class ChannelSource {
    PHONE,
    PC,
    PC_MIC
}

data class DiscoveredChannel(
    val name: String,
    val ip: String,
    val port: Int,
    val source: ChannelSource = ChannelSource.PHONE,
    val mediaMode: PcMediaMode = PcMediaMode.AUDIO,
    val videoPort: Int = AudioConstants.DEFAULT_VIDEO_PORT,
    val phoneScreenPort: Int = AudioConstants.DEFAULT_PHONE_SCREEN_PORT,
    val timestampMs: Long = System.currentTimeMillis()
)

/**
 * Gestor de Descoberta de Serviços na Rede Local via NsdManager (mDNS) e Beacon UDP.
 * Descobre tanto telemóveis Receptores como computadores a transmitir áudio na mesma rede.
 */
class NsdDiscoveryManager(context: Context) {

    private val applicationContext = context.applicationContext
    private val nsdManager = applicationContext.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager

    private val discoveryScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private var beaconJob: Job? = null
    private var beaconSocket: DatagramSocket? = null

    private var multicastLock: WifiManager.MulticastLock? = null
    private var registrationListener: NsdManager.RegistrationListener? = null
    private var phoneDiscoveryListener: NsdManager.DiscoveryListener? = null
    private var pcDiscoveryListener: NsdManager.DiscoveryListener? = null

    private val _discoveredChannels = MutableStateFlow<List<DiscoveredChannel>>(emptyList())
    val discoveredChannels: StateFlow<List<DiscoveredChannel>> = _discoveredChannels.asStateFlow()

    private val _isAnnouncing = MutableStateFlow(false)
    val isAnnouncing: StateFlow<Boolean> = _isAnnouncing.asStateFlow()

    private val _isDiscovering = MutableStateFlow(false)
    val isDiscovering: StateFlow<Boolean> = _isDiscovering.asStateFlow()

    companion object {
        const val SERVICE_TYPE_PHONE = "_audiobridge._udp."
        const val SERVICE_TYPE_PC = "_audiobridge-pc._tcp."
        private const val BEACON_PREFIX_PC = "AUDIOBRIDGE_PC|"
        private const val BEACON_PREFIX_PC_MIC = "AUDIOBRIDGE_PC_MIC|"
        private const val TAG = "NsdDiscoveryManager"

        /**
         * Faz o parsing de mensagens UDP de beacon enviadas pelos scripts do computador.
         * Formatos suportados: "AUDIOBRIDGE_PC|<nome>|<porta>" e "AUDIOBRIDGE_PC_MIC|<nome>|<porta>".
         */
        fun parseBeaconMessage(message: String, senderIp: String): DiscoveredChannel? {
            val cleanIp = senderIp.trim()
            if (cleanIp.isBlank() || cleanIp.startsWith("127.")) return null
            val msg = message.trim()

            return when {
                msg.startsWith(BEACON_PREFIX_PC) -> {
                    val parts = msg.removePrefix(BEACON_PREFIX_PC).split("|")
                    val pcName = parts.getOrNull(0)?.trim()?.ifBlank { "Computador" } ?: "Computador"
                    val port = parts.getOrNull(1)?.trim()?.toIntOrNull() ?: AudioConstants.DEFAULT_PORT
                    val mediaMode = when (parts.getOrNull(2)?.trim()?.uppercase()) {
                        "AUDIO_VIDEO" -> PcMediaMode.AUDIO_VIDEO
                        "VIDEO" -> PcMediaMode.VIDEO
                        else -> PcMediaMode.AUDIO
                    }
                    val videoPort = parts.getOrNull(3)?.trim()?.toIntOrNull()?.takeIf { it in 1024..65535 }
                        ?: AudioConstants.DEFAULT_VIDEO_PORT
                    val phoneScreenPort = parts.getOrNull(6)?.trim()?.toIntOrNull()?.takeIf { it in 1024..65535 }
                        ?: AudioConstants.DEFAULT_PHONE_SCREEN_PORT
                    DiscoveredChannel(
                        name = pcName,
                        ip = cleanIp,
                        port = port,
                        source = ChannelSource.PC,
                        mediaMode = mediaMode,
                        videoPort = videoPort,
                        phoneScreenPort = phoneScreenPort
                    )
                }
                msg.startsWith(BEACON_PREFIX_PC_MIC) -> {
                    val parts = msg.removePrefix(BEACON_PREFIX_PC_MIC).split("|")
                    val pcName = parts.getOrNull(0)?.trim()?.ifBlank { "Computador" } ?: "Computador"
                    val port = parts.getOrNull(1)?.trim()?.toIntOrNull()?.takeIf { it in 1024..65535 }
                        ?: AudioConstants.DEFAULT_PORT
                    val videoPort = parts.getOrNull(2)?.trim()?.toIntOrNull()?.takeIf { it in 1024..65535 }
                        ?: AudioConstants.DEFAULT_PHONE_SCREEN_PORT
                    val mediaMode = when (parts.getOrNull(3)?.trim()?.uppercase()) {
                        "VIDEO" -> PcMediaMode.VIDEO
                        "AUDIO_VIDEO" -> PcMediaMode.AUDIO_VIDEO
                        else -> PcMediaMode.AUDIO
                    }
                    DiscoveredChannel(
                        name = pcName,
                        ip = cleanIp,
                        port = port,
                        source = ChannelSource.PC_MIC,
                        mediaMode = mediaMode,
                        videoPort = videoPort,
                        phoneScreenPort = videoPort
                    )
                }
                else -> null
            }
        }
    }

    /**
     * Anuncia o Receptor na rede Wi-Fi local (Modo Público).
     */
    fun startAnnouncement(channelName: String, port: Int) {
        stopAnnouncement()

        val serviceInfo = NsdServiceInfo().apply {
            serviceName = channelName.ifBlank { "Canal SinalLivre" }
            serviceType = SERVICE_TYPE_PHONE
            setPort(port)
        }

        registrationListener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(nsdServiceInfo: NsdServiceInfo) {
                Log.d(TAG, "Serviço anunciado com sucesso: ${nsdServiceInfo.serviceName}")
                _isAnnouncing.value = true
            }

            override fun onRegistrationFailed(arg0: NsdServiceInfo, arg1: Int) {
                Log.e(TAG, "Falha ao anunciar serviço NSD: $arg1")
                _isAnnouncing.value = false
            }

            override fun onServiceUnregistered(arg0: NsdServiceInfo) {
                Log.d(TAG, "Anúncio de serviço removido.")
                _isAnnouncing.value = false
            }

            override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                Log.e(TAG, "Falha ao remover anúncio NSD: $errorCode")
            }
        }

        try {
            nsdManager.registerService(serviceInfo, NsdManager.PROTOCOL_DNS_SD, registrationListener)
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao registar serviço NSD", e)
            _isAnnouncing.value = false
        }
    }

    /**
     * Pára o anúncio do IP na rede local.
     */
    fun stopAnnouncement() {
        registrationListener?.let {
            try {
                nsdManager.unregisterService(it)
            } catch (e: Exception) {
                Log.w(TAG, "Erro ao remover registo NSD: ${e.message}")
            }
        }
        registrationListener = null
        _isAnnouncing.value = false
    }

    /**
     * Procura receptores (telemóveis) e servidores de áudio (computadores) na rede local.
     */
    fun startDiscovery() {
        stopDiscovery()
        _discoveredChannels.value = emptyList()

        acquireMulticastLock()
        _isDiscovering.value = true

        // 1. Descoberta mDNS de Telemóveis Receptores
        phoneDiscoveryListener = createDiscoveryListener(ChannelSource.PHONE)
        try {
            nsdManager.discoverServices(SERVICE_TYPE_PHONE, NsdManager.PROTOCOL_DNS_SD, phoneDiscoveryListener)
        } catch (e: Exception) {
            Log.w(TAG, "Erro ao iniciar procura NSD (Telemóvel): ${e.message}")
        }

        // 2. Descoberta mDNS de Computadores
        pcDiscoveryListener = createDiscoveryListener(ChannelSource.PC)
        try {
            nsdManager.discoverServices(SERVICE_TYPE_PC, NsdManager.PROTOCOL_DNS_SD, pcDiscoveryListener)
        } catch (e: Exception) {
            Log.w(TAG, "Erro ao iniciar procura NSD (PC): ${e.message}")
        }

        // 3. Escuta de Beacons UDP na porta 5001 (anúncios simples enviados pelo script do PC)
        startPcBeaconListener()
    }

    private fun createDiscoveryListener(source: ChannelSource): NsdManager.DiscoveryListener {
        return object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {
                _isDiscovering.value = true
            }

            override fun onServiceFound(service: NsdServiceInfo) {
                if (service.serviceType.contains("audiobridge")) {
                    resolveService(service, source)
                }
            }

            override fun onServiceLost(service: NsdServiceInfo) {
                removeChannelByName(service.serviceName)
            }

            override fun onDiscoveryStopped(serviceType: String) {}

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                Log.w(TAG, "Falha NSD ($serviceType): $errorCode")
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
        }
    }

    private fun resolveService(service: NsdServiceInfo, source: ChannelSource) {
        val resolveListener = object : NsdManager.ResolveListener {
            override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                Log.w(TAG, "Falha ao resolver canal: $errorCode")
            }

            override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                val ipv4Host: InetAddress? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    serviceInfo.hostAddresses.firstOrNull { it is Inet4Address && !it.isLoopbackAddress }
                        ?: @Suppress("DEPRECATION") serviceInfo.host
                } else {
                    @Suppress("DEPRECATION")
                    serviceInfo.host
                }
                val port = serviceInfo.port
                val name = serviceInfo.serviceName

                if (ipv4Host != null) {
                    val ip = ipv4Host.hostAddress ?: ""
                    if (NetworkUtils.isValidIpAddress(ip) && !ip.startsWith("127.")) {
                        addOrUpdateChannel(
                            DiscoveredChannel(
                                name = name,
                                ip = ip,
                                port = port,
                                source = source
                            )
                        )
                    }
                }
            }
        }

        try {
            @Suppress("DEPRECATION")
            nsdManager.resolveService(service, resolveListener)
        } catch (e: Exception) {
            Log.w(TAG, "Erro ao resolver NSD: ${e.message}")
        }
    }

    /**
     * Escuta pacotes UDP broadcast na porta 5001 emitidos pelo cliente no computador.
     * Formato: "AUDIOBRIDGE_PC|<nome_pc>|<porta>"
     */
    private fun startPcBeaconListener() {
        beaconJob?.cancel()
        beaconJob = discoveryScope.launch {
            try {
                val socket = DatagramSocket(null).apply {
                    reuseAddress = true
                    broadcast = true
                    soTimeout = 2000
                    bind(InetSocketAddress(AudioConstants.DISCOVERY_BEACON_PORT))
                }
                beaconSocket = socket

                val buffer = ByteArray(512)
                val packet = DatagramPacket(buffer, buffer.size)

                while (_isDiscovering.value) {
                    try {
                        packet.length = buffer.size
                        socket.receive(packet)
                        val msg = String(packet.data, 0, packet.length, Charsets.UTF_8)
                        val senderIp = packet.address?.hostAddress ?: ""
                        parseBeaconMessage(msg, senderIp)?.let { channel ->
                            addOrUpdateChannel(channel)
                        }
                    } catch (_: SocketTimeoutException) {
                        // Verifica periodicamente se a descoberta continua ativa
                    } catch (e: Exception) {
                        if (_isDiscovering.value) {
                            Log.w(TAG, "Erro ao ler beacon do PC: ${e.message}")
                        }
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Porta de beacon UDP ocupada ou indisponível: ${e.message}")
            }
        }
    }

    @Synchronized
    private fun addOrUpdateChannel(channel: DiscoveredChannel) {
        val current = _discoveredChannels.value.toMutableList()
        current.removeAll { (it.ip == channel.ip && it.source == channel.source) || it.name == channel.name }
        current.add(channel)
        _discoveredChannels.value = current
    }

    @Synchronized
    private fun removeChannelByName(name: String) {
        val current = _discoveredChannels.value.toMutableList()
        current.removeAll { it.name == name }
        _discoveredChannels.value = current
    }

    /**
     * Pára a procura por canais de rede.
     */
    fun stopDiscovery() {
        _isDiscovering.value = false

        phoneDiscoveryListener?.let {
            try {
                nsdManager.stopServiceDiscovery(it)
            } catch (_: Exception) {}
        }
        phoneDiscoveryListener = null

        pcDiscoveryListener?.let {
            try {
                nsdManager.stopServiceDiscovery(it)
            } catch (_: Exception) {}
        }
        pcDiscoveryListener = null

        beaconJob?.cancel()
        beaconJob = null
        try {
            beaconSocket?.close()
        } catch (_: Exception) {}
        beaconSocket = null

        releaseMulticastLock()
    }

    private fun acquireMulticastLock() {
        try {
            if (multicastLock == null) {
                multicastLock = wifiManager.createMulticastLock("AudioBridge::MulticastLock").apply {
                    setReferenceCounted(true)
                }
            }
            multicastLock?.acquire()
        } catch (e: Exception) {
            Log.w(TAG, "MulticastLock indisponível: ${e.message}")
        }
    }

    private fun releaseMulticastLock() {
        try {
            multicastLock?.let {
                if (it.isHeld) it.release()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Erro ao libertar MulticastLock: ${e.message}")
        }
    }
}
