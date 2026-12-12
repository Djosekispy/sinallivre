package com.example.service

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.example.MainActivity
import com.example.R
import com.example.audio.AudioConstants
import com.example.audio.AudioPcmUtils
import com.example.audio.PhoneMediaMode
import com.example.remote.SinalLivreAccessibilityService
import com.example.utils.NetworkUtils
import com.example.video.ScreenCaptureStreamer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import kotlin.math.sin

enum class AudioSourceType {
    SYSTEM_AUDIO, MICROPHONE
}

/**
 * Serviço em primeiro plano responsável por capturar o áudio do microfone ou do sistema
 * através da classe AudioRecord e transmiti-lo em tempo real via pacotes UDP.
 */
class AudioSenderService : Service() {

    private val serviceScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private var captureJob: Job? = null

    private var mediaProjection: MediaProjection? = null
    private var projectionCallback: MediaProjection.Callback? = null
    private var audioRecord: AudioRecord? = null
    private var datagramSocket: DatagramSocket? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    private var screenCaptureStreamer: ScreenCaptureStreamer? = null
    private var isRemoteControlSessionEnabled: Boolean = false

    companion object {
        private const val TAG = "AudioSenderService"
        private const val NOTIFICATION_ID = 1001
        private const val CHANNEL_ID = "audio_bridge_sender_channel"

        private val _isTransmitting = MutableStateFlow(false)
        val isTransmitting: StateFlow<Boolean> = _isTransmitting.asStateFlow()

        private val _audioPeakLevel = MutableStateFlow(0f)
        val audioPeakLevel: StateFlow<Float> = _audioPeakLevel.asStateFlow()

        private val _packetsSentCount = MutableStateFlow(0L)
        val packetsSentCount: StateFlow<Long> = _packetsSentCount.asStateFlow()

        private val _videoFramesSentCount = MutableStateFlow(0L)
        val videoFramesSentCount: StateFlow<Long> = _videoFramesSentCount.asStateFlow()

        private val _videoQualityLabel = MutableStateFlow("Estável")
        val videoQualityLabel: StateFlow<String> = _videoQualityLabel.asStateFlow()

        private val _activeVideoCodecLabel = MutableStateFlow("H.264")
        val activeVideoCodecLabel: StateFlow<String> = _activeVideoCodecLabel.asStateFlow()

        private val _remoteControlActive = MutableStateFlow(false)
        val remoteControlActive: StateFlow<Boolean> = _remoteControlActive.asStateFlow()

        private val _errorMessage = MutableStateFlow<String?>(null)
        val errorMessage: StateFlow<String?> = _errorMessage.asStateFlow()

        private val _isTestToneEnabled = MutableStateFlow(false)
        val isTestToneEnabled: StateFlow<Boolean> = _isTestToneEnabled.asStateFlow()

        private val _audioSourceType = MutableStateFlow(AudioSourceType.SYSTEM_AUDIO)
        val audioSourceType: StateFlow<AudioSourceType> = _audioSourceType.asStateFlow()

        private val _phoneMediaMode = MutableStateFlow(PhoneMediaMode.AUDIO)
        val phoneMediaMode: StateFlow<PhoneMediaMode> = _phoneMediaMode.asStateFlow()

        private val _isMuted = MutableStateFlow(false)
        val isMuted: StateFlow<Boolean> = _isMuted.asStateFlow()

        fun setTestToneEnabled(enabled: Boolean) {
            _isTestToneEnabled.value = enabled
        }

        fun setAudioSourceType(type: AudioSourceType) {
            _audioSourceType.value = type
        }

        fun setPhoneMediaMode(mode: PhoneMediaMode) {
            _phoneMediaMode.value = mode
        }

        fun setMuted(muted: Boolean) {
            _isMuted.value = muted
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        val streamer = ScreenCaptureStreamer(
            context = this,
            onRemoteCommand = { cmd ->
                if (isRemoteControlSessionEnabled) {
                    val a11y = SinalLivreAccessibilityService.instance
                    if (a11y != null) {
                        a11y.dispatchCommand(cmd)
                    }
                }
            },
            onStreamError = { msg ->
                _errorMessage.value = msg
                if (_phoneMediaMode.value == PhoneMediaMode.VIDEO) {
                    stopTransmission()
                    stopSelf()
                }
            }
        )
        screenCaptureStreamer = streamer
        serviceScope.launch {
            streamer.framesSentCount.collect { _videoFramesSentCount.value = it }
        }
        serviceScope.launch {
            streamer.qualityTier.collect { _videoQualityLabel.value = it.labelPt }
        }
        serviceScope.launch {
            streamer.activeCodecLabel.collect { _activeVideoCodecLabel.value = it }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action

        if (action == AudioConstants.ACTION_STOP_SENDER) {
            stopTransmission()
            stopSelf()
            return START_NOT_STICKY
        }

        if (action == AudioConstants.ACTION_TOGGLE_MUTE_SENDER) {
            _isMuted.value = !_isMuted.value
            updateNotification()
            return START_STICKY
        }

        if (action == AudioConstants.ACTION_START_SENDER) {
            val sourceName = intent.getStringExtra(AudioConstants.EXTRA_AUDIO_SOURCE)
            if (sourceName != null) {
                runCatching { AudioSourceType.valueOf(sourceName) }.getOrNull()?.let {
                    _audioSourceType.value = it
                }
            }

            val mediaModeName = intent.getStringExtra(AudioConstants.EXTRA_PHONE_MEDIA_MODE)
            if (mediaModeName != null) {
                runCatching { PhoneMediaMode.valueOf(mediaModeName) }.getOrNull()?.let {
                    _phoneMediaMode.value = it
                }
            }

            val resultCode = intent.getIntExtra(AudioConstants.EXTRA_RESULT_CODE, -1)
            @Suppress("DEPRECATION")
            val resultData = intent.getParcelableExtra<Intent>(AudioConstants.EXTRA_RESULT_DATA)
            val targetIp = intent.getStringExtra(AudioConstants.EXTRA_TARGET_IP)?.trim() ?: ""
            val targetPort = intent.getIntExtra(AudioConstants.EXTRA_TARGET_PORT, AudioConstants.DEFAULT_PORT)
            val videoPort = intent.getIntExtra(AudioConstants.EXTRA_VIDEO_PORT, AudioConstants.DEFAULT_VIDEO_PORT)
            val remoteEnabled = intent.getBooleanExtra(AudioConstants.EXTRA_REMOTE_CONTROL_ENABLED, false)
            val preferHevc = intent.getBooleanExtra(AudioConstants.EXTRA_PREFER_HEVC, false)

            if (targetIp.isBlank()) {
                _errorMessage.value = "Escolha um computador ou telemóvel de destino."
                stopSelf()
                return START_NOT_STICKY
            }

            isRemoteControlSessionEnabled = remoteEnabled && _phoneMediaMode.value != PhoneMediaMode.AUDIO
            _remoteControlActive.value = isRemoteControlSessionEnabled && SinalLivreAccessibilityService.instance != null
            _isMuted.value = false
            startForegroundServiceNotification(_audioSourceType.value, _phoneMediaMode.value)
            startCaptureAndStream(
                resultCode = resultCode,
                resultData = resultData,
                targetIp = targetIp,
                targetPort = targetPort,
                videoPort = videoPort,
                preferHevc = preferHevc,
                sourceType = _audioSourceType.value,
                mediaMode = _phoneMediaMode.value
            )
        }

        return START_STICKY
    }

    private fun startForegroundServiceNotification(sourceType: AudioSourceType, mediaMode: PhoneMediaMode) {
        val notification = createNotification(buildStatusText(sourceType, mediaMode, _isMuted.value))
        val needsProjection = sourceType == AudioSourceType.SYSTEM_AUDIO || mediaMode != PhoneMediaMode.AUDIO
        val needsMic = mediaMode != PhoneMediaMode.VIDEO && sourceType == AudioSourceType.MICROPHONE

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val fgType = when {
                needsProjection && needsMic ->
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                needsProjection -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                else -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            startForeground(NOTIFICATION_ID, notification, fgType)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val fgType = if (needsProjection) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION else 0
            if (fgType != 0) {
                startForeground(NOTIFICATION_ID, notification, fgType)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildStatusText(
        sourceType: AudioSourceType,
        mediaMode: PhoneMediaMode,
        muted: Boolean
    ): String {
        val remoteSuffix = if (isRemoteControlSessionEnabled && SinalLivreAccessibilityService.instance != null) {
            " • Controlo remoto"
        } else {
            ""
        }
        return when {
            mediaMode == PhoneMediaMode.VIDEO -> "Partilha de ecrã activa$remoteSuffix"
            mediaMode == PhoneMediaMode.AUDIO_VIDEO && muted -> "Ecrã activo (áudio silenciado)$remoteSuffix"
            mediaMode == PhoneMediaMode.AUDIO_VIDEO -> "Partilha de ecrã e áudio activa$remoteSuffix"
            muted -> "Emissão silenciada"
            sourceType == AudioSourceType.MICROPHONE -> "Microfone em directo"
            else -> "Transmissão de áudio activa"
        }
    }

    private fun updateNotification() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(
            NOTIFICATION_ID,
            createNotification(buildStatusText(_audioSourceType.value, _phoneMediaMode.value, _isMuted.value))
        )
    }

    private fun createNotification(contentText: String): Notification {
        val openAppIntent = PendingIntent.getActivity(
            this,
            100,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val mutePendingIntent = PendingIntent.getService(
            this,
            101,
            Intent(this, AudioSenderService::class.java).apply {
                action = AudioConstants.ACTION_TOGGLE_MUTE_SENDER
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopPendingIntent = PendingIntent.getService(
            this,
            102,
            Intent(this, AudioSenderService::class.java).apply {
                action = AudioConstants.ACTION_STOP_SENDER
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val muted = _isMuted.value
        val muteLabel = if (muted) getString(R.string.action_unmute) else getString(R.string.action_mute)

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("SinalLivre (Emissor)")
            .setContentText(contentText)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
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
                "Transmissão de Áudio em Directo",
                NotificationManager.IMPORTANCE_LOW
            )
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(channel)
        }
    }

    /**
     * Inicializa o AudioRecord para captura estável do microfone em tempo real,
     * configurando o buffer de streaming e aplicando fallback automático de Estéreo para Mono.
     */
    @SuppressLint("MissingPermission")
    private fun createMicrophoneAudioRecord(): Pair<AudioRecord?, Boolean> {
        val hasPermission = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED

        if (!hasPermission) {
            _errorMessage.value = "Precisa de permitir o acesso ao microfone."
            return Pair(null, false)
        }

        // 1. Tenta captura em Mono primeiro (mais estável e nativo para microfones Android), depois Estéreo se desejado;
        // aqui tentamos Estéreo e caímos para Mono, ou Mono diretamente para máxima estabilidade em streaming de voz.
        // Usar Mono primeiro garante menor latência de hardware e compatibilidade universal em todos os dispositivos.
        val configs = listOf(
            Pair(AudioFormat.CHANNEL_IN_MONO, true),
            Pair(AudioFormat.CHANNEL_IN_STEREO, false)
        )
        val audioSources = listOf(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            MediaRecorder.AudioSource.MIC
        )

        for (audioSrc in audioSources) {
            for ((channelMask, isMono) in configs) {
                try {
                    val minBuffer = AudioRecord.getMinBufferSize(
                        AudioConstants.SAMPLE_RATE,
                        channelMask,
                        AudioConstants.AUDIO_FORMAT
                    )
                    if (minBuffer <= 0) continue

                    // Buffer reduzido (3 pacotes = 60ms) para minimizar latência de captura no microfone
                    val frameBytes = if (isMono) AudioConstants.PAYLOAD_SIZE_BYTES / 2 else AudioConstants.PAYLOAD_SIZE_BYTES
                    val bufferSize = maxOf(minBuffer, frameBytes * 3)

                    val record = AudioRecord.Builder()
                        .setAudioSource(audioSrc)
                        .setAudioFormat(
                            AudioFormat.Builder()
                                .setEncoding(AudioConstants.AUDIO_FORMAT)
                                .setSampleRate(AudioConstants.SAMPLE_RATE)
                                .setChannelMask(channelMask)
                                .build()
                        )
                        .setBufferSizeInBytes(bufferSize)
                        .build()

                    if (record.state == AudioRecord.STATE_INITIALIZED) {
                        Log.d(TAG, "AudioRecord do microfone inicializado (src=$audioSrc, isMono=$isMono, buffer=$bufferSize bytes)")
                        return Pair(record, isMono)
                    }
                    record.release()
                } catch (e: Exception) {
                    Log.w(TAG, "Falha ao inicializar AudioRecord (src=$audioSrc, isMono=$isMono): ${e.message}")
                }
            }
        }

        return Pair(null, false)
    }

    @SuppressLint("MissingPermission")
    private fun startCaptureAndStream(
        resultCode: Int,
        resultData: Intent?,
        targetIp: String,
        targetPort: Int,
        videoPort: Int,
        preferHevc: Boolean,
        sourceType: AudioSourceType,
        mediaMode: PhoneMediaMode
    ) {
        captureJob?.cancel()
        _errorMessage.value = null
        _packetsSentCount.value = 0L
        _videoFramesSentCount.value = 0L

        captureJob = serviceScope.launch {
            try {
                val targetIps = NetworkUtils.parseIpList(targetIp)
                if (targetIps.isEmpty()) {
                    _errorMessage.value = "Escolha um computador ou endereço de destino."
                    stopSelf()
                    return@launch
                }

                val needsProjection = mediaMode != PhoneMediaMode.AUDIO || sourceType == AudioSourceType.SYSTEM_AUDIO
                val projection: MediaProjection? = if (needsProjection) {
                    if (resultData == null || resultCode != -1) {
                        _errorMessage.value = "Precisa de autorizar a partilha de ecrã ou áudio."
                        stopSelf()
                        return@launch
                    }
                    val projectionManager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                    val obtained = projectionManager.getMediaProjection(resultCode, resultData)
                    if (obtained == null) {
                        _errorMessage.value = "Não foi possível iniciar a captura do dispositivo."
                        stopSelf()
                        return@launch
                    }
                    mediaProjection = obtained
                    val callback = object : MediaProjection.Callback() {
                        override fun onStop() {
                            stopTransmission()
                            stopSelf()
                        }
                    }
                    projectionCallback = callback
                    obtained.registerCallback(callback, Handler(Looper.getMainLooper()))
                    obtained
                } else {
                    null
                }

                acquireLocks()

                if (mediaMode != PhoneMediaMode.AUDIO && projection != null) {
                    val primaryVideoIp = targetIps.firstOrNull { !it.endsWith(".255") && it != "255.255.255.255" }
                    if (primaryVideoIp == null) {
                        _errorMessage.value = "Escolha um dispositivo específico para partilhar o ecrã."
                        cleanupResources()
                        stopSelf()
                        return@launch
                    }
                    screenCaptureStreamer?.start(
                        mediaProjection = projection,
                        targetIp = primaryVideoIp,
                        videoPort = videoPort,
                        preferHevc = preferHevc
                    )
                }

                if (mediaMode == PhoneMediaMode.VIDEO) {
                    _isTransmitting.value = true
                    AudioBridgeTileService.requestTileRefresh(this@AudioSenderService)
                    while (_isTransmitting.value) {
                        _remoteControlActive.value = isRemoteControlSessionEnabled && SinalLivreAccessibilityService.instance != null
                        delay(250L)
                    }
                    return@launch
                }

                var isMonoCapture = false
                val record: AudioRecord?

                if (sourceType == AudioSourceType.MICROPHONE) {
                    val micPair = createMicrophoneAudioRecord()
                    record = micPair.first
                    isMonoCapture = micPair.second

                    if (record == null) {
                        if (_errorMessage.value == null) {
                            _errorMessage.value = "Não foi possível inicializar o microfone."
                        }
                        stopSelf()
                        return@launch
                    }
                } else {
                    val config = AudioPlaybackCaptureConfiguration.Builder(projection!!)
                        .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                        .addMatchingUsage(AudioAttributes.USAGE_GAME)
                        .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                        .build()

                    val playbackPair = createSystemPlaybackAudioRecord(config)
                    record = playbackPair.first
                    isMonoCapture = playbackPair.second
                }

                if (record == null) {
                    _errorMessage.value = "Não foi possível iniciar o som."
                    stopSelf()
                    return@launch
                }

                audioRecord = record

                if (record.state != AudioRecord.STATE_INITIALIZED) {
                    _errorMessage.value = "Não foi possível iniciar o som."
                    stopSelf()
                    return@launch
                }

                val socket = NetworkUtils.createBoundSenderDatagramSocket(this@AudioSenderService, targetIps)
                datagramSocket = socket
                val targetAddresses = targetIps.map { InetAddress.getByName(it) }

                record.startRecording()
                if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                    _errorMessage.value = "A captura de áudio está ocupada ou indisponível."
                    stopSelf()
                    return@launch
                }

                _isTransmitting.value = true
                AudioBridgeTileService.requestTileRefresh(this@AudioSenderService)

                val payloadBuffer = ByteArray(AudioConstants.PAYLOAD_SIZE_BYTES)
                val monoReadBuffer = if (isMonoCapture) ByteArray(AudioConstants.PAYLOAD_SIZE_BYTES / 2) else ByteArray(0)
                val packetBuffer = ByteArray(AudioConstants.PACKET_SIZE_BYTES)
                var sequenceNumber = 0
                var totalSent = 0L

                var toneSampleIndex = 0.0
                val toneFrequency = 440.0
                val toneSampleRate = AudioConstants.SAMPLE_RATE.toDouble()

                while (_isTransmitting.value) {
                    var bytesRead = 0

                    if (_isTestToneEnabled.value) {
                        var i = 0
                        while (i < payloadBuffer.size - 3) {
                            val sampleVal = (sin(2.0 * Math.PI * toneFrequency * toneSampleIndex / toneSampleRate) * 16000.0).toInt()
                            toneSampleIndex += 1.0

                            payloadBuffer[i] = (sampleVal and 0xFF).toByte()
                            payloadBuffer[i + 1] = ((sampleVal shr 8) and 0xFF).toByte()
                            payloadBuffer[i + 2] = (sampleVal and 0xFF).toByte()
                            payloadBuffer[i + 3] = ((sampleVal shr 8) and 0xFF).toByte()

                            i += 4
                        }
                        bytesRead = payloadBuffer.size
                        Thread.sleep(AudioConstants.DURATION_MS_PER_PACKET.toLong())
                    } else if (isMonoCapture) {
                        // Leitura bloqueante para garantir blocos completos e estáveis de 20ms do microfone
                        val readResult = record.read(monoReadBuffer, 0, monoReadBuffer.size, AudioRecord.READ_BLOCKING)
                        if (readResult > 0) {
                            bytesRead = AudioPcmUtils.convertMonoToStereoPcm16(
                                monoData = monoReadBuffer,
                                readBytes = readResult,
                                stereoOut = payloadBuffer
                            )
                        } else if (readResult < 0) {
                            Log.e(TAG, "Erro na leitura do AudioRecord (Mono): $readResult")
                            _errorMessage.value = "Não foi possível captar o microfone."
                            break
                        }
                    } else {
                        val readResult = record.read(payloadBuffer, 0, payloadBuffer.size, AudioRecord.READ_BLOCKING)
                        if (readResult > 0) {
                            bytesRead = AudioPcmUtils.alignPcmBufferLength(readResult)
                        } else if (readResult < 0) {
                            Log.e(TAG, "Erro na leitura do AudioRecord (Estéreo): $readResult")
                            _errorMessage.value = "Não foi possível captar o som do telemóvel."
                            break
                        }
                    }

                    if (bytesRead > 0) {
                        if (_isMuted.value) {
                            payloadBuffer.fill(0, 0, bytesRead)
                        }
                        _audioPeakLevel.value = AudioPcmUtils.calculatePeakAmplitude(payloadBuffer, bytesRead)

                        val timestampMs = (System.currentTimeMillis() and 0x7FFFFFFF).toInt()
                        AudioPcmUtils.encodePacketHeader(sequenceNumber++, timestampMs, packetBuffer)

                        System.arraycopy(payloadBuffer, 0, packetBuffer, AudioConstants.HEADER_SIZE_BYTES, bytesRead)

                        val packetLength = AudioConstants.HEADER_SIZE_BYTES + bytesRead
                        var sentAny = false
                        var lastSendError: Exception? = null
                        for (address in targetAddresses) {
                            try {
                                val datagramPacket = DatagramPacket(
                                    packetBuffer,
                                    packetLength,
                                    address,
                                    targetPort
                                )
                                socket.send(datagramPacket)
                                sentAny = true
                            } catch (sendEx: Exception) {
                                lastSendError = sendEx
                                Log.w(TAG, "Falha ao enviar pacote UDP para ${address.hostAddress}: ${sendEx.message}")
                            }
                        }

                        if (sentAny) {
                            totalSent++
                            _packetsSentCount.value = totalSent
                        } else if (lastSendError != null) {
                            throw lastSendError
                        }
                    }
                }

            } catch (e: Exception) {
                Log.e(TAG, "Erro na transmissão de áudio", e)
                if (_isTransmitting.value) {
                    _errorMessage.value = "A ligação caiu durante a partilha."
                }
            } finally {
                cleanupResources()
            }
        }
    }

    private fun stopTransmission() {
        _isTransmitting.value = false
        cleanupResources()
        captureJob?.cancel()
        captureJob = null
    }

    @Synchronized
    private fun cleanupResources() {
        try {
            screenCaptureStreamer?.stop()
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao parar ScreenCaptureStreamer", e)
        }

        try {
            audioRecord?.let {
                if (it.state == AudioRecord.STATE_INITIALIZED && it.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                    it.stop()
                }
                it.release()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao libertar AudioRecord", e)
        }
        audioRecord = null

        try {
            projectionCallback?.let { mediaProjection?.unregisterCallback(it) }
            mediaProjection?.stop()
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao libertar MediaProjection", e)
        }
        mediaProjection = null
        projectionCallback = null

        try {
            datagramSocket?.close()
        } catch (e: Exception) {
            Log.e(TAG, "Erro ao fechar DatagramSocket", e)
        }
        datagramSocket = null

        isRemoteControlSessionEnabled = false
        _remoteControlActive.value = false
        _isTransmitting.value = false
        _isMuted.value = false
        _audioPeakLevel.value = 0f
        releaseLocks()
        AudioBridgeTileService.requestTileRefresh(this)
    }

    @SuppressLint("MissingPermission")
    private fun createSystemPlaybackAudioRecord(
        config: AudioPlaybackCaptureConfiguration
    ): Pair<AudioRecord?, Boolean> {
        val configs = listOf(
            Pair(AudioConstants.CHANNEL_CONFIG_IN, false),
            Pair(AudioFormat.CHANNEL_IN_MONO, true)
        )
        for ((channelMask, isMono) in configs) {
            try {
                val minBuffer = AudioRecord.getMinBufferSize(
                    AudioConstants.SAMPLE_RATE,
                    channelMask,
                    AudioConstants.AUDIO_FORMAT
                )
                val frameBytes = if (isMono) AudioConstants.PAYLOAD_SIZE_BYTES / 2 else AudioConstants.PAYLOAD_SIZE_BYTES
                val bufferSize = maxOf(if (minBuffer > 0) minBuffer * 2 else frameBytes * 4, frameBytes * 6)

                val record = AudioRecord.Builder()
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioConstants.AUDIO_FORMAT)
                            .setSampleRate(AudioConstants.SAMPLE_RATE)
                            .setChannelMask(channelMask)
                            .build()
                    )
                    .setBufferSizeInBytes(bufferSize)
                    .setAudioPlaybackCaptureConfig(config)
                    .build()

                if (record.state == AudioRecord.STATE_INITIALIZED) {
                    Log.d(TAG, "AudioPlaybackCapture inicializado (isMono=$isMono, buffer=$bufferSize bytes)")
                    return Pair(record, isMono)
                }
                record.release()
            } catch (e: Exception) {
                Log.w(TAG, "Falha ao inicializar AudioPlaybackCapture (isMono=$isMono): ${e.message}")
            }
        }
        return Pair(null, false)
    }

    private fun acquireLocks() {
        if (wakeLock == null) {
            val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = powerManager.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "AudioBridge::SenderWakeLock"
            ).apply {
                acquire()
            }
        }
        if (wifiLock == null) {
            val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            wifiLock = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                wifiManager.createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "AudioBridge::SenderWifiLock")
            } else {
                wifiManager.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "AudioBridge::SenderWifiLock")
            }.apply {
                acquire()
            }
        }
        if (multicastLock == null) {
            try {
                val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                multicastLock = wifiManager.createMulticastLock("AudioBridge::SenderMulticastLock").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            } catch (e: Exception) {
                Log.w(TAG, "MulticastLock indisponível no Emissor: ${e.message}")
            }
        }
    }

    private fun releaseLocks() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {}
        wakeLock = null

        try {
            wifiLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {}
        wifiLock = null

        try {
            multicastLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {}
        multicastLock = null
    }

    override fun onDestroy() {
        stopTransmission()
        screenCaptureStreamer?.destroy()
        screenCaptureStreamer = null
        serviceScope.cancel()
        super.onDestroy()
    }
}
