package com.example.video

import android.graphics.BitmapFactory
import android.graphics.Color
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
import java.net.Socket
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Receptor e descodificador de fluxo de vídeo (H.264 Annex-B via MediaCodec ou JPEG via Canvas)
 * enviado pelo computador na porta TCP de vídeo (padrão 5002).
 */
class VideoStreamReceiver(
    private val socketFactory: (String) -> Socket
) {
    companion object {
        private const val TAG = "VideoStreamReceiver"
        private const val MAX_FRAME_BYTES = 8 * 1024 * 1024
    }

    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private var receiveJob: Job? = null
    private var outputDrainJob: Job? = null

    private var videoSocket: Socket? = null
    private val codecLock = Any()
    private var mediaCodec: MediaCodec? = null
    private var currentSurface: Surface? = null

    private var cachedSps: ByteArray? = null
    private var cachedPps: ByteArray? = null
    private var waitingForKeyFrame = true
    private var ptsCounterUs = 0L

    private val active = AtomicBoolean(false)

    private val _isVideoReceiving = MutableStateFlow(false)
    val isVideoReceiving: StateFlow<Boolean> = _isVideoReceiving.asStateFlow()

    private val _videoWidth = MutableStateFlow(0)
    val videoWidth: StateFlow<Int> = _videoWidth.asStateFlow()

    private val _videoHeight = MutableStateFlow(0)
    val videoHeight: StateFlow<Int> = _videoHeight.asStateFlow()

    private val _videoFramesCount = MutableStateFlow(0L)
    val videoFramesCount: StateFlow<Long> = _videoFramesCount.asStateFlow()

    fun start(
        pcIp: String,
        videoPort: Int,
        connectTimeoutMs: Int = 2000,
        onConnected: () -> Unit = {},
        onConnectFailed: (Exception) -> Unit = {},
        onStreamEnded: () -> Unit = {}
    ) {
        stop()
        active.set(true)
        _videoFramesCount.value = 0L
        _videoWidth.value = 0
        _videoHeight.value = 0
        cachedSps = null
        cachedPps = null
        waitingForKeyFrame = true
        ptsCounterUs = 0L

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
                        AudioConstants.VIDEO_MAGIC_H264 -> handleH264Nal(payload)
                        AudioConstants.VIDEO_MAGIC_JPEG -> handleJpegFrame(payload)
                        else -> Log.w(TAG, "Cabeçalho de vídeo desconhecido: 0x${magic.toString(16)}")
                    }
                }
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

    fun attachSurface(surface: Surface?) {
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
                    }
                } else if (surface == null) {
                    releaseCodecLocked()
                    waitingForKeyFrame = true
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
        releaseCodec()
        _videoWidth.value = 0
        _videoHeight.value = 0
        _videoFramesCount.value = 0L
    }

    fun destroy() {
        stop()
        scope.cancel()
    }

    private fun handleH264Nal(nalData: ByteArray) {
        val nalType = extractNalType(nalData)
        if (nalType == 7) {
            cachedSps = nalData
            return
        }
        if (nalType == 8) {
            cachedPps = nalData
            return
        }

        synchronized(codecLock) {
            val surface = currentSurface
            if (surface == null || !surface.isValid) {
                return
            }

            if (mediaCodec == null) {
                val sps = cachedSps ?: return
                if (!configureH264CodecLocked(surface, sps, cachedPps)) {
                    return
                }
                waitingForKeyFrame = true
            }

            if (waitingForKeyFrame) {
                if (nalType == 5) {
                    waitingForKeyFrame = false
                } else {
                    return
                }
            }

            val codec = mediaCodec ?: return
            try {
                val inputIndex = codec.dequeueInputBuffer(15_000L)
                if (inputIndex >= 0) {
                    val inputBuffer = codec.getInputBuffer(inputIndex) ?: return
                    inputBuffer.clear()
                    if (inputBuffer.capacity() >= nalData.size) {
                        inputBuffer.put(nalData)
                        ptsCounterUs += 33_333L
                        val flags = if (nalType == 5) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                        codec.queueInputBuffer(inputIndex, 0, nalData.size, ptsCounterUs, flags)
                    } else {
                        codec.queueInputBuffer(inputIndex, 0, 0, 0, 0)
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Erro ao enviar frame H.264 para MediaCodec: ${e.message}")
                releaseCodecLocked()
                waitingForKeyFrame = true
            }
        }
    }

    private fun configureH264CodecLocked(surface: Surface, sps: ByteArray, pps: ByteArray?): Boolean {
        return try {
            val codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, 1280, 720).apply {
                setByteBuffer("csd-0", ByteBuffer.wrap(sps))
                if (pps != null) {
                    setByteBuffer("csd-1", ByteBuffer.wrap(pps))
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                }
            }
            codec.configure(format, surface, null, 0)
            codec.start()
            mediaCodec = codec
            startOutputDrainLoop(codec)
            true
        } catch (e: Exception) {
            Log.e(TAG, "Falha ao inicializar MediaCodec H.264: ${e.message}", e)
            releaseCodecLocked()
            false
        }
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
                            val canRender = synchronized(codecLock) {
                                currentSurface?.isValid == true && mediaCodec === codec
                            }
                            codec.releaseOutputBuffer(outIndex, canRender)
                            if (canRender) {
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
                    canvas.drawBitmap(bitmap, null, dstRect, null)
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

    private fun extractNalType(data: ByteArray): Int {
        var offset = 0
        if (data.size >= 4 && data[0] == 0.toByte() && data[1] == 0.toByte() &&
            data[2] == 0.toByte() && data[3] == 1.toByte()
        ) {
            offset = 4
        } else if (data.size >= 3 && data[0] == 0.toByte() && data[1] == 0.toByte() &&
            data[2] == 1.toByte()
        ) {
            offset = 3
        }
        if (offset >= data.size) return -1
        return data[offset].toInt() and 0x1F
    }

    private fun closeSocket() {
        try {
            videoSocket?.close()
        } catch (_: Exception) {}
        videoSocket = null
    }

    private fun releaseCodec() {
        synchronized(codecLock) {
            releaseCodecLocked()
        }
    }

    private fun releaseCodecLocked() {
        outputDrainJob?.cancel()
        outputDrainJob = null
        try {
            mediaCodec?.stop()
        } catch (_: Exception) {}
        try {
            mediaCodec?.release()
        } catch (_: Exception) {}
        mediaCodec = null
    }
}
