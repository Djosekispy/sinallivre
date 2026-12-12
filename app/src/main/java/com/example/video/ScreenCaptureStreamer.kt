package com.example.video

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.util.DisplayMetrics
import android.util.Log
import android.view.Display
import android.view.Surface
import android.view.WindowManager
import com.example.audio.AudioConstants
import com.example.remote.RemoteControlCommand
import com.example.utils.NetworkUtils
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Captura o ecrã do telemóvel via MediaProjection e transmite para o PC por TCP (porta 5002),
 * negociando H.264 ou JPEG na ligação e recebendo comandos opcionais de controlo remoto na mesma ligação.
 */
class ScreenCaptureStreamer(
    private val context: Context,
    private val onRemoteCommand: (RemoteControlCommand) -> Unit,
    private val onStreamError: (String) -> Unit
) {
    companion object {
        private const val TAG = "ScreenCaptureStreamer"
        private const val VIDEO_BITRATE_BPS = 2_200_000
        private const val VIDEO_FPS = 24
        private const val KEYFRAME_INTERVAL_SEC = 2
        private const val JPEG_MIN_INTERVAL_MS = 55L
        private const val JPEG_QUALITY = 70
    }

    private enum class StreamCodec {
        H264,
        JPEG
    }

    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private var streamJob: Job? = null
    private var commandJob: Job? = null

    private val active = AtomicBoolean(false)
    private val sendLock = Any()

    private var tcpSocket: Socket? = null
    private var dataOut: DataOutputStream? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var mediaCodec: MediaCodec? = null
    private var inputSurface: Surface? = null
    private var imageReader: ImageReader? = null
    private var imageThread: HandlerThread? = null

    private val _isStreaming = MutableStateFlow(false)
    val isStreaming: StateFlow<Boolean> = _isStreaming.asStateFlow()

    private val _framesSentCount = MutableStateFlow(0L)
    val framesSentCount: StateFlow<Long> = _framesSentCount.asStateFlow()

    fun start(
        mediaProjection: MediaProjection,
        targetIp: String,
        videoPort: Int = AudioConstants.DEFAULT_PHONE_SCREEN_PORT
    ) {
        stop()
        active.set(true)
        _framesSentCount.value = 0L

        streamJob = scope.launch {
            try {
                val socket = connectTcpWithFallback(targetIp, videoPort).apply {
                    tcpNoDelay = true
                    sendBufferSize = 512 * 1024
                    soTimeout = 1500
                }
                tcpSocket = socket

                val bufferedIn = BufferedInputStream(socket.getInputStream())
                val codec = negotiateCapabilities(bufferedIn)
                socket.soTimeout = 3000

                val out = DataOutputStream(socket.getOutputStream())
                dataOut = out
                _isStreaming.value = true

                // Escuta comandos de controlo remoto na mesma ligação TCP
                commandJob = scope.launch {
                    readRemoteCommandsLoop(bufferedIn)
                }

                Log.i(TAG, "A transmitir ecrã para $targetIp:$videoPort ($codec)")

                if (codec == StreamCodec.H264) {
                    var lastDims: Triple<Int, Int, Int>? = null
                    while (active.get() && currentCoroutineContext().isActive) {
                        val (width, height, densityDpi) = computeCaptureDimensions()
                        if (lastDims != null && (lastDims.first != width || lastDims.second != height)) {
                            sendFrame(AudioConstants.VIDEO_MAGIC_RESET, byteArrayOf(0, 0, 0, 1))
                        }
                        lastDims = Triple(width, height, densityDpi)
                        Log.i(TAG, "Captura H.264 configurada para ${width}x${height}")
                        val h264Ok = runH264StreamLoop(mediaProjection, width, height, densityDpi)
                        if (!active.get() || !currentCoroutineContext().isActive) break
                        if (!h264Ok) {
                            Log.w(TAG, "Fallback para JPEG após falha no codificador H.264")
                            while (active.get() && currentCoroutineContext().isActive) {
                                val (jw, jh, jdpi) = computeCaptureDimensions()
                                runJpegStreamLoop(mediaProjection, jw, jh, jdpi)
                            }
                            break
                        }
                    }
                } else {
                    while (active.get() && currentCoroutineContext().isActive) {
                        val (width, height, densityDpi) = computeCaptureDimensions()
                        Log.i(TAG, "Captura JPEG configurada para ${width}x${height}")
                        runJpegStreamLoop(mediaProjection, width, height, densityDpi)
                    }
                }
            } catch (e: Exception) {
                if (active.get()) {
                    Log.e(TAG, "Erro no streaming de ecrã: ${e.message}", e)
                    onStreamError("Não foi possível partilhar o ecrã. Confirme que o SinalLivre está aberto no computador e no mesmo Wi-Fi.")
                }
            } finally {
                stopResourcesOnly()
            }
        }
    }

    private fun connectTcpWithFallback(targetIp: String, port: Int): Socket {
        val boundSocket = NetworkUtils.createBoundTcpSocket(context, targetIp)
        return try {
            boundSocket.connect(InetSocketAddress(targetIp, port), 3500)
            boundSocket
        } catch (firstErr: Exception) {
            try {
                boundSocket.close()
            } catch (_: Exception) {}
            val fallback = Socket()
            try {
                fallback.connect(InetSocketAddress(targetIp, port), 3500)
                fallback
            } catch (_: Exception) {
                try {
                    fallback.close()
                } catch (_: Exception) {}
                throw firstErr
            }
        }
    }

    private fun negotiateCapabilities(input: BufferedInputStream): StreamCodec {
        val sb = StringBuilder()
        return try {
            while (sb.length < 128) {
                val b = input.read()
                if (b == -1 || b == '\n'.code) break
                if (b != '\r'.code) sb.append(b.toChar())
            }
            val line = sb.toString().trim().uppercase()
            when {
                line.contains("CAPS:H264") -> StreamCodec.H264
                line.contains("CAPS:JPEG") -> StreamCodec.JPEG
                else -> StreamCodec.JPEG
            }
        } catch (_: SocketTimeoutException) {
            StreamCodec.JPEG
        } catch (_: Exception) {
            StreamCodec.JPEG
        }
    }

    private suspend fun readRemoteCommandsLoop(input: BufferedInputStream) {
        val lineBuffer = ByteArrayOutputStream(256)
        while (active.get() && currentCoroutineContext().isActive) {
            val b = try {
                input.read()
            } catch (_: SocketTimeoutException) {
                continue
            } catch (_: Exception) {
                break
            }
            if (b == -1) break
            if (b == '\n'.code) {
                val line = lineBuffer.toString("UTF-8").trim()
                lineBuffer.reset()
                if (line.isNotEmpty()) {
                    RemoteControlCommand.parseJsonLine(line)?.let(onRemoteCommand)
                }
            } else if (b != '\r'.code && lineBuffer.size() < 4096) {
                lineBuffer.write(b)
            }
        }
    }

    private fun computeCaptureDimensions(): Triple<Int, Int, Int> {
        val dm = context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
        val display = dm.getDisplay(Display.DEFAULT_DISPLAY)
        val rawW: Int
        val rawH: Int
        val densityDpi: Int

        if (display != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val displayCtx = context.createDisplayContext(display)
            val wm = displayCtx.getSystemService(WindowManager::class.java)
            val bounds = wm.currentWindowMetrics.bounds
            rawW = bounds.width().coerceAtLeast(320)
            rawH = bounds.height().coerceAtLeast(320)
            densityDpi = displayCtx.resources.displayMetrics.densityDpi
        } else if (display != null) {
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            display.getRealMetrics(metrics)
            rawW = metrics.widthPixels.coerceAtLeast(320)
            rawH = metrics.heightPixels.coerceAtLeast(320)
            densityDpi = metrics.densityDpi
        } else {
            val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(metrics)
            rawW = metrics.widthPixels.coerceAtLeast(320)
            rawH = metrics.heightPixels.coerceAtLeast(320)
            densityDpi = metrics.densityDpi
        }

        val maxSide = maxOf(rawW, rawH)
        val scale = if (maxSide > 1280) 1280f / maxSide.toFloat() else 1f
        val targetW = (((rawW * scale).toInt() / 16) * 16).coerceAtLeast(320)
        val targetH = (((rawH * scale).toInt() / 16) * 16).coerceAtLeast(320)
        return Triple(targetW, targetH, densityDpi.coerceAtLeast(160))
    }

    private suspend fun runH264StreamLoop(
        projection: MediaProjection,
        width: Int,
        height: Int,
        densityDpi: Int
    ): Boolean {
        val codec = try {
            MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC).also { encoder ->
                val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
                    setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                    setInteger(MediaFormat.KEY_BIT_RATE, VIDEO_BITRATE_BPS)
                    setInteger(MediaFormat.KEY_FRAME_RATE, VIDEO_FPS)
                    setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, KEYFRAME_INTERVAL_SEC)
                }
                encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Codificador H.264 indisponível: ${e.message}")
            return false
        }

        return try {
            mediaCodec = codec
            val surface = codec.createInputSurface()
            inputSurface = surface
            codec.start()

            virtualDisplay = projection.createVirtualDisplay(
                "SinalLivreScreenH264",
                width,
                height,
                densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                surface,
                null,
                null
            )

            val bufferInfo = MediaCodec.BufferInfo()
            var cachedConfig: ByteArray? = null
            var lastDimCheckMs = System.currentTimeMillis()

            while (active.get() && currentCoroutineContext().isActive) {
                val nowMs = System.currentTimeMillis()
                if (nowMs - lastDimCheckMs >= 250L) {
                    lastDimCheckMs = nowMs
                    val (curW, curH, _) = computeCaptureDimensions()
                    if (curW != width || curH != height) {
                        Log.i(TAG, "Orientação alterada (H.264): ${width}x${height} -> ${curW}x${curH}")
                        break
                    }
                }
                val outIndex = codec.dequeueOutputBuffer(bufferInfo, 25_000L)
                when {
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFormat = codec.outputFormat
                        val sps = extractCsdBytes(outFormat.getByteBuffer("csd-0"))
                        val pps = extractCsdBytes(outFormat.getByteBuffer("csd-1"))
                        if (sps.isNotEmpty() && pps.isNotEmpty()) {
                            cachedConfig = sps + pps
                            sendFrame(AudioConstants.VIDEO_MAGIC_H264, cachedConfig)
                        } else if (sps.isNotEmpty()) {
                            cachedConfig = sps
                            sendFrame(AudioConstants.VIDEO_MAGIC_H264, sps)
                        }
                    }
                    outIndex >= 0 -> {
                        val outBuf = codec.getOutputBuffer(outIndex)
                        if (outBuf != null && bufferInfo.size > 0) {
                            outBuf.position(bufferInfo.offset)
                            outBuf.limit(bufferInfo.offset + bufferInfo.size)
                            val data = ByteArray(bufferInfo.size)
                            outBuf.get(data)

                            val isConfig = (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                            if (isConfig) {
                                cachedConfig = ensureAnnexBPrefix(data)
                                sendFrame(AudioConstants.VIDEO_MAGIC_H264, cachedConfig!!)
                            } else {
                                val isKeyFrame = (bufferInfo.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                                val nalPayload = if (isKeyFrame && cachedConfig != null && !startsWithSps(data)) {
                                    cachedConfig!! + ensureAnnexBPrefix(data)
                                } else {
                                    ensureAnnexBPrefix(data)
                                }
                                sendFrame(AudioConstants.VIDEO_MAGIC_H264, nalPayload)
                                _framesSentCount.value = _framesSentCount.value + 1L
                            }
                        }
                        codec.releaseOutputBuffer(outIndex, false)
                    }
                }
            }
            true
        } catch (e: Exception) {
            Log.w(TAG, "Erro durante encoding H.264: ${e.message}")
            _framesSentCount.value > 0L
        } finally {
            releaseEncoderResources()
        }
    }

    @SuppressLint("WrongConstant")
    private suspend fun runJpegStreamLoop(
        projection: MediaProjection,
        width: Int,
        height: Int,
        densityDpi: Int
    ) {
        val thread = HandlerThread("SinalLivreJpegCapture").apply { start() }
        imageThread = thread
        val handler = Handler(thread.looper)
        val reader = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2)
        imageReader = reader

        val baos = ByteArrayOutputStream(64 * 1024)
        var lastCaptureAtMs = 0L
        var reusableBitmap: Bitmap? = null
        var tightPixelBuffer: ByteArray? = null

        reader.setOnImageAvailableListener({ r ->
            val image = try {
                r.acquireLatestImage()
            } catch (_: Exception) {
                null
            } ?: return@setOnImageAvailableListener

            try {
                if (!active.get()) return@setOnImageAvailableListener
                val now = System.currentTimeMillis()
                if (now - lastCaptureAtMs < JPEG_MIN_INTERVAL_MS) return@setOnImageAvailableListener
                lastCaptureAtMs = now

                val plane = image.planes.firstOrNull() ?: return@setOnImageAvailableListener
                val buffer = plane.buffer
                val pixelStride = plane.pixelStride
                val rowStride = plane.rowStride
                if (pixelStride <= 0) return@setOnImageAvailableListener

                val bmp = reusableBitmap?.takeIf { it.width == width && it.height == height }
                    ?: Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
                        reusableBitmap?.recycle()
                        reusableBitmap = it
                    }

                val tightRowBytes = width * pixelStride
                val tightTotalBytes = tightRowBytes * height
                buffer.rewind()

                if (rowStride == tightRowBytes && buffer.remaining() >= tightTotalBytes) {
                    bmp.copyPixelsFromBuffer(buffer)
                } else {
                    val pixels = tightPixelBuffer?.takeIf { it.size == tightTotalBytes }
                        ?: ByteArray(tightTotalBytes).also { tightPixelBuffer = it }
                    val limit = buffer.limit()
                    for (row in 0 until height) {
                        val rowStart = row * rowStride
                        if (rowStart + tightRowBytes > limit) break
                        buffer.position(rowStart)
                        buffer.get(pixels, row * tightRowBytes, tightRowBytes)
                    }
                    bmp.copyPixelsFromBuffer(ByteBuffer.wrap(pixels))
                }

                baos.reset()
                bmp.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, baos)
                val jpegBytes = baos.toByteArray()
                if (jpegBytes.isNotEmpty()) {
                    sendFrame(AudioConstants.VIDEO_MAGIC_JPEG, jpegBytes)
                    _framesSentCount.value = _framesSentCount.value + 1L
                }
            } catch (e: Exception) {
                if (active.get()) {
                    Log.w(TAG, "Erro ao enviar frame JPEG: ${e.message}")
                    active.set(false)
                }
            } finally {
                image.close()
            }
        }, handler)

        virtualDisplay = projection.createVirtualDisplay(
            "SinalLivreScreenJpeg",
            width,
            height,
            densityDpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            reader.surface,
            null,
            handler
        )

        while (active.get() && currentCoroutineContext().isActive) {
            kotlinx.coroutines.delay(220L)
            val (curW, curH, _) = computeCaptureDimensions()
            if (curW != width || curH != height) {
                Log.i(TAG, "Orientação alterada (JPEG): ${width}x${height} -> ${curW}x${curH}")
                break
            }
        }

        reusableBitmap?.recycle()
        tightPixelBuffer = null
        releaseJpegResources()
    }

    private fun extractCsdBytes(buffer: ByteBuffer?): ByteArray {
        if (buffer == null) return ByteArray(0)
        val dup = buffer.duplicate()
        val arr = ByteArray(dup.remaining())
        dup.get(arr)
        return ensureAnnexBPrefix(arr)
    }

    private fun ensureAnnexBPrefix(data: ByteArray): ByteArray {
        if (data.size >= 4 && data[0] == 0.toByte() && data[1] == 0.toByte() &&
            ((data[2] == 0.toByte() && data[3] == 1.toByte()) || data[2] == 1.toByte())
        ) {
            return data
        }
        return byteArrayOf(0, 0, 0, 1) + data
    }

    private fun startsWithSps(data: ByteArray): Boolean {
        if (data.size < 5) return false
        val nalHeader = if (data[0] == 0.toByte() && data[1] == 0.toByte() && data[2] == 0.toByte() && data[3] == 1.toByte()) {
            data[4].toInt() and 0x1F
        } else if (data[0] == 0.toByte() && data[1] == 0.toByte() && data[2] == 1.toByte()) {
            data[3].toInt() and 0x1F
        } else {
            -1
        }
        return nalHeader == 7
    }

    private fun sendFrame(magic: Int, payload: ByteArray) {
        synchronized(sendLock) {
            val out = dataOut ?: return
            out.writeInt(magic)
            out.writeInt(payload.size)
            out.write(payload)
            out.flush()
        }
    }

    fun stop() {
        active.set(false)
        commandJob?.cancel()
        commandJob = null
        streamJob?.cancel()
        streamJob = null
        stopResourcesOnly()
    }

    fun destroy() {
        stop()
        scope.cancel()
    }

    private fun releaseEncoderResources() {
        try {
            virtualDisplay?.release()
        } catch (_: Exception) {}
        virtualDisplay = null

        try {
            mediaCodec?.stop()
        } catch (_: Exception) {}
        try {
            mediaCodec?.release()
        } catch (_: Exception) {}
        mediaCodec = null

        try {
            inputSurface?.release()
        } catch (_: Exception) {}
        inputSurface = null
    }

    private fun releaseJpegResources() {
        try {
            virtualDisplay?.release()
        } catch (_: Exception) {}
        virtualDisplay = null

        try {
            imageReader?.close()
        } catch (_: Exception) {}
        imageReader = null

        try {
            imageThread?.quitSafely()
        } catch (_: Exception) {}
        imageThread = null
    }

    private fun stopResourcesOnly() {
        active.set(false)
        _isStreaming.value = false
        releaseEncoderResources()
        releaseJpegResources()
        synchronized(sendLock) {
            try {
                dataOut?.close()
            } catch (_: Exception) {}
            dataOut = null
            try {
                tcpSocket?.close()
            } catch (_: Exception) {}
            tcpSocket = null
        }
    }
}
