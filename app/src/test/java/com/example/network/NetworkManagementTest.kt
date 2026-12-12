package com.example.network

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.example.audio.AudioConstants
import com.example.audio.PcMediaMode
import com.example.audio.PhoneMediaMode
import com.example.service.AudioSourceType
import com.example.utils.NetworkUtils
import com.example.utils.QrCodeUtils
import com.example.viewmodel.AppMode
import com.example.viewmodel.AudioBridgeViewModel
import com.example.viewmodel.RecentConnectionType
import com.example.viewmodel.ReceiverSourceType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class NetworkManagementTest {

    @Test
    fun `NetworkUtils validates single and multi-target IP lists cleanly`() {
        assertTrue(NetworkUtils.isValidIpAddress("192.168.1.45"))
        assertTrue(NetworkUtils.isValidIpAddress("192.168.1.255"))
        assertFalse(NetworkUtils.isValidIpAddress("192.168.1.256"))
        assertFalse(NetworkUtils.isValidIpAddress("192.168.1"))

        val parsed = NetworkUtils.parseIpList(" 192.168.1.10 , 192.168.1.11 ; 192.168.1.10 , invalido ")
        assertEquals(listOf("192.168.1.10", "192.168.1.11"), parsed)

        assertTrue(NetworkUtils.isValidIpList("192.168.1.10, 192.168.1.11"))
        assertFalse(NetworkUtils.isValidIpList("192.168.1.10, bad_ip"))
        assertFalse(NetworkUtils.isValidIpList("   "))

        assertTrue(NetworkUtils.isPreferredWifiOrHotspotInterface("wlan0"))
        assertTrue(NetworkUtils.isPreferredWifiOrHotspotInterface("ap0"))
        assertTrue(NetworkUtils.isPreferredWifiOrHotspotInterface("swlan0"))
        assertTrue(NetworkUtils.isExcludedInterface("rmnet_data0"))
        assertTrue(NetworkUtils.isExcludedInterface("tun0"))
        assertFalse(NetworkUtils.isExcludedInterface("wlan0"))
    }

    @Test
    fun `NsdDiscoveryManager parses PC audio and PC microphone UDP beacons`() {
        val pcChannel = NsdDiscoveryManager.parseBeaconMessage(
            message = "AUDIOBRIDGE_PC|Portatil-Casa|5000\n",
            senderIp = "192.168.1.22"
        )
        assertNotNull(pcChannel)
        assertEquals("Portatil-Casa", pcChannel?.name)
        assertEquals("192.168.1.22", pcChannel?.ip)
        assertEquals(5000, pcChannel?.port)
        assertEquals(ChannelSource.PC, pcChannel?.source)

        val micChannel = NsdDiscoveryManager.parseBeaconMessage(
            message = "AUDIOBRIDGE_PC_MIC|Linux-Desktop|5002",
            senderIp = "192.168.1.30"
        )
        assertNotNull(micChannel)
        assertEquals("Linux-Desktop", micChannel?.name)
        assertEquals(5002, micChannel?.port)
        assertEquals(ChannelSource.PC_MIC, micChannel?.source)

        val avChannel = NsdDiscoveryManager.parseBeaconMessage(
            message = "AUDIOBRIDGE_PC|Ubuntu-PC|5000|AUDIO_VIDEO|5002",
            senderIp = "192.168.1.40"
        )
        assertNotNull(avChannel)
        assertEquals(PcMediaMode.AUDIO_VIDEO, avChannel?.mediaMode)
        assertEquals(5000, avChannel?.port)
        assertEquals(5002, avChannel?.videoPort)

        val videoOnlyChannel = NsdDiscoveryManager.parseBeaconMessage(
            message = "AUDIOBRIDGE_PC|Win-PC|5000|VIDEO|5010|5004|1|5003",
            senderIp = "192.168.1.41"
        )
        assertNotNull(videoOnlyChannel)
        assertEquals(PcMediaMode.VIDEO, videoOnlyChannel?.mediaMode)
        assertEquals(5010, videoOnlyChannel?.videoPort)
        assertEquals(5003, videoOnlyChannel?.phoneScreenPort)

        val micWithVideoChannel = NsdDiscoveryManager.parseBeaconMessage(
            message = "AUDIOBRIDGE_PC_MIC|Sala-PC|5000|5003|VIDEO",
            senderIp = "192.168.1.42"
        )
        assertNotNull(micWithVideoChannel)
        assertEquals(ChannelSource.PC_MIC, micWithVideoChannel?.source)
        assertEquals(PcMediaMode.VIDEO, micWithVideoChannel?.mediaMode)
        assertEquals(5000, micWithVideoChannel?.port)
        assertEquals(5003, micWithVideoChannel?.videoPort)
        assertEquals(5003, micWithVideoChannel?.phoneScreenPort)

        val micAndScreenChannel = NsdDiscoveryManager.parseBeaconMessage(
            message = "AUDIOBRIDGE_PC_MIC|Sala-PC-2|5000|5003|AUDIO_VIDEO",
            senderIp = "192.168.1.43"
        )
        assertNotNull(micAndScreenChannel)
        assertEquals(PcMediaMode.AUDIO_VIDEO, micAndScreenChannel?.mediaMode)

        assertNull(NsdDiscoveryManager.parseBeaconMessage("AUDIOBRIDGE_PC|Local|5000", "127.0.0.1"))
        assertNull(NsdDiscoveryManager.parseBeaconMessage("OTHER_SERVICE|PC|5000", "192.168.1.22"))
    }

    @Test
    fun `QrCodeUtils encodes and parses AudioBridge URIs and plain IPs`() {
        val uri = QrCodeUtils.encodeQrPayload("192.168.1.88", AudioConstants.DEFAULT_PORT, "Coluna Sala")
        val parsed = QrCodeUtils.parseQrPayload(uri)

        assertNotNull(parsed)
        assertEquals("192.168.1.88", parsed?.ip)
        assertEquals(AudioConstants.DEFAULT_PORT, parsed?.port)
        assertEquals("Coluna Sala", parsed?.channelName)

        val plainIp = QrCodeUtils.parseQrPayload("10.0.0.15")
        assertEquals("10.0.0.15", plainIp?.ip)
        assertEquals(AudioConstants.DEFAULT_PORT, plainIp?.port)

        val ipPort = QrCodeUtils.parseQrPayload("192.168.0.5:5050")
        assertEquals("192.168.0.5", ipPort?.ip)
        assertEquals(5050, ipPort?.port)

        assertNull(QrCodeUtils.parseQrPayload("https://example.com"))
    }

    @Test
    fun `AudioBridgeViewModel manages channels, multi-IP targets and recent history`() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val vm = AudioBridgeViewModel(app)
        vm.clearRecentConnections(RecentConnectionType.entries.toSet())

        // Seleccionar canal de PC muda para Receptor -> Computador e guarda nos recentes
        vm.selectDiscoveredChannel(
            DiscoveredChannel(name = "Workstation", ip = "192.168.1.50", port = 5000, source = ChannelSource.PC)
        )
        assertEquals(AppMode.RECEIVER, vm.selectedMode.value)
        assertEquals(ReceiverSourceType.COMPUTER, vm.receiverSourceType.value)
        assertEquals("192.168.1.50", vm.pcIp.value)

        // Seleccionar canal PC_MIC muda para Emissor -> Microfone e acompanha o modo pedido pelo PC
        vm.selectDiscoveredChannel(
            DiscoveredChannel(
                name = "LinuxPC",
                ip = "192.168.1.60",
                port = 5000,
                source = ChannelSource.PC_MIC,
                mediaMode = PcMediaMode.VIDEO,
                phoneScreenPort = 5003
            )
        )
        assertEquals(AppMode.SENDER, vm.selectedMode.value)
        assertEquals(AudioSourceType.MICROPHONE, vm.audioSourceType.value)
        assertEquals(PhoneMediaMode.VIDEO, vm.phoneMediaMode.value)
        assertEquals("192.168.1.60", vm.targetIp.value)

        // Seleccionar canal PC com Áudio + Vídeo preserva mediaMode e videoPort
        vm.selectDiscoveredChannel(
            DiscoveredChannel(
                name = "MediaPC",
                ip = "192.168.1.70",
                port = 5000,
                source = ChannelSource.PC,
                mediaMode = PcMediaMode.AUDIO_VIDEO,
                videoPort = 5002
            )
        )
        assertEquals(AppMode.RECEIVER, vm.selectedMode.value)
        assertEquals(PcMediaMode.AUDIO_VIDEO, vm.pcMediaMode.value)

        // Adicionar múltiplos receptores em simultâneo evita duplicados
        vm.setTargetIp("192.168.1.10")
        vm.addTargetIp("192.168.1.11")
        vm.addTargetIp("192.168.1.10")
        assertEquals("192.168.1.10, 192.168.1.11", vm.targetIp.value)

        // Verificar histórico de recentes (MediaPC, LinuxPC e Workstation)
        assertEquals(3, vm.recentConnections.value.size)
        assertEquals("192.168.1.70", vm.recentConnections.value[0].ip)
        assertEquals(PcMediaMode.AUDIO_VIDEO, vm.recentConnections.value[0].mediaMode)
        assertEquals(5002, vm.recentConnections.value[0].videoPort)
        assertEquals("192.168.1.60", vm.recentConnections.value[1].ip)
        assertEquals("192.168.1.50", vm.recentConnections.value[2].ip)

        // Mudar modo e restaurar recente com vídeo restaura pcMediaMode
        val mediaPcRecent = vm.recentConnections.value[0]
        val workstationRecent = vm.recentConnections.value[2]
        vm.applyRecentConnection(workstationRecent)
        assertEquals(PcMediaMode.AUDIO, vm.pcMediaMode.value)
        vm.applyRecentConnection(mediaPcRecent)
        assertEquals(PcMediaMode.AUDIO_VIDEO, vm.pcMediaMode.value)

        vm.clearRecentConnections(RecentConnectionType.entries.toSet())
        assertTrue(vm.recentConnections.value.isEmpty())

        // Preferência HEVC persiste entre instâncias do ViewModel e seleccionar canal PHONE muda para Emissor
        assertFalse(vm.preferHevc.value)
        vm.setPreferHevc(true)
        assertTrue(vm.preferHevc.value)
        val reloadedVm = AudioBridgeViewModel(app)
        assertTrue(reloadedVm.preferHevc.value)

        reloadedVm.selectDiscoveredChannel(
            DiscoveredChannel(name = "Telemovel-Sala", ip = "192.168.1.95", port = 5000, source = ChannelSource.PHONE)
        )
        assertEquals(AppMode.SENDER, reloadedVm.selectedMode.value)
        assertEquals("192.168.1.95", reloadedVm.targetIp.value)
        assertEquals(RecentConnectionType.PHONE_TARGET, reloadedVm.recentConnections.value.first().type)

        reloadedVm.setPreferHevc(false)
        reloadedVm.clearRecentConnections(RecentConnectionType.entries.toSet())
    }
}
