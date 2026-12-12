package com.example.viewmodel

import android.app.Application
import android.content.Context
import android.content.Intent
import android.view.Surface
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.example.audio.AudioConstants
import com.example.audio.PcMediaMode
import com.example.audio.PhoneMediaMode
import com.example.network.ChannelSource
import com.example.network.DiscoveredChannel
import com.example.network.NsdDiscoveryManager
import com.example.remote.SinalLivreAccessibilityService
import com.example.service.AudioBridgeTileService
import com.example.service.AudioReceiverService
import com.example.service.AudioSenderService
import com.example.service.AudioSourceType
import com.example.utils.NetworkUtils
import com.example.utils.ParsedQrTarget
import com.example.video.VideoCodecCapabilities
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

enum class AppMode {
    SENDER, RECEIVER, CHANNELS, RECENTS
}

enum class ReceiverSourceType {
    PHONE_NETWORK, COMPUTER
}

enum class ThemeMode {
    SYSTEM, LIGHT, DARK
}

enum class RecentConnectionType {
    PHONE_TARGET, PC_AUDIO, PC_MIC
}

data class RecentConnection(
    val ip: String,
    val label: String,
    val type: RecentConnectionType,
    val port: Int = AudioConstants.DEFAULT_PORT,
    val mediaMode: PcMediaMode = PcMediaMode.AUDIO,
    val videoPort: Int = AudioConstants.DEFAULT_VIDEO_PORT,
    val timestamp: Long = System.currentTimeMillis()
)

class AudioBridgeViewModel(application: Application) : AndroidViewModel(application) {

    private val prefs = application.getSharedPreferences("audio_bridge_prefs", Context.MODE_PRIVATE)
    private val nsdDiscoveryManager = NsdDiscoveryManager(application)

    private val _selectedMode = MutableStateFlow(
        try {
            AppMode.valueOf(prefs.getString("pref_active_mode", AppMode.SENDER.name) ?: AppMode.SENDER.name)
        } catch (_: Exception) {
            AppMode.SENDER
        }
    )
    val selectedMode: StateFlow<AppMode> = _selectedMode.asStateFlow()

    private val _targetIp = MutableStateFlow(prefs.getString("pref_target_ip", "") ?: "")
    val targetIp: StateFlow<String> = _targetIp.asStateFlow()

    private val _pcIp = MutableStateFlow(prefs.getString("pref_pc_ip", "") ?: "")
    val pcIp: StateFlow<String> = _pcIp.asStateFlow()

    private val _receiverSourceType = MutableStateFlow(
        try {
            ReceiverSourceType.valueOf(
                prefs.getString("pref_receiver_source", ReceiverSourceType.PHONE_NETWORK.name)
                    ?: ReceiverSourceType.PHONE_NETWORK.name
            )
        } catch (_: Exception) {
            ReceiverSourceType.PHONE_NETWORK
        }
    )
    val receiverSourceType: StateFlow<ReceiverSourceType> = _receiverSourceType.asStateFlow()

    private val _targetPort = MutableStateFlow(prefs.getInt("pref_target_port", AudioConstants.DEFAULT_PORT).toString())
    val targetPort: StateFlow<String> = _targetPort.asStateFlow()

    private var pcPort: Int = AudioConstants.DEFAULT_PORT
    private var pcVideoPort: Int = AudioConstants.DEFAULT_VIDEO_PORT

    private val _pcMediaMode = MutableStateFlow(PcMediaMode.AUDIO)
    val pcMediaMode: StateFlow<PcMediaMode> = _pcMediaMode.asStateFlow()

    private val _localIp = MutableStateFlow("0.0.0.0")
    val localIp: StateFlow<String> = _localIp.asStateFlow()

    val receiverVolume: StateFlow<Float> = AudioReceiverService.volume

    // Histórico de ligações recentes
    private val _recentConnections = MutableStateFlow(loadRecentConnections())
    val recentConnections: StateFlow<List<RecentConnection>> = _recentConnections.asStateFlow()

    // Preferência de tema (Claro / Escuro / Sistema)
    private val _themeMode = MutableStateFlow(
        try {
            ThemeMode.valueOf(prefs.getString("pref_theme_mode", ThemeMode.SYSTEM.name) ?: ThemeMode.SYSTEM.name)
        } catch (_: Exception) {
            ThemeMode.SYSTEM
        }
    )
    val themeMode: StateFlow<ThemeMode> = _themeMode.asStateFlow()

    // Configurações do Modo Público e Anúncio de IP
    private val _isPublicMode = MutableStateFlow(prefs.getBoolean("pref_public_mode", true))
    val isPublicMode: StateFlow<Boolean> = _isPublicMode.asStateFlow()

    private val _channelName = MutableStateFlow(
        prefs.getString("pref_channel_name", "Canal SinalLivre") ?: "Canal SinalLivre"
    )
    val channelName: StateFlow<String> = _channelName.asStateFlow()

    private var senderVideoPort: Int = AudioConstants.DEFAULT_PHONE_SCREEN_PORT

    // Fonte de Áudio, Modo de Mídia, Controlo Remoto e Codec HEVC opcional
    val audioSourceType: StateFlow<AudioSourceType> = AudioSenderService.audioSourceType
    val phoneMediaMode: StateFlow<PhoneMediaMode> = AudioSenderService.phoneMediaMode
    val videoFramesSentCount: StateFlow<Long> = AudioSenderService.videoFramesSentCount
    val videoQualityLabel: StateFlow<String> = AudioSenderService.videoQualityLabel
    val activeVideoCodecLabel: StateFlow<String> = AudioSenderService.activeVideoCodecLabel
    val remoteControlActive: StateFlow<Boolean> = AudioSenderService.remoteControlActive
    val isAccessibilityEnabled: StateFlow<Boolean> = SinalLivreAccessibilityService.isServiceEnabled

    val hasHevcEncoder: Boolean = VideoCodecCapabilities.hasHevcEncoder()
    val hasHevcDecoder: Boolean = VideoCodecCapabilities.hasHevcDecoder()

    private val _preferHevc = MutableStateFlow(
        prefs.getBoolean("pref_prefer_hevc", false)
    )
    val preferHevc: StateFlow<Boolean> = _preferHevc.asStateFlow()

    private val _remoteControlEnabled = MutableStateFlow(
        prefs.getBoolean("pref_remote_control_enabled", false)
    )
    val remoteControlEnabled: StateFlow<Boolean> = _remoteControlEnabled.asStateFlow()

    // Canais Descobertos em Segundo Plano na Rede Local
    val discoveredChannels: StateFlow<List<DiscoveredChannel>> = nsdDiscoveryManager.discoveredChannels
    val isDiscovering: StateFlow<Boolean> = nsdDiscoveryManager.isDiscovering
    val isAnnouncing: StateFlow<Boolean> = nsdDiscoveryManager.isAnnouncing

    // Flows expostos a partir dos Serviços
    val isTransmitting: StateFlow<Boolean> = AudioSenderService.isTransmitting
    val isSenderMuted: StateFlow<Boolean> = AudioSenderService.isMuted
    val senderPeakLevel: StateFlow<Float> = AudioSenderService.audioPeakLevel
    val senderPacketsCount: StateFlow<Long> = AudioSenderService.packetsSentCount
    val senderError: StateFlow<String?> = AudioSenderService.errorMessage

    val isReceiving: StateFlow<Boolean> = AudioReceiverService.isReceiving
    val isReceiverConnecting: StateFlow<Boolean> = AudioReceiverService.isConnecting
    val receiverPacketsCount: StateFlow<Int> = AudioReceiverService.totalReceivedCount
    val receiverError: StateFlow<String?> = AudioReceiverService.errorMessage

    val isVideoReceiving: StateFlow<Boolean> = AudioReceiverService.isVideoReceiving
    val videoWidth: StateFlow<Int> = AudioReceiverService.videoWidth
    val videoHeight: StateFlow<Int> = AudioReceiverService.videoHeight
    val videoFramesCount: StateFlow<Long> = AudioReceiverService.videoFramesCount
    val activePcMediaMode: StateFlow<PcMediaMode> = AudioReceiverService.activePcMediaMode

    init {
        val savedPhoneMode = runCatching {
            PhoneMediaMode.valueOf(prefs.getString("pref_phone_media_mode", PhoneMediaMode.AUDIO.name) ?: PhoneMediaMode.AUDIO.name)
        }.getOrDefault(PhoneMediaMode.AUDIO)
        AudioSenderService.setPhoneMediaMode(savedPhoneMode)
        SinalLivreAccessibilityService.refreshEnabledState(application)

        refreshLocalIp()
        nsdDiscoveryManager.startDiscovery()
        viewModelScope.launch {
            var wasReceiving = AudioReceiverService.isReceiving.value
            AudioReceiverService.isReceiving.collect { receiving ->
                if (wasReceiving && !receiving) {
                    nsdDiscoveryManager.stopAnnouncement()
                }
                wasReceiving = receiving
            }
        }
    }

    fun setAudioSourceType(type: AudioSourceType) {
        AudioSenderService.setAudioSourceType(type)
        AudioBridgeTileService.requestTileRefresh(getApplication())
    }

    fun setPhoneMediaMode(mode: PhoneMediaMode) {
        AudioSenderService.setPhoneMediaMode(mode)
        prefs.edit().putString("pref_phone_media_mode", mode.name).apply()
        AudioBridgeTileService.requestTileRefresh(getApplication())
    }

    fun setRemoteControlEnabled(enabled: Boolean) {
        _remoteControlEnabled.value = enabled
        prefs.edit().putBoolean("pref_remote_control_enabled", enabled).apply()
    }

    fun setPreferHevc(enabled: Boolean) {
        _preferHevc.value = enabled
        prefs.edit().putBoolean("pref_prefer_hevc", enabled).apply()
    }

    fun refreshAccessibilityStatus() {
        SinalLivreAccessibilityService.refreshEnabledState(getApplication())
    }

    fun toggleTheme(currentlyDark: Boolean) {
        val next = if (currentlyDark) ThemeMode.LIGHT else ThemeMode.DARK
        _themeMode.value = next
        prefs.edit().putString("pref_theme_mode", next.name).apply()
    }

    fun setReceiverSourceType(type: ReceiverSourceType) {
        _receiverSourceType.value = type
        prefs.edit().putString("pref_receiver_source", type.name).apply()
        AudioBridgeTileService.requestTileRefresh(getApplication())
    }

    fun selectMode(mode: AppMode) {
        _selectedMode.value = mode
        prefs.edit().putString("pref_active_mode", mode.name).apply()
        refreshLocalIp()
        AudioBridgeTileService.requestTileRefresh(getApplication())

        if (mode == AppMode.CHANNELS || mode == AppMode.SENDER) {
            startChannelDiscovery()
        }
    }

    fun setPublicMode(isPublic: Boolean) {
        _isPublicMode.value = isPublic
        prefs.edit().putBoolean("pref_public_mode", isPublic).apply()

        if (isReceiving.value && _receiverSourceType.value == ReceiverSourceType.PHONE_NETWORK) {
            if (isPublic) {
                val port = _targetPort.value.toIntOrNull() ?: AudioConstants.DEFAULT_PORT
                nsdDiscoveryManager.startAnnouncement(_channelName.value, port)
            } else {
                nsdDiscoveryManager.stopAnnouncement()
            }
        }
    }

    fun setChannelName(name: String) {
        _channelName.value = name
        prefs.edit().putString("pref_channel_name", name).apply()

        if (isReceiving.value && _isPublicMode.value && _receiverSourceType.value == ReceiverSourceType.PHONE_NETWORK) {
            val port = _targetPort.value.toIntOrNull() ?: AudioConstants.DEFAULT_PORT
            nsdDiscoveryManager.startAnnouncement(name, port)
        }
    }

    fun selectDiscoveredChannel(channel: DiscoveredChannel) {
        when (channel.source) {
            ChannelSource.PC -> {
                setPcIp(channel.ip)
                pcPort = channel.port
                pcVideoPort = channel.videoPort
                _pcMediaMode.value = channel.mediaMode
                setReceiverSourceType(ReceiverSourceType.COMPUTER)
                recordRecentConnection(
                    ip = channel.ip,
                    label = channel.name,
                    type = RecentConnectionType.PC_AUDIO,
                    port = channel.port,
                    mediaMode = channel.mediaMode,
                    videoPort = channel.videoPort
                )
                selectMode(AppMode.RECEIVER)
            }
            ChannelSource.PC_MIC -> {
                setTargetPort(channel.port.toString())
                setTargetIp(channel.ip)
                senderVideoPort = channel.phoneScreenPort
                setAudioSourceType(AudioSourceType.MICROPHONE)
                setPhoneMediaMode(
                    when (channel.mediaMode) {
                        PcMediaMode.VIDEO -> PhoneMediaMode.VIDEO
                        PcMediaMode.AUDIO_VIDEO -> PhoneMediaMode.AUDIO_VIDEO
                        PcMediaMode.AUDIO -> PhoneMediaMode.AUDIO
                    }
                )
                recordRecentConnection(
                    ip = channel.ip,
                    label = channel.name,
                    type = RecentConnectionType.PC_MIC,
                    port = channel.port,
                    mediaMode = channel.mediaMode,
                    videoPort = channel.phoneScreenPort
                )
                selectMode(AppMode.SENDER)
            }
            ChannelSource.PHONE -> {
                setTargetPort(channel.port.toString())
                setTargetIp(channel.ip)
                senderVideoPort = AudioConstants.DEFAULT_PHONE_SCREEN_PORT
                recordRecentConnection(channel.ip, channel.name, RecentConnectionType.PHONE_TARGET, channel.port)
                selectMode(AppMode.SENDER)
            }
        }
    }

    fun applyRecentConnection(item: RecentConnection) {
        when (item.type) {
            RecentConnectionType.PC_AUDIO -> {
                setPcIp(item.ip)
                pcPort = item.port
                pcVideoPort = item.videoPort
                _pcMediaMode.value = item.mediaMode
                setReceiverSourceType(ReceiverSourceType.COMPUTER)
                selectMode(AppMode.RECEIVER)
            }
            RecentConnectionType.PC_MIC -> {
                setTargetPort(item.port.toString())
                setTargetIp(item.ip)
                senderVideoPort = item.videoPort
                setAudioSourceType(AudioSourceType.MICROPHONE)
                setPhoneMediaMode(
                    when (item.mediaMode) {
                        PcMediaMode.VIDEO -> PhoneMediaMode.VIDEO
                        PcMediaMode.AUDIO_VIDEO -> PhoneMediaMode.AUDIO_VIDEO
                        PcMediaMode.AUDIO -> PhoneMediaMode.AUDIO
                    }
                )
                selectMode(AppMode.SENDER)
            }
            RecentConnectionType.PHONE_TARGET -> {
                setTargetPort(item.port.toString())
                setTargetIp(item.ip)
                senderVideoPort = AudioConstants.DEFAULT_PHONE_SCREEN_PORT
                selectMode(AppMode.SENDER)
            }
        }
        recordRecentConnection(item.ip, item.label, item.type, item.port, item.mediaMode, item.videoPort)
    }

    fun applyScannedQrTarget(target: ParsedQrTarget) {
        setTargetPort(target.port.toString())
        setTargetIp(target.ip)
        senderVideoPort = AudioConstants.DEFAULT_PHONE_SCREEN_PORT
        recordRecentConnection(
            ip = target.ip,
            label = target.channelName ?: "Receptor QR",
            type = RecentConnectionType.PHONE_TARGET,
            port = target.port
        )
    }

    fun removeRecentConnection(item: RecentConnection) {
        val updated = _recentConnections.value.filterNot { it.ip == item.ip && it.type == item.type }
        _recentConnections.value = updated
        saveRecentConnections(updated)
    }

    fun clearRecentConnections(types: Set<RecentConnectionType>) {
        val updated = _recentConnections.value.filterNot { it.type in types }
        _recentConnections.value = updated
        saveRecentConnections(updated)
    }

    fun addTargetIp(ip: String) {
        val cleanIp = ip.trim()
        if (!NetworkUtils.isValidIpAddress(cleanIp)) return
        val currentList = NetworkUtils.parseIpList(_targetIp.value).toMutableList()
        if (!currentList.contains(cleanIp)) {
            currentList.add(cleanIp)
        }
        setTargetIp(currentList.joinToString(", "))
    }

    fun setBroadcastTarget() {
        val broadcastIp = NetworkUtils.getBroadcastIpAddress(getApplication())
        setTargetIp(broadcastIp)
    }

    fun startChannelDiscovery() {
        nsdDiscoveryManager.startDiscovery()
    }

    fun setTargetIp(ip: String) {
        _targetIp.value = ip
        senderVideoPort = AudioConstants.DEFAULT_PHONE_SCREEN_PORT
        prefs.edit().putString("pref_target_ip", ip).apply()
    }

    fun setPcIp(ip: String) {
        _pcIp.value = ip
        pcPort = AudioConstants.DEFAULT_PORT
        pcVideoPort = AudioConstants.DEFAULT_VIDEO_PORT
        _pcMediaMode.value = PcMediaMode.AUDIO
        prefs.edit().putString("pref_pc_ip", ip).apply()
    }

    fun setTargetPort(portStr: String) {
        _targetPort.value = portStr
        val port = portStr.toIntOrNull() ?: AudioConstants.DEFAULT_PORT
        prefs.edit().putInt("pref_target_port", port).apply()
    }

    fun setReceiverVolume(vol: Float) {
        AudioReceiverService.setVolume(vol)
    }

    fun attachVideoSurface(surface: Surface?) {
        AudioReceiverService.attachVideoSurface(surface)
    }

    fun detachVideoSurface(surface: Surface) {
        AudioReceiverService.detachVideoSurface(surface)
    }

    fun toggleSenderMute() {
        val context = getApplication<Application>()
        val intent = Intent(context, AudioSenderService::class.java).apply {
            action = AudioConstants.ACTION_TOGGLE_MUTE_SENDER
        }
        context.startService(intent)
    }

    fun refreshLocalIp() {
        viewModelScope.launch {
            _localIp.value = NetworkUtils.getLocalIpAddress(getApplication())
        }
    }

    fun startSender(resultCode: Int, resultData: Intent?) {
        val context = getApplication<Application>()
        val ip = _targetIp.value.trim()
        val port = _targetPort.value.toIntOrNull() ?: AudioConstants.DEFAULT_PORT

        if (NetworkUtils.isValidIpList(ip) && !ip.endsWith(".255")) {
            val matched = discoveredChannels.value.firstOrNull {
                it.ip == ip && (it.source == ChannelSource.PHONE || it.source == ChannelSource.PC_MIC)
            }
            val type = if (matched?.source == ChannelSource.PC_MIC) {
                RecentConnectionType.PC_MIC
            } else {
                RecentConnectionType.PHONE_TARGET
            }
            val label = matched?.name ?: if (ip.contains(",")) "Múltiplos receptores" else "Receptor"
            recordRecentConnection(ip, label, type, port)
        }

        val intent = Intent(context, AudioSenderService::class.java).apply {
            action = AudioConstants.ACTION_START_SENDER
            putExtra(AudioConstants.EXTRA_AUDIO_SOURCE, audioSourceType.value.name)
            putExtra(AudioConstants.EXTRA_PHONE_MEDIA_MODE, phoneMediaMode.value.name)
            putExtra(AudioConstants.EXTRA_REMOTE_CONTROL_ENABLED, _remoteControlEnabled.value)
            putExtra(AudioConstants.EXTRA_RESULT_CODE, resultCode)
            if (resultData != null) {
                putExtra(AudioConstants.EXTRA_RESULT_DATA, resultData)
            }
            putExtra(AudioConstants.EXTRA_TARGET_IP, ip)
            putExtra(AudioConstants.EXTRA_TARGET_PORT, port)
            putExtra(AudioConstants.EXTRA_VIDEO_PORT, senderVideoPort)
            putExtra(AudioConstants.EXTRA_PREFER_HEVC, _preferHevc.value)
        }
        context.startForegroundService(intent)
    }

    fun stopSender() {
        val context = getApplication<Application>()
        val intent = Intent(context, AudioSenderService::class.java).apply {
            action = AudioConstants.ACTION_STOP_SENDER
        }
        context.startService(intent)
    }

    fun startReceiver() {
        val context = getApplication<Application>()
        val isPcSource = _receiverSourceType.value == ReceiverSourceType.COMPUTER
        val port = if (isPcSource) pcPort else (_targetPort.value.toIntOrNull() ?: AudioConstants.DEFAULT_PORT)
        val cleanPcIp = _pcIp.value.trim()
        val matchedPcChannel = if (isPcSource && NetworkUtils.isValidIpAddress(cleanPcIp)) {
            discoveredChannels.value.firstOrNull { it.ip == cleanPcIp && it.source == ChannelSource.PC }
        } else {
            null
        }
        val resolvedMediaMode = matchedPcChannel?.mediaMode ?: _pcMediaMode.value
        val resolvedVideoPort = matchedPcChannel?.videoPort ?: pcVideoPort

        if (isPcSource && NetworkUtils.isValidIpAddress(cleanPcIp)) {
            recordRecentConnection(
                ip = cleanPcIp,
                label = matchedPcChannel?.name ?: "Computador",
                type = RecentConnectionType.PC_AUDIO,
                port = port,
                mediaMode = resolvedMediaMode,
                videoPort = resolvedVideoPort
            )
        }

        val intent = Intent(context, AudioReceiverService::class.java).apply {
            action = AudioConstants.ACTION_START_RECEIVER
            putExtra(AudioConstants.EXTRA_LISTEN_PORT, port)
            putExtra(AudioConstants.EXTRA_PREFER_HEVC, _preferHevc.value)
            if (isPcSource) {
                putExtra(AudioConstants.EXTRA_PC_IP, cleanPcIp)
                putExtra(AudioConstants.EXTRA_PC_MEDIA_MODE, resolvedMediaMode.name)
                putExtra(AudioConstants.EXTRA_VIDEO_PORT, resolvedVideoPort)
            } else {
                putExtra(AudioConstants.EXTRA_VIDEO_PORT, AudioConstants.DEFAULT_PHONE_SCREEN_PORT)
            }
        }
        context.startForegroundService(intent)

        if (!isPcSource && _isPublicMode.value) {
            nsdDiscoveryManager.startAnnouncement(_channelName.value, port)
        }
    }

    fun stopReceiver() {
        val context = getApplication<Application>()
        val intent = Intent(context, AudioReceiverService::class.java).apply {
            action = AudioConstants.ACTION_STOP_RECEIVER
        }
        context.startService(intent)
        nsdDiscoveryManager.stopAnnouncement()
    }

    private fun recordRecentConnection(
        ip: String,
        label: String,
        type: RecentConnectionType,
        port: Int,
        mediaMode: PcMediaMode = PcMediaMode.AUDIO,
        videoPort: Int = AudioConstants.DEFAULT_VIDEO_PORT
    ) {
        val cleanIp = ip.trim()
        if (cleanIp.isEmpty() || cleanIp == "0.0.0.0" || cleanIp == "255.255.255.255") return
        val newItem = RecentConnection(
            ip = cleanIp,
            label = label.ifBlank { cleanIp },
            type = type,
            port = port,
            mediaMode = mediaMode,
            videoPort = videoPort,
            timestamp = System.currentTimeMillis()
        )
        val updated = buildList {
            add(newItem)
            addAll(_recentConnections.value.filterNot { it.ip == cleanIp && it.type == type })
        }.take(6)
        _recentConnections.value = updated
        saveRecentConnections(updated)
    }

    private fun loadRecentConnections(): List<RecentConnection> {
        val raw = prefs.getString("pref_recent_connections", null) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            buildList {
                for (i in 0 until array.length()) {
                    val obj = array.getJSONObject(i)
                    val ip = obj.optString("ip").trim()
                    if (ip.isEmpty()) continue
                    val type = runCatching {
                        RecentConnectionType.valueOf(obj.optString("type"))
                    }.getOrNull() ?: RecentConnectionType.PHONE_TARGET
                    val mediaMode = runCatching {
                        PcMediaMode.valueOf(obj.optString("mediaMode", PcMediaMode.AUDIO.name))
                    }.getOrNull() ?: PcMediaMode.AUDIO
                    add(
                        RecentConnection(
                            ip = ip,
                            label = obj.optString("label", ip),
                            type = type,
                            port = obj.optInt("port", AudioConstants.DEFAULT_PORT),
                            mediaMode = mediaMode,
                            videoPort = obj.optInt("videoPort", AudioConstants.DEFAULT_VIDEO_PORT),
                            timestamp = obj.optLong("timestamp", 0L)
                        )
                    )
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun saveRecentConnections(items: List<RecentConnection>) {
        val array = JSONArray()
        items.forEach { item ->
            array.put(
                JSONObject().apply {
                    put("ip", item.ip)
                    put("label", item.label)
                    put("type", item.type.name)
                    put("port", item.port)
                    put("mediaMode", item.mediaMode.name)
                    put("videoPort", item.videoPort)
                    put("timestamp", item.timestamp)
                }
            )
        }
        prefs.edit().putString("pref_recent_connections", array.toString()).apply()
    }

    override fun onCleared() {
        nsdDiscoveryManager.stopDiscovery()
        nsdDiscoveryManager.stopAnnouncement()
        super.onCleared()
    }
}
