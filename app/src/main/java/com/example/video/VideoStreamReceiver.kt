package com.example.video

import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import android.view.Surface
import com.example.audio.AudioConstants
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.io.DataInputStream
import java.io.EOFException
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Receptor e descodificador de fluxo de vídeo (H.264, HEVC opcional ou JPEG)
 * com suporte a modo cliente (PC -> Telemóvel) e modo servidor (Telemóvel -> Telemóvel),
 * além de sincronização A/V baseada em timestamps.
 */
class VideoStreamReceiver(
    private val socketFactory: (String) -> Socket,
    private val avSyncController: AvSyncController? = null
) {
    companion object {
        private const val TAG = "VideoStreamReceiver"
        private const val MAX_FRAME_BYTES = 8 * 1024 * 1024
        private const val MAX_CODEC_INPUT_BYTES = 1024 * 1024
    }

    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private var receiveJob: Job? = null
    private var outputDrainJob: Job? = null

    private var videoSocket: Socket? = null
    private var videoServerSocket: ServerSocket? = null
    private val codecLock = Any()
    private var mediaCodec: MediaCodec? = null
    private var activeCodecType: VideoCodecType? = null
    private var currentSurface: Surface? = null

    private var cachedVps: ByteArray? = null
    private var cachedSps: ByteArray? = null
    private var cachedPps: ByteArray? = null
    private var cachedIdr: ByteArray? = null
    private var cachedJpeg: ByteArray? = null
    private var waitingForKeyFrame = true
    private var ptsCounterUs = 0L

    @Volatile
    private var hasAudioStream = true

    @Volatile
    private var pendingFrameSenderTsMs: Long? = null

    // Associa ptsUs de entrada do MediaCodec ao (senderTimestampMs, isKeyFrame) para sync na saída
    private val ptsMetaMap = ConcurrentHashMap<Long, Pair<Long?, Boolean>>()

    private val jpegPaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val active = AtomicBoolean(false)

    private val _isVideoReceiving = MutableStateFlow(false)
    val isVideoReceiving: StateFlow<Boolean> = _isVideoReceiving.asStateFlow()

    private val _videoWidth = MutableStateFlow(0)
    val videoWidth: StateFlow<Int> = _videoWidth.asStateFlow()

    private val _videoHeight = MutableStateFlow(0)
    val videoHeight: StateFlow<Int> = _videoHeight.asStateFlow()

    private val _videoFramesCount = MutableStateFlow(0L)
    val videoFramesCount: StateFlow<Long> = _videoFramesCount.asStateFlow()

    fun setHasAudioStream(hasAudio: Boolean) {
        hasAudioStream = hasAudio
    }

    /**
     * Modo Cliente (PC -> Telemóvel): liga-se ao servidor TCP de vídeo do computador.
     */
    fun start(
        pcIp: String,
        videoPort: Int,
        connectTimeoutMs: Int = 2000,
        hasAudio: Boolean = true,
        onConnected: () -> Unit = {},
        onConnectFailed: (Exception) -> Unit = {},
        onStreamEnded: () -> Unit = {}
    ) {
        stop()
        active.set(true)
        hasAudioStream = hasAudio
        resetStreamCountersAndCaches()

        receiveJob = scope.launch {
            var connected = false
            try {
                val socket = socketFactory(pcIp).apply {
                    tcpNoDelay = true
                    receiveBufferSize = 512 * 1024
                    soTimeout = 4000
                }
                videoSocket = socket
                socket.connect(InetSocketAddress(pcIp, videoPort), connectTimeoutMs)
                connected = true
                _isVideoReceiving.value = true
                onConnected()

                readAndDecodeStream(socket)
            } catch (_: EOFException) {
                // Stream encerrado normalmente pelo PC
            } catch (e: Exception) {
                if (active.get()) {
                    if (!connected) {
                        onConnectFailed(e)
                    } else {
                        Log.w(TAG, "Ligação de vídeo terminada: ${e.message}")
                    }
                }
            } finally {
                val wasActive = active.getAndSet(false)
                _isVideoReceiving.value = false
                releaseCodec()
                closeSocket()
                if (connected && wasActive) {
                    onStreamEnded()
                }
            }
        }
    }

    /**
     * Modo Servidor (Telemóvel -> Telemóvel): aceita partilha de ecrã recebida de outro telemóvel
     * na porta TCP configurada, negociando capacidades (H.264 / HEVC opcional / Timestamps).
     */
    fun startTcpServer(
        videoPort: Int = AudioConstants.DEFAULT_PHONE_SCREEN_PORT,
        preferHevc: Boolean = false,
        hasAudio: Boolean = true,
        onClientConnected: () -> Unit = {},
        onClientDisconnected: () -> Unit = {}
    ) {
        stop()
        active.set(true)
        hasAudioStream = hasAudio
        resetStreamCountersAndCaches()

        receiveJob = scope.launch {
            try {
                val server = ServerSocket().apply {
                    reuseAddress = true
                    receiveBufferSize = 512 * 1024
                    soTimeout = 1200
                    bind(InetSocketAddress(videoPort))
                }
                videoServerSocket = server
                Log.i(TAG, "Servidor de recepção de vídeo activo na porta $videoPort")

                while (active.get()) {
                    val client = try {
                        server.accept()
                    } catch (_: SocketTimeoutException) {
                        continue
                    } catch (e: Exception) {
                        if (active.get()) Log.w(TAG, "Servidor de vídeo interrompido: ${e.message}")
                        break
                    }

                    try {
                        client.tcpNoDelay = true
                        client.receiveBufferSize = 512 * 1024
                        client.soTimeout = 4000
                        videoSocket = client

                        val useHevc = preferHevc && VideoCodecCapabilities.hasHevcDecoder()
                        val caps = if (useHevc) "CAPS:H264,HEVC,TS\n" else "CAPS:H264,TS\n"
                        client.getOutputStream().apply {
                            write(caps.toByteArray(Charsets.US_ASCII))
                            flush()
                        }

                        resetStreamCountersAndCaches()
                        _isVideoReceiving.value = true
                        onClientConnected()

                        readAndDecodeStream(client)
                    } catch (_: EOFException) {
                        // Emissor encerrou partilha de ecrã normalmente
                    } catch (e: Exception) {
                        if (active.get()) {
                            Log.w(TAG, "Ligação de vídeo do outro telemóvel terminada: ${e.message}")
                        }
                    } finally {
                        _isVideoReceiving.value = false
                        releaseCodec()
                        closeSocket()
                        resetStreamCountersAndCaches()
                        onClientDisconnected()
                    }
                }
            } catch (e: Exception) {
                if (active.get()) {
                    Log.w(TAG, "Porta de vídeo $videoPort indisponível: ${e.message}")
                }
            } finally {
                _isVideoReceiving.value = false
                closeServerSocket()
            }
        }
    }

    private fun readAndDecodeStream(socket: Socket) {
        val dis = DataInputStream(socket.getInputStream())
        while (active.get()) {
            val magic = try {
                dis.readInt()
            } catch (_: SocketTimeoutException) {
                continue
            }

            val frameLen = dis.readInt()
            if (frameLen <= 0 || frameLen > MAX_FRAME_BYTES) {
                Log.w(TAG, "Tamanho de frame inválido: $frameLen")
                break
            }

            val payload = ByteArray(frameLen)
            dis.readFully(payload)

            when (magic) {
                AudioConstants.VIDEO_MAGIC_TIMESTAMP -> handleTimestampPacket(payload)
                AudioConstants.VIDEO_MAGIC_RESET -> handleStreamReset()
                AudioConstants.VIDEO_MAGIC_H264 -> handleHardwareNal(VideoCodecType.H264, payload)
                AudioConstants.VIDEO_MAGIC_HEVC -> handleHardwareNal(VideoCodecType.HEVC, payload)
                AudioConstants.VIDEO_MAGIC_JPEG -> handleJpegFrame(payload)
                else -> Log.w(TAG, "Cabeçalho de vídeo desconhecido: 0x${magic.toString(16)}")
            }
        }
    }

    private fun handleTimestampPacket(payload: ByteArray) {
        if (payload.size == 8) {
            val ts = ByteBuffer.wrap(payload).long
            pendingFrameSenderTsMs = ts
        }
    }

    private fun handleStreamReset() {
        synchronized(codecLock) {
            releaseCodecLocked()
            activeCodecType = null
            cachedVps = null
            cachedSps = null
            cachedPps = null
            cachedIdr = null
            waitingForKeyFrame = true
            pendingFrameSenderTsMs = null
            ptsMetaMap.clear()
        }
    }

    fun attachSurface(surface: Surface?) {
        var shouldPrime = false
        var primeCodecType: VideoCodecType? = null
        synchronized(codecLock) {
            currentSurface = surface
            val codec = mediaCodec
            if (codec != null) {
                if (surface != null && surface.isValid) {
                    try {
                        codec.setOutputSurface(surface)
                    } catch (e: Exception) {
                        Log.w(TAG, "Reiniciando descodificador após troca de Surface: ${e.message}")
                        releaseCodecLocked()
                        waitingForKeyFrame = true
                        shouldPrime = active.get()
                        primeCodecType = activeCodecType
                    }
                } else if (surface == null) {
                    releaseCodecLocked()
                    waitingForKeyFrame = true
                }
            } else if (surface != null && surface.isValid && active.get()) {
                shouldPrime = true
                primeCodecType = activeCodecType
            }
        }

        if (shouldPrime) {
            scope.launch {
                val idr = cachedIdr
                val jpeg = cachedJpeg
                val cType = primeCodecType
                if (idr != null && cType != null) {
                    handleHardwareNal(cType, idr)
                } else if (jpeg != null) {
                    handleJpegFrame(jpeg)
                }
            }
        }
    }

    fun detachSurface(surface: Surface) {
        synchronized(codecLock) {
            if (currentSurface === surface) {
                currentSurface = null
                if (mediaCodec != null) {
                    releaseCodecLocked()
                    waitingForKeyFrame = true
                }
            }
        }
    }

    fun stop() {
        active.set(false)
        _isVideoReceiving.value = false
        receiveJob?.cancel()
        receiveJob = null
        closeSocket()
        closeServerSocket()
        releaseCodec()
        resetStreamCountersAndCaches()
    }

    fun destroy() {
        stop()
        scope.cancel()
    }

    private fun resetStreamCountersAndCaches() {
        cachedVps = null
        cachedSps = null
        cachedPps = null
        cachedIdr = null
        cachedJpeg = null
        activeCodecType = null
        waitingForKeyFrame = true
        ptsCounterUs = 0L
        pendingFrameSenderTsMs = null
        ptsMetaMap.clear()
        _videoWidth.value = 0
        _videoHeight.value = 0
        _videoFramesCount.value = 0L
    }

    private fun handleHardwareNal(codecType: VideoCodecType, nalData: ByteArray) {
        if (codecType == VideoCodecType.HEVC) {
            handleHevcNal(nalData)
        } else {
            handleH264Nal(nalData)
        }
    }

    private fun handleH264Nal(nalData: ByteArray) {
        val nalType = VideoCodecCapabilities.extractH264NalType(nalData)
        if (nalType == 7) {
            cachedSps = nalData
            return
        }
        if (nalType == 8) {
            cachedPps = nalData
            return
        }
        if (nalType == 5) {
            cachedIdr = nalData
        }

        val senderTsMs = pendingFrameSenderTsMs
        pendingFrameSenderTsMs = null
        val isKey = (nalType == 5)

        synchronized(codecLock) {
            val surface = currentSurface
            if (surface == null || !surface.isValid) {
                return
            }

            if (activeCodecType != VideoCodecType.H264 && mediaCodec != null) {
                releaseCodecLocked()
            }

            if (mediaCodec == null) {
                val sps = cachedSps ?: return
                val pps = cachedPps ?: return
                if (!configureCodecLocked(VideoCodecType.H264, surface, listOf(sps, pps))) {
                    return
                }
                activeCodecType = VideoCodecType.H264
                waitingForKeyFrame = true
            }

            if (waitingForKeyFrame) {
                if (isKey) {
                    waitingForKeyFrame = false
                } else {
                    val idr = cachedIdr
                    if (idr != null) {
                        queueNalLocked(idr, isKeyFrame = true, senderTsMs = senderTsMs)
                        waitingForKeyFrame = false
                    } else {
                        return
                    }
                }
            }

            queueNalLocked(nalData, isKeyFrame = isKey, senderTsMs = senderTsMs)
        }
    }

    private fun handleHevcNal(nalData: ByteArray) {
        val nalType = VideoCodecCapabilities.extractHevcNalType(nalData)
        when (nalType) {
            32 -> {
                cachedVps = nalData
                return
            }
            33 -> {
                cachedSps = nalData
                return
            }
            34 -> {
                cachedPps = nalData
                return
            }
        }
        val isKey = VideoCodecCapabilities.isHevcKeyFrameNal(nalType)
        if (isKey) {
            cachedIdr = nalData
        }

        val senderTsMs = pendingFrameSenderTsMs
        pendingFrameSenderTsMs = null

        synchronized(codecLock) {
            val surface = currentSurface
            if (surface == null || !surface.isValid) {
                return
            }

            if (activeCodecType != VideoCodecType.HEVC && mediaCodec != null) {
                releaseCodecLocked()
            }

            if (mediaCodec == null) {
                val sps = cachedSps ?: return
                val pps = cachedPps ?: return
                val headers = buildList {
                    cachedVps?.let { add(it) }
                    add(sps)
                    add(pps)
                }
                if (!configureCodecLocked(VideoCodecType.HEVC, surface, headers)) {
                    return
                }
                activeCodecType = VideoCodecType.HEVC
                waitingForKeyFrame = true
            }

            if (waitingForKeyFrame) {
                if (isKey) {
                    waitingForKeyFrame = false
                } else {
                    val idr = cachedIdr
                    if (idr != null) {
                        queueNalLocked(idr, isKeyFrame = true, senderTsMs = senderTsMs)
                        waitingForKeyFrame = false
                    } else {
                        return
                    }
                }
            }

            queueNalLocked(nalData, isKeyFrame = isKey, senderTsMs = senderTsMs)
        }
    }

    private fun queueNalLocked(nalData: ByteArray, isKeyFrame: Boolean, senderTsMs: Long?) {
        val codec = mediaCodec ?: return
        try {
            val inputIndex = codec.dequeueInputBuffer(15_000L)
            if (inputIndex >= 0) {
                val inputBuffer = codec.getInputBuffer(inputIndex) ?: return
                inputBuffer.clear()
                if (inputBuffer.capacity() >= nalData.size) {
                    inputBuffer.put(nalData)
                    ptsCounterUs += 33_333L
                    val ptsUs = ptsCounterUs
                    if (ptsMetaMap.size > 64) {
                        ptsMetaMap.clear()
                    }
                    ptsMetaMap[ptsUs] = senderTsMs to isKeyFrame
                    val flags = if (isKeyFrame) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                    codec.queueInputBuffer(inputIndex, 0, nalData.size, ptsUs, flags)
                } else {
                    codec.queueInputBuffer(inputIndex, 0, 0, 0, 0)
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Erro ao enviar frame de vídeo para MediaCodec: ${e.message}")
            releaseCodecLocked()
            waitingForKeyFrame = true
        }
    }

    private fun configureCodecLocked(
        codecType: VideoCodecType,
        surface: Surface,
        csdList: List<ByteArray>
    ): Boolean {
        val mime = if (codecType == VideoCodecType.HEVC) {
            MediaFormat.MIMETYPE_VIDEO_HEVC
        } else {
            MediaFormat.MIMETYPE_VIDEO_AVC
        }

        val attempts = if (codecType == VideoCodecType.HEVC) {
            listOf(
                Pair(true, true),
                Pair(false, true)
            )
        } else {
            listOf(
                Pair(true, false),
                Pair(false, false),
                Pair(false, true)
            )
        }

        for ((useLowLatency, combineCsd) in attempts) {
            var codec: MediaCodec? = null
            try {
                codec = MediaCodec.createDecoderByType(mime)
                val format = MediaFormat.createVideoFormat(mime, 1280, 720).apply {
                    if (combineCsd || csdList.size != 2) {
                        val total = csdList.sumOf { it.size }
                        val combined = ByteArray(total)
                        var pos = 0
                        for (part in csdList) {
                            System.arraycopy(part, 0, combined, pos, part.size)
                            pos += part.size
                        }
                        setByteBuffer("csd-0", ByteBuffer.wrap(combined))
                    } else {
                        setByteBuffer("csd-0", ByteBuffer.wrap(csdList[0]))
                        setByteBuffer("csd-1", ByteBuffer.wrap(csdList[1]))
                    }
                    setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, MAX_CODEC_INPUT_BYTES)
                    if (useLowLatency && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                    }
                }
                codec.configure(format, surface, null, 0)
                codec.start()
                mediaCodec = codec
                startOutputDrainLoop(codec)
                return true
            } catch (e: Exception) {
                Log.w(TAG, "Configuração ${codecType.name} (lowLatency=$useLowLatency, combined=$combineCsd) falhou: ${e.message}")
                try { codec?.release() } catch (_: Exception) {}
            }
        }
        Log.e(TAG, "Todas as tentativas de configurar MediaCodec ${codecType.name} falharam")
        releaseCodecLocked()
        return false
    }

    private fun startOutputDrainLoop(codec: MediaCodec) {
        outputDrainJob?.cancel()
        outputDrainJob = scope.launch(Dispatchers.Default) {
            val bufferInfo = MediaCodec.BufferInfo()
            while (active.get()) {
                val currentCodec = synchronized(codecLock) { mediaCodec }
                if (currentCodec !== codec) break

                try {
                    val outIndex = codec.dequeueOutputBuffer(bufferInfo, 12_000L)
                    when {
                        outIndex >= 0 -> {
                            val meta = ptsMetaMap.remove(bufferInfo.presentationTimeUs)
                            val syncDecision = avSyncController?.evaluateVideoFrame(
                                senderTimestampMs = meta?.first,
                                isKeyFrame = meta?.second ?: false,
                                localNowMs = System.currentTimeMillis(),
                                hasAudioStream = hasAudioStream
                            ) ?: AvSyncDecision.RenderNow

                            if (syncDecision is AvSyncDecision.Delay && syncDecision.waitMs > 0L) {
                                Thread.sleep(syncDecision.waitMs.coerceAtMost(120L))
                            }

                            val shouldRender = syncDecision != AvSyncDecision.DropLateFrame && synchronized(codecLock) {
                                currentSurface?.isValid == true && mediaCodec === codec
                            }
                            codec.releaseOutputBuffer(outIndex, shouldRender)
                            if (shouldRender) {
                                _videoFramesCount.value = _videoFramesCount.value + 1L
                            }
                        }
                        outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            val fmt = codec.outputFormat
                            val w = if (fmt.containsKey("crop-right") && fmt.containsKey("crop-left")) {
                                fmt.getInteger("crop-right") - fmt.getInteger("crop-left") + 1
                            } else {
                                fmt.getInteger(MediaFormat.KEY_WIDTH)
                            }
                            val h = if (fmt.containsKey("crop-bottom") && fmt.containsKey("crop-top")) {
                                fmt.getInteger("crop-bottom") - fmt.getInteger("crop-top") + 1
                            } else {
                                fmt.getInteger(MediaFormat.KEY_HEIGHT)
                            }
                            if (w > 0 && h > 0) {
                                _videoWidth.value = w
                                _videoHeight.value = h
                            }
                        }
                    }
                } catch (_: IllegalStateException) {
                    break
                } catch (e: Exception) {
                    if (active.get()) {
                        Log.w(TAG, "Erro na saída do MediaCodec: ${e.message}")
                    }
                    break
                }
            }
        }
    }

    private fun handleJpegFrame(jpegBytes: ByteArray) {
        cachedJpeg = jpegBytes
        val senderTsMs = pendingFrameSenderTsMs
        pendingFrameSenderTsMs = null

        val decision = avSyncController?.evaluateVideoFrame(
            senderTimestampMs = senderTsMs,
            isKeyFrame = true,
            localNowMs = System.currentTimeMillis(),
            hasAudioStream = hasAudioStream
        ) ?: AvSyncDecision.RenderNow

        if (decision is AvSyncDecision.Delay && decision.waitMs > 0L) {
            try {
                Thread.sleep(decision.waitMs.coerceAtMost(120L))
            } catch (_: InterruptedException) {
                return
            }
        }

        val bitmap = BitmapFactory.decodeByteArray(jpegBytes, 0, jpegBytes.size) ?: return
        try {
            if (bitmap.width > 0 && bitmap.height > 0) {
                _videoWidth.value = bitmap.width
                _videoHeight.value = bitmap.height
            }

            val surface = synchronized(codecLock) { currentSurface }
            if (surface != null && surface.isValid) {
                val canvas = surface.lockCanvas(null)
                try {
                    canvas.drawColor(Color.BLACK)
                    val cw = canvas.width.toFloat()
                    val ch = canvas.height.toFloat()
                    val bw = bitmap.width.toFloat().coerceAtLeast(1f)
                    val bh = bitmap.height.toFloat().coerceAtLeast(1f)
                    val scale = minOf(cw / bw, ch / bh)
                    val dstW = (bw * scale).toInt()
                    val dstH = (bh * scale).toInt()
                    val left = ((cw - dstW) / 2f).toInt()
                    val top = ((ch - dstH) / 2f).toInt()
                    val dstRect = Rect(left, top, left + dstW, top + dstH)
                    canvas.drawBitmap(bitmap, null, dstRect, jpegPaint)
                    _videoFramesCount.value = _videoFramesCount.value + 1L
                } finally {
                    surface.unlockCanvasAndPost(canvas)
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Erro ao desenhar frame JPEG: ${e.message}")
        } finally {
            bitmap.recycle()
        }
    }

    private fun closeSocket() {
        try {
            videoSocket?.close()
        } catch (_: Exception) {}
        videoSocket = null
    }

    private fun closeServerSocket() {
        try {
            videoServerSocket?.close()
        } catch (_: Exception) {}
        videoServerSocket = null
    }

    private fun releaseCodec() {
        synchronized(codecLock) {
            releaseCodecLocked()
        }
    }

    private fun releaseCodecLocked() {
        outputDrainJob?.cancel()
        outputDrainJob = null
        ptsMetaMap.clear()
        try {
            mediaCodec?.stop()
        } catch (_: Exception) {}
        try {
            mediaCodec?.release()
        } catch (_: Exception) {}
        mediaCodec = null
    }
}
