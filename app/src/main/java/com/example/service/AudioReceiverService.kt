package com.example.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import android.view.Surface
import androidx.core.app.NotificationCompat
import com.example.MainActivity
import com.example.R
import com.example.audio.AudioConstants
import com.example.audio.AudioPcmUtils
import com.example.audio.JitterBuffer
import com.example.audio.PcMediaMode
import com.example.video.AvSyncController
import com.example.video.VideoStreamReceiver
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.io.InputStream
import java.net.ConnectException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetSocketAddress
import java.net.NoRouteToHostException
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Serviço de Foreground para receber áudio por UDP/TCP (de outro telemóvel ou do PC)
 * ou ligar-se directamente a um servidor de áudio no computador via TCP,
 * reproduzindo com AudioTrack em modo de baixa latência.
 */
class AudioReceiverService : Service() {

    private val serviceScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private var receiveJob: Job? = null
    private var playbackJob: Job? = null
    private var tcpServerJob: Job? = null
    private var pcClientJob: Job? = null

    private var audioTrack: AudioTrack? = null
    private var datagramSocket: DatagramSocket? = null
    private var tcpServerSocket: ServerSocket? = null
    private var tcpClientSocket: Socket? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    private val jitterBuffer = JitterBuffer()
    private val avSyncController = AvSyncController()
    private val isTcpStreamingActive = AtomicBoolean(false)
    private val videoReceiver by lazy { VideoStreamReceiver(::createTcpSocketForIp, avSyncController) }

    @Volatile
    private var latestUdpAudioSenderTsMs: Long = -1L

    companion object {
        private const val TAG = "AudioReceiverService"
        private const val NOTIFICATION_ID = 1002
        private const val CHANNEL_ID = "audio_bridge_receiver_channel"

        @Volatile
        private var activeInstance: AudioReceiverService? = null

        @Volatile
        private var pendingSurface: Surface? = null

        private val _isReceiving = MutableStateFlow(false)
        val isReceiving: StateFlow<Boolean> = _isReceiving.asStateFlow()

        private val _isConnecting = MutableStateFlow(false)
        val isConnecting: StateFlow<Boolean> = _isConnecting.asStateFlow()

        private val _isVideoReceiving = MutableStateFlow(false)
        val isVideoReceiving: StateFlow<Boolean> = _isVideoReceiving.asStateFlow()

        private val _videoWidth = MutableStateFlow(0)
        val videoWidth: StateFlow<Int> = _videoWidth.asStateFlow()

        private val _videoHeight = MutableStateFlow(0)
        val videoHeight: StateFlow<Int> = _videoHeight.asStateFlow()

        private val _videoFramesCount = MutableStateFlow(0L)
        val videoFramesCount: StateFlow<Long> = _videoFramesCount.asStateFlow()

        private val _activePcMediaMode = MutableStateFlow(PcMediaMode.AUDIO)
        val activePcMediaMode: StateFlow<PcMediaMode> = _activePcMediaMode.asStateFlow()

        private val _volume = MutableStateFlow(1.0f)
        val volume: StateFlow<Float> = _volume.asStateFlow()

        private val _isMuted = MutableStateFlow(false)
        val isMuted: StateFlow<Boolean> = _isMuted.asStateFlow()

        private var preMuteVolume = 1.0f
        private var lastIsPcMode = false

        private val _latencyMs = MutableStateFlow(0L)
        val latencyMs: StateFlow<Long> = _latencyMs.asStateFlow()

        private val _packetLossCount = MutableStateFlow(0)
        val packetLossCount: StateFlow<Int> = _packetLossCount.asStateFlow()

        private val _totalReceivedCount = MutableStateFlow(0)
        val totalReceivedCount: StateFlow<Int> = _totalReceivedCount.asStateFlow()

        private val _errorMessage = MutableStateFlow<String?>(null)
        val errorMessage: StateFlow<String?> = _errorMessage.asStateFlow()

        fun attachVideoSurface(surface: Surface?) {
            pendingSurface = surface
            activeInstance?.videoReceiver?.attachSurface(surface)
        }

        fun detachVideoSurface(surface: Surface) {
            if (pendingSurface === surface) {
                pendingSurface = null
            }
            activeInstance?.videoReceiver?.detachSurface(surface)
        }

        fun setVolume(vol: Float) {
            val clamped = vol.coerceIn(0f, 1f)
            if (clamped > 0f) {
                preMuteVolume = clamped
                _isMuted.value = false
            } else {
                _isMuted.value = true
            }
            _volume.value = clamped
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        activeInstance = this
        createNotificationChannel()
        serviceScope.launch {
            videoReceiver.isVideoReceiving.collect { _isVideoReceiving.value = it }
        }
        serviceScope.launch {
            videoReceiver.videoWidth.collect { _videoWidth.value = it }
        }
        serviceScope.launch {
            videoReceiver.videoHeight.collect { _videoHeight.value = it }
        }
        serviceScope.launch {
            videoReceiver.videoFramesCount.collect { _videoFramesCount.value = it }
        }
        pendingSurface?.let { videoReceiver.attachSurface(it) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action

        if (action == AudioConstants.ACTION_STOP_RECEIVER) {
            stopReceiver()
            stopSelf()
            return START_NOT_STICKY
        }

        if (action == AudioConstants.ACTION_TOGGLE_MUTE_RECEIVER) {
            toggleMute()
            return START_STICKY
        }

        if (action == AudioConstants.ACTION_START_RECEIVER) {
            val listenPort = intent.getIntExtra(AudioConstants.EXTRA_LISTEN_PORT, AudioConstants.DEFAULT_PORT)
            val pcIp = intent.getStringExtra(AudioConstants.EXTRA_PC_IP)?.trim().orEmpty()
            val defaultVideoPort = if (pcIp.isNotEmpty()) {
                AudioConstants.DEFAULT_VIDEO_PORT
            } else {
                AudioConstants.DEFAULT_PHONE_SCREEN_PORT
            }
            val videoPort = intent.getIntExtra(AudioConstants.EXTRA_VIDEO_PORT, defaultVideoPort)
            val preferHevc = intent.getBooleanExtra(AudioConstants.EXTRA_PREFER_HEVC, false)
            val pcMediaMode = intent.getStringExtra(AudioConstants.EXTRA_PC_MEDIA_MODE)?.let { raw ->
                runCatching { PcMediaMode.valueOf(raw) }.getOrNull()
            } ?: PcMediaMode.AUDIO

            lastIsPcMode = pcIp.isNotEmpty()
            _activePcMediaMode.value = if (lastIsPcMode) pcMediaMode else PcMediaMode.AUDIO

            if (_isMuted.value) {
                _isMuted.value = false
                if (_volume.value == 0f) {
                    _volume.value = preMuteVolume.coerceIn(0.15f, 1f)
                }
            }

            startForegroundServiceNotification(lastIsPcMode)
            acquireLocks()

            if (pcIp.isNotEmpty()) {
                startPcClientReceiver(pcIp, listenPort, pcMediaMode, videoPort)
            } else {
                startLocalNetworkReceiver(listenPort, videoPort, preferHevc)
            }
            AudioBridgeTileService.requestTileRefresh(this)
        }

        return START_STICKY
    }

    private fun toggleMute() {
        if (_isMuted.value || _volume.value == 0f) {
            val restored = preMuteVolume.coerceIn(0.15f, 1f)
            _isMuted.value = false
            _volume.value = restored
            try { audioTrack?.setVolume(restored) } catch (_: Exception) {}
        } else {
            preMuteVolume = _volume.value.coerceAtLeast(0.15f)
            _isMuted.value = true
            _volume.value = 0f
            try { audioTrack?.setVolume(0f) } catch (_: Exception) {}
        }
        updateNotification()
    }

    private fun buildStatusText(isPcMode: Boolean, muted: Boolean): String {
        return when {
            muted && _activePcMediaMode.value != PcMediaMode.VIDEO -> "Som silenciado"
            isPcMode && _activePcMediaMode.value == PcMediaMode.VIDEO -> "A ver o computador"
            isPcMode && _activePcMediaMode.value == PcMediaMode.AUDIO_VIDEO -> "A receber som e ecrã do computador"
            isPcMode -> "Ligado ao computador"
            _isVideoReceiving.value -> "A receber ecrã e som"
            else -> "Pronto a receber"
        }
    }

    private fun updateNotification() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(
            NOTIFICATION_ID,
            createNotification(buildStatusText(lastIsPcMode, _isMuted.value))
        )
    }

    private fun startForegroundServiceNotification(isPcMode: Boolean) {
        val notification = createNotification(buildStatusText(isPcMode, _isMuted.value))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun createNotification(contentText: String): Notification {
        val openAppIntent = PendingIntent.getActivity(
            this,
            200,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val mutePendingIntent = PendingIntent.getService(
            this,
            201,
            Intent(this, AudioReceiverService::class.java).apply {
                action = AudioConstants.ACTION_TOGGLE_MUTE_RECEIVER
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopPendingIntent = PendingIntent.getService(
            this,
            202,
            Intent(this, AudioReceiverService::class.java).apply {
                action = AudioConstants.ACTION_STOP_RECEIVER
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val muted = _isMuted.value || _volume.value == 0f
        val muteLabel = if (muted) getString(R.string.action_unmute) else getString(R.string.action_mute)

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("SinalLivre (Receptor)")
            .setContentText(contentText)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentIntent(openAppIntent)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(0, muteLabel, mutePendingIntent)
            .addAction(0, getString(R.string.action_stop), stopPendingIntent)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Recepção de Áudio em Directo",
                NotificationManager.IMPORTANCE_LOW
            )
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(channel)
        }
    }

    private fun acquireLocks() {
        if (wakeLock == null) {
            val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = powerManager.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "AudioBridge::ReceiverWakeLock"
            ).apply {
                acquire()
            }
        }

        if (wifiLock == null) {
            val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            wifiLock = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                wifiManager.createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "AudioBridge::WifiLock")
            } else {
                wifiManager.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "AudioBridge::WifiLock")
            }.apply {
                acquire()
            }
        }

        if (multicastLock == null) {
            try {
                val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                multicastLock = wifiManager.createMulticastLock("AudioBridge::ReceiverMulticastLock").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            } catch (e: Exception) {
                Log.w(TAG, "MulticastLock indisponível: ${e.message}")
            }
        }
    }

    private fun createAndStartAudioTrack(): AudioTrack? {
        return try {
            val minBufferSize = AudioTrack.getMinBufferSize(
                AudioConstants.SAMPLE_RATE,
                AudioConstants.CHANNEL_CONFIG_OUT,
                AudioConstants.AUDIO_FORMAT
            )
            val bufferSize = maxOf(if (minBufferSize > 0) minBufferSize else AudioConstants.PAYLOAD_SIZE_BYTES * 4, AudioConstants.PAYLOAD_SIZE_BYTES * 4)

            val audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()
            val audioFormat = AudioFormat.Builder()
                .setEncoding(AudioConstants.AUDIO_FORMAT)
                .setSampleRate(AudioConstants.SAMPLE_RATE)
                .setChannelMask(AudioConstants.CHANNEL_CONFIG_OUT)
                .build()

            var track: AudioTrack? = try {
                AudioTrack.Builder()
                    .setAudioAttributes(audioAttributes)
                    .setAudioFormat(audioFormat)
                    .setBufferSizeInBytes(bufferSize)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                    .build()
                    .takeIf { it.state == AudioTrack.STATE_INITIALIZED }
            } catch (_: Exception) {
                null
            }

            if (track == null) {
                track = AudioTrack.Builder()
                    .setAudioAttributes(audioAttributes)
                    .setAudioFormat(audioFormat)
                    .setBufferSizeInBytes(bufferSize)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build()
            }

            if (track.state != AudioTrack.STATE_INITIALIZED) {
                track.release()
                _errorMessage.value = "Altifalante indisponível neste dispositivo."
                return null
            }

            track.play()
            track.setVolume(_volume.value)
            audioTrack = track
            track
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao criar AudioTrack", e)
            _errorMessage.value = "Altifalante indisponível neste dispositivo."
            null
        }
    }

    /**
     * Cria um Socket TCP associado à interface Wi-Fi quando disponível (evita falhas
     * quando os Dados Móveis estão activos em paralelo com uma rede Wi-Fi local).
     */
    private fun createTcpSocketForIp(targetIp: String): Socket {
        if (!targetIp.startsWith("127.")) {
            try {
                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                val wifiNetwork = cm?.allNetworks?.firstOrNull { network ->
                    val caps = cm.getNetworkCapabilities(network)
                    caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                }
                val wifiSocket = wifiNetwork?.socketFactory?.createSocket()
                if (wifiSocket != null) {
                    return wifiSocket
                }
            } catch (e: Exception) {
                Log.w(TAG, "Socket via ConnectivityManager Wi-Fi indisponível: ${e.message}")
            }
        }
        return Socket()
    }

    /**
     * Modo 1: Liga-se directamente ao servidor TCP do computador (Wi-Fi ou cabo USB via ADB)
     * e reproduz áudio (PCM 44100 Hz), vídeo (H.264/JPEG) ou ambos em tempo real.
     */
    private fun startPcClientReceiver(
        pcIp: String,
        port: Int,
        mediaMode: PcMediaMode = PcMediaMode.AUDIO,
        videoPort: Int = AudioConstants.DEFAULT_VIDEO_PORT
    ) {
        stopReceiverResourcesOnly()
        _errorMessage.value = null
        _totalReceivedCount.value = 0
        _isConnecting.value = true
        _isReceiving.value = true

        val track = if (mediaMode != PcMediaMode.VIDEO) {
            createAndStartAudioTrack().also {
                if (it == null) {
                    _isConnecting.value = false
                    _isReceiving.value = false
                    stopSelf()
                    return
                }
            }
        } else {
            null
        }

        pcClientJob = serviceScope.launch {
            avSyncController.reset()
            val videoConnected = CompletableDeferred<Boolean>()
            val videoEnded = CompletableDeferred<Unit>()
            val audioConnectedFlag = AtomicBoolean(false)

            videoReceiver.start(
                pcIp = pcIp,
                videoPort = videoPort,
                connectTimeoutMs = if (mediaMode == PcMediaMode.AUDIO) 1500 else 4000,
                hasAudio = mediaMode != PcMediaMode.VIDEO,
                onConnected = {
                    _isConnecting.value = false
                    _activePcMediaMode.value = if (audioConnectedFlag.get() && track != null) {
                        PcMediaMode.AUDIO_VIDEO
                    } else if (mediaMode == PcMediaMode.VIDEO || !audioConnectedFlag.get()) {
                        PcMediaMode.VIDEO
                    } else {
                        PcMediaMode.AUDIO_VIDEO
                    }
                    updateNotification()
                    videoConnected.complete(true)
                },
                onConnectFailed = { err ->
                    videoConnected.complete(false)
                    videoEnded.complete(Unit)
                    if (mediaMode == PcMediaMode.VIDEO && _isReceiving.value) {
                        _errorMessage.value = when (err) {
                            is ConnectException -> "Não foi possível abrir o vídeo. Confirme que o SinalLivre está a partilhar no computador."
                            is SocketTimeoutException -> "O computador demorou a responder."
                            else -> "Não foi possível ligar ao vídeo do computador."
                        }
                    }
                },
                onStreamEnded = {
                    videoEnded.complete(Unit)
                }
            )

            if (mediaMode == PcMediaMode.VIDEO || track == null) {
                val ok = videoConnected.await()
                if (ok) {
                    videoEnded.await()
                    if (_isReceiving.value && _errorMessage.value == null) {
                        _errorMessage.value = "O computador terminou a partilha."
                    }
                }
                _isConnecting.value = false
                stopReceiver()
                stopSelf()
                return@launch
            }

            var audioErrorToReport: String? = null
            try {
                val socket = createTcpSocketForIp(pcIp).apply {
                    tcpNoDelay = true
                    receiveBufferSize = 64 * 1024
                    soTimeout = 5000
                }
                tcpClientSocket = socket
                socket.connect(InetSocketAddress(pcIp, port), 4000)

                audioConnectedFlag.set(true)
                _isConnecting.value = false
                isTcpStreamingActive.set(true)
                if (videoReceiver.isVideoReceiving.value) {
                    _activePcMediaMode.value = PcMediaMode.AUDIO_VIDEO
                } else {
                    _activePcMediaMode.value = PcMediaMode.AUDIO
                }
                updateNotification()

                streamPcmFromInputStream(socket.getInputStream(), track)

                if (videoReceiver.isVideoReceiving.value) {
                    _activePcMediaMode.value = PcMediaMode.VIDEO
                    updateNotification()
                    videoEnded.await()
                }

                if (_isReceiving.value && _errorMessage.value == null) {
                    _errorMessage.value = "O computador terminou a partilha."
                }
            } catch (e: ConnectException) {
                if (_isReceiving.value) {
                    val hasVideo = videoConnected.await()
                    if (hasVideo) {
                        _activePcMediaMode.value = PcMediaMode.VIDEO
                        updateNotification()
                        videoEnded.await()
                        if (_isReceiving.value && _errorMessage.value == null) {
                            _errorMessage.value = "O computador terminou a partilha."
                        }
                    } else {
                        Log.e(TAG, "Ligação recusada pelo PC ($pcIp:$port)", e)
                        audioErrorToReport = "Computador não encontrado. Confirme que o SinalLivre está aberto no computador."
                    }
                }
            } catch (e: SocketTimeoutException) {
                if (_isReceiving.value) {
                    val hasVideo = videoConnected.await()
                    if (hasVideo) {
                        _activePcMediaMode.value = PcMediaMode.VIDEO
                        updateNotification()
                        videoEnded.await()
                    } else {
                        Log.e(TAG, "Timeout ao ligar ao PC ($pcIp:$port)", e)
                        audioErrorToReport = "O computador demorou a responder. Confirme que estão no mesmo Wi-Fi."
                    }
                }
            } catch (e: NoRouteToHostException) {
                if (_isReceiving.value) {
                    Log.e(TAG, "Sem rota para o PC ($pcIp:$port)", e)
                    audioErrorToReport = "Computador inacessível. Confirme que estão no mesmo Wi-Fi."
                }
            } catch (e: UnknownHostException) {
                if (_isReceiving.value) {
                    Log.e(TAG, "Host desconhecido ($pcIp)", e)
                    audioErrorToReport = "Endereço do computador inválido."
                }
            } catch (e: Exception) {
                if (_isReceiving.value) {
                    Log.e(TAG, "Erro ao ligar ao PC ($pcIp:$port)", e)
                    audioErrorToReport = "Não foi possível ligar ao computador."
                }
            } finally {
                if (audioErrorToReport != null && _errorMessage.value == null) {
                    _errorMessage.value = audioErrorToReport
                }
                _isConnecting.value = false
                isTcpStreamingActive.set(false)
                stopReceiver()
                stopSelf()
            }
        }
    }

    /**
     * Modo 2: Escuta na rede local em UDP (outro telemóvel ou PC), TCP áudio e TCP vídeo (Telemóvel -> Telemóvel).
     */
    private fun startLocalNetworkReceiver(
        port: Int,
        videoPort: Int = AudioConstants.DEFAULT_PHONE_SCREEN_PORT,
        preferHevc: Boolean = false
    ) {
        stopReceiverResourcesOnly()
        _errorMessage.value = null
        _totalReceivedCount.value = 0
        _isConnecting.value = false
        latestUdpAudioSenderTsMs = -1L
        jitterBuffer.reset()
        avSyncController.reset()

        val track = createAndStartAudioTrack()
        if (track == null) {
            stopSelf()
            return
        }

        try {
            val socket = DatagramSocket(null).apply {
                reuseAddress = true
                broadcast = true
                receiveBufferSize = 1024 * 1024
                soTimeout = 2000
                bind(InetSocketAddress(port))
            }
            datagramSocket = socket
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao abrir porta UDP $port", e)
            _errorMessage.value = "Não foi possível iniciar a recepção na rede."
            stopReceiver()
            stopSelf()
            return
        }

        _isReceiving.value = true

        // Servidor de vídeo TCP na porta 5003 para receber partilha de ecrã de outro telemóvel
        videoReceiver.startTcpServer(
            videoPort = videoPort,
            preferHevc = preferHevc,
            hasAudio = true,
            onClientConnected = { updateNotification() },
            onClientDisconnected = {
                avSyncController.reset()
                updateNotification()
            }
        )

        // Thread UDP: recebe pacotes AudioBridge com cabeçalho de 8 bytes
        receiveJob = serviceScope.launch {
            val buffer = ByteArray(8192)
            val packet = DatagramPacket(buffer, buffer.size)

            while (_isReceiving.value) {
                try {
                    packet.length = buffer.size
                    datagramSocket?.receive(packet)
                    val len = packet.length
                    if (len >= AudioConstants.HEADER_SIZE_BYTES) {
                        val header = AudioPcmUtils.decodePacketHeader(buffer)
                        if (header != null) {
                            val (seq, timestampMs) = header
                            val payloadSize = AudioPcmUtils.alignPcmBufferLength(len - AudioConstants.HEADER_SIZE_BYTES)
                            if (payloadSize > 0) {
                                val payload = ByteArray(payloadSize)
                                System.arraycopy(buffer, AudioConstants.HEADER_SIZE_BYTES, payload, 0, payloadSize)

                                latestUdpAudioSenderTsMs = timestampMs.toLong()
                                jitterBuffer.offer(seq, timestampMs, payload)

                                _latencyMs.value = jitterBuffer.currentLatencyMs.get()
                                _totalReceivedCount.value = jitterBuffer.totalReceivedCount.get()
                                _packetLossCount.value = jitterBuffer.totalLostCount.get()
                            }
                        }
                    }
                } catch (_: SocketTimeoutException) {
                    // Timeout normal quando não há pacotes a chegar
                } catch (e: Exception) {
                    if (_isReceiving.value) {
                        Log.e(TAG, "Erro na recepção UDP", e)
                    }
                }
            }
        }

        // Thread de reprodução UDP (pausa automaticamente enquanto um cliente TCP estiver ativo)
        playbackJob = serviceScope.launch {
            var lastAppliedVolume = _volume.value
            while (_isReceiving.value) {
                val currentVol = _volume.value
                if (currentVol != lastAppliedVolume) {
                    track.setVolume(currentVol)
                    lastAppliedVolume = currentVol
                }

                if (isTcpStreamingActive.get()) {
                    Thread.sleep(20)
                    continue
                }

                val pcmData = jitterBuffer.pollNextPayload()
                if (pcmData.isNotEmpty()) {
                    val senderTs = latestUdpAudioSenderTsMs
                    if (senderTs > 0L) {
                        val playoutLag = jitterBuffer.currentLatencyMs.get() + 28L
                        avSyncController.onAudioTimestamp(senderTs, System.currentTimeMillis(), playoutLag)
                    }
                    track.write(pcmData, 0, pcmData.size, AudioTrack.WRITE_BLOCKING)
                }
            }
        }

        // Thread TCP Server: permite que um PC envie áudio em bruto directamente para o telemóvel via TCP
        tcpServerJob = serviceScope.launch {
            try {
                val server = ServerSocket().apply {
                    reuseAddress = true
                    bind(InetSocketAddress(port))
                }
                tcpServerSocket = server

                while (_isReceiving.value) {
                    try {
                        val client = server.accept().apply {
                            tcpNoDelay = true
                            soTimeout = 5000
                        }
                        tcpClientSocket = client
                        isTcpStreamingActive.set(true)
                        streamPcmFromInputStream(client.getInputStream(), track)
                    } catch (e: Exception) {
                        if (_isReceiving.value) {
                            Log.w(TAG, "Sessão TCP encerrada: ${e.message}")
                        }
                    } finally {
                        isTcpStreamingActive.set(false)
                        try {
                            tcpClientSocket?.close()
                        } catch (_: Exception) {}
                        tcpClientSocket = null
                    }
                }
            } catch (e: Exception) {
                if (_isReceiving.value) {
                    Log.w(TAG, "Servidor TCP na porta $port indisponível: ${e.message}")
                }
            }
        }
    }

    /**
     * Lê o fluxo contínuo PCM 16-bit Estéreo de um InputStream TCP garantindo
     * alinhamento exato de 4 bytes por amostra estéreo para evitar ruído ou troca de canais.
     */
    private fun streamPcmFromInputStream(inputStream: InputStream, track: AudioTrack) {
        val readBuffer = ByteArray(AudioConstants.PAYLOAD_SIZE_BYTES + 4)
        var leftoverBytes = 0
        var lastAppliedVolume = _volume.value

        while (_isReceiving.value) {
            val currentVol = _volume.value
            if (currentVol != lastAppliedVolume) {
                track.setVolume(currentVol)
                lastAppliedVolume = currentVol
            }

            val bytesRead = try {
                inputStream.read(readBuffer, leftoverBytes, readBuffer.size - leftoverBytes)
            } catch (_: SocketTimeoutException) {
                continue
            }

            if (bytesRead == -1) {
                break
            }

            if (bytesRead > 0) {
                val totalBytes = leftoverBytes + bytesRead
                val alignedBytes = AudioPcmUtils.alignPcmBufferLength(totalBytes)

                if (alignedBytes > 0) {
                    track.write(readBuffer, 0, alignedBytes, AudioTrack.WRITE_BLOCKING)
                    _totalReceivedCount.value = _totalReceivedCount.value + 1
                }

                val remaining = totalBytes - alignedBytes
                if (remaining > 0) {
                    System.arraycopy(readBuffer, alignedBytes, readBuffer, 0, remaining)
                }
                leftoverBytes = remaining
            }
        }
    }

    private fun stopReceiverResourcesOnly() {
        _isReceiving.value = false
        _isConnecting.value = false
        isTcpStreamingActive.set(false)
        latestUdpAudioSenderTsMs = -1L
        avSyncController.reset()
        videoReceiver.stop()

        receiveJob?.cancel()
        playbackJob?.cancel()
        tcpServerJob?.cancel()
        pcClientJob?.cancel()
        receiveJob = null
        playbackJob = null
        tcpServerJob = null
        pcClientJob = null

        try {
            datagramSocket?.close()
        } catch (_: Exception) {}
        datagramSocket = null

        try {
            tcpClientSocket?.close()
        } catch (_: Exception) {}
        tcpClientSocket = null

        try {
            tcpServerSocket?.close()
        } catch (_: Exception) {}
        tcpServerSocket = null

        try {
            audioTrack?.let {
                if (it.playState == AudioTrack.PLAYSTATE_PLAYING) {
                    it.stop()
                }
                it.release()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao libertar AudioTrack", e)
        }
        audioTrack = null
    }

    private fun stopReceiver() {
        stopReceiverResourcesOnly()
        releaseLocks()
        AudioBridgeTileService.requestTileRefresh(this)
    }

    private fun releaseLocks() {
        try {
            wakeLock?.let {
                if (it.isHeld) it.release()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao libertar WakeLock", e)
        }
        wakeLock = null

        try {
            wifiLock?.let {
                if (it.isHeld) it.release()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao libertar WifiLock", e)
        }
        wifiLock = null

        try {
            multicastLock?.let {
                if (it.isHeld) it.release()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao libertar MulticastLock", e)
        }
        multicastLock = null
    }

    override fun onDestroy() {
        if (activeInstance === this) {
            activeInstance = null
        }
        videoReceiver.destroy()
        stopReceiver()
        serviceScope.cancel()
        super.onDestroy()
    }
}
