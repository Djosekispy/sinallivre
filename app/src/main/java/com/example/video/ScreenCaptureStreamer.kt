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
import android.os.Bundle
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
 * Captura o ecrã do telemóvel via MediaProjection e transmite para o PC ou outro telemóvel por TCP,
 * negociando HEVC (opcional), H.264 ou JPEG, ajustando bitrate/FPS conforme o Wi-Fi e enviando timestamps para A/V Sync.
 */
class ScreenCaptureStreamer(
    private val context: Context,
    private val onRemoteCommand: (RemoteControlCommand) -> Unit,
    private val onStreamError: (String) -> Unit
) {
    companion object {
        private const val TAG = "ScreenCaptureStreamer"
        private const val KEYFRAME_INTERVAL_SEC = 1
        private const val REPEAT_FRAME_AFTER_US = 80_000L
    }

    private enum class StreamCodec {
        HEVC,
        H264,
        JPEG
    }

    private data class NegotiatedCapabilities(
        val codec: StreamCodec,
        val sendTimestamps: Boolean
    )

    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private var streamJob: Job? = null
    private var commandJob: Job? = null

    private val active = AtomicBoolean(false)
    private val sendLock = Any()
    private val adaptiveController = AdaptiveVideoController()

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

    private val _qualityTier = MutableStateFlow(VideoQualityTier.STANDARD)
    val qualityTier: StateFlow<VideoQualityTier> = _qualityTier.asStateFlow()

    private val _activeCodecLabel = MutableStateFlow("H.264")
    val activeCodecLabel: StateFlow<String> = _activeCodecLabel.asStateFlow()

    fun start(
        mediaProjection: MediaProjection,
        targetIp: String,
        videoPort: Int = AudioConstants.DEFAULT_PHONE_SCREEN_PORT,
        preferHevc: Boolean = false
    ) {
        stop()
        active.set(true)
        adaptiveController.reset(VideoQualityTier.STANDARD)
        _qualityTier.value = adaptiveController.currentTier
        _framesSentCount.value = 0L

        streamJob = scope.launch {
            try {
                val socket = connectTcpWithFallback(targetIp, videoPort).apply {
                    tcpNoDelay = true
                    keepAlive = true
                    sendBufferSize = 512 * 1024
                    soTimeout = 1500
                }
                tcpSocket = socket

                val bufferedIn = BufferedInputStream(socket.getInputStream())
                val caps = negotiateCapabilities(bufferedIn, preferHevc)
                socket.soTimeout = 3000

                val out = DataOutputStream(socket.getOutputStream())
                dataOut = out
                _isStreaming.value = true

                // Escuta comandos de controlo remoto na mesma ligação TCP
                commandJob = scope.launch {
                    readRemoteCommandsLoop(bufferedIn)
                }

                Log.i(TAG, "A transmitir ecrã para $targetIp:$videoPort (codec=${caps.codec}, ts=${caps.sendTimestamps})")

                when (caps.codec) {
                    StreamCodec.HEVC -> {
                        _activeCodecLabel.value = "HEVC"
                        val hevcOk = runHardwareVideoStreamLoop(
                            projection = mediaProjection,
                            codecType = VideoCodecType.HEVC,
                            sendTimestamps = caps.sendTimestamps
                        )
                        if (active.get() && currentCoroutineContext().isActive && !hevcOk) {
                            Log.w(TAG, "Fallback para H.264 após falha no codificador HEVC")
                            _activeCodecLabel.value = "H.264"
                            val h264Ok = runHardwareVideoStreamLoop(
                                projection = mediaProjection,
                                codecType = VideoCodecType.H264,
                                sendTimestamps = caps.sendTimestamps
                            )
                            if (active.get() && currentCoroutineContext().isActive && !h264Ok) {
                                _activeCodecLabel.value = "JPEG"
                                runJpegStreamLoop(mediaProjection, caps.sendTimestamps)
                            }
                        }
                    }
                    StreamCodec.H264 -> {
                        _activeCodecLabel.value = "H.264"
                        val h264Ok = runHardwareVideoStreamLoop(
                            projection = mediaProjection,
                            codecType = VideoCodecType.H264,
                            sendTimestamps = caps.sendTimestamps
                        )
                        if (active.get() && currentCoroutineContext().isActive && !h264Ok) {
                            Log.w(TAG, "Fallback para JPEG após falha no codificador H.264")
                            _activeCodecLabel.value = "JPEG"
                            runJpegStreamLoop(mediaProjection, caps.sendTimestamps)
                        }
                    }
                    StreamCodec.JPEG -> {
                        _activeCodecLabel.value = "JPEG"
                        runJpegStreamLoop(mediaProjection, caps.sendTimestamps)
                    }
                }
            } catch (e: Exception) {
                if (active.get()) {
                    Log.e(TAG, "Erro no streaming de ecrã: ${e.message}", e)
                    onStreamError("Não foi possível partilhar o ecrã. Confirme que o SinalLivre está aberto no outro dispositivo e no mesmo Wi-Fi.")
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

    private fun negotiateCapabilities(input: BufferedInputStream, preferHevc: Boolean): NegotiatedCapabilities {
        val sb = StringBuilder()
        return try {
            while (sb.length < 128) {
                val b = input.read()
                if (b == -1 || b == '\n'.code) break
                if (b != '\r'.code) sb.append(b.toChar())
            }
            val line = sb.toString().trim().uppercase()
            val sendTs = line.contains(",TS") || line.endsWith(":TS") || line.contains("TS")
            val codec = when {
                preferHevc && line.contains("HEVC") && VideoCodecCapabilities.hasHevcEncoder() -> StreamCodec.HEVC
                line.contains("H264") -> StreamCodec.H264
                line.contains("JPEG") -> StreamCodec.JPEG
                else -> StreamCodec.JPEG
            }
            NegotiatedCapabilities(codec = codec, sendTimestamps = sendTs)
        } catch (_: SocketTimeoutException) {
            NegotiatedCapabilities(StreamCodec.JPEG, sendTimestamps = false)
        } catch (_: Exception) {
            NegotiatedCapabilities(StreamCodec.JPEG, sendTimestamps = false)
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
        var rawW: Int
        var rawH: Int
        val densityDpi: Int

        if (display != null) {
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            display.getRealMetrics(metrics)
            rawW = metrics.widthPixels.coerceAtLeast(320)
            rawH = metrics.heightPixels.coerceAtLeast(320)
            densityDpi = metrics.densityDpi

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && (rawW <= 320 || rawH <= 320)) {
                val displayCtx = context.createDisplayContext(display)
                val wm = displayCtx.getSystemService(WindowManager::class.java)
                val bounds = wm.currentWindowMetrics.bounds
                rawW = bounds.width().coerceAtLeast(320)
                rawH = bounds.height().coerceAtLeast(320)
            }

            // Garante consistência com a rotação física do ecrã mesmo se métricas demorarem a propagar
            val rot = display.rotation
            val isRotLandscape = rot == Surface.ROTATION_90 || rot == Surface.ROTATION_270
            val longSide = maxOf(rawW, rawH)
            val shortSide = minOf(rawW, rawH)
            if (isRotLandscape && rawW < rawH) {
                rawW = longSide
                rawH = shortSide
            } else if (!isRotLandscape && rawW > rawH && shortSide >= 320) {
                val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
                val maxMetrics = DisplayMetrics()
                @Suppress("DEPRECATION")
                wm.defaultDisplay?.getRealMetrics(maxMetrics)
                if (maxMetrics.heightPixels > maxMetrics.widthPixels) {
                    rawW = maxMetrics.widthPixels.coerceAtLeast(320)
                    rawH = maxMetrics.heightPixels.coerceAtLeast(320)
                }
            }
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

    private fun ensureOrUpdateVirtualDisplay(
        projection: MediaProjection,
        width: Int,
        height: Int,
        densityDpi: Int,
        surface: Surface,
        handler: Handler? = null
    ) {
        val existing = virtualDisplay
        if (existing == null) {
            virtualDisplay = projection.createVirtualDisplay(
                "SinalLivreScreen",
                width,
                height,
                densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                surface,
                null,
                handler
            )
        } else {
            existing.resize(width, height, densityDpi)
            existing.surface = surface
        }
    }

    private fun requestSyncFrame(codec: MediaCodec) {
        try {
            val params = Bundle().apply {
                putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
            }
            codec.setParameters(params)
        } catch (_: Exception) {}
    }

    private fun applyEncoderBitrate(codec: MediaCodec, bitrateBps: Int) {
        try {
            val params = Bundle().apply {
                putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE, bitrateBps)
            }
            codec.setParameters(params)
        } catch (_: Exception) {}
    }

    private fun createConfiguredEncoder(
        codecType: VideoCodecType,
        width: Int,
        height: Int,
        tier: VideoQualityTier
    ): Pair<MediaCodec, Surface> {
        val mime = if (codecType == VideoCodecType.HEVC) {
            MediaFormat.MIMETYPE_VIDEO_HEVC
        } else {
            MediaFormat.MIMETYPE_VIDEO_AVC
        }
        val bitrate = tier.bitrateFor(isHevc = codecType == VideoCodecType.HEVC)
        val encoder = MediaCodec.createEncoderByType(mime)
        try {
            val baseFormat = MediaFormat.createVideoFormat(mime, width, height).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
                setInteger(MediaFormat.KEY_FRAME_RATE, tier.targetFps)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, KEYFRAME_INTERVAL_SEC)
            }
            val lowLatencyFormat = MediaFormat.createVideoFormat(mime, width, height).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
                setInteger(MediaFormat.KEY_FRAME_RATE, tier.targetFps)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, KEYFRAME_INTERVAL_SEC)
                setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, REPEAT_FRAME_AFTER_US)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    setInteger(MediaFormat.KEY_LATENCY, 0)
                }
            }
            try {
                encoder.configure(lowLatencyFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            } catch (_: Exception) {
                encoder.reset()
                encoder.configure(baseFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            }
            val surface = encoder.createInputSurface()
            encoder.start()
            return Pair(encoder, surface)
        } catch (e: Exception) {
            try {
                encoder.release()
            } catch (_: Exception) {}
            throw e
        }
    }

    private suspend fun runHardwareVideoStreamLoop(
        projection: MediaProjection,
        codecType: VideoCodecType,
        sendTimestamps: Boolean
    ): Boolean {
        val isHevc = codecType == VideoCodecType.HEVC
        val videoMagic = if (isHevc) AudioConstants.VIDEO_MAGIC_HEVC else AudioConstants.VIDEO_MAGIC_H264
        var (width, height, densityDpi) = computeCaptureDimensions()
        val initialTier = adaptiveController.currentTier
        Log.i(TAG, "Captura ${if (isHevc) "HEVC" else "H.264"} configurada para ${width}x${height} (${initialTier.labelPt})")

        val initial = try {
            createConfiguredEncoder(codecType, width, height, initialTier)
        } catch (e: Exception) {
            Log.w(TAG, "Codificador ${codecType.name} indisponível: ${e.message}")
            return false
        }

        var codec = initial.first
        var surface = initial.second
        mediaCodec = codec
        inputSurface = surface

        val displayDirty = AtomicBoolean(false)
        val dm = context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
        val displayThread = HandlerThread("SinalLivreDisplayWatch").apply { start() }
        val displayListener = object : DisplayManager.DisplayListener {
            override fun onDisplayAdded(displayId: Int) = Unit
            override fun onDisplayRemoved(displayId: Int) = Unit
            override fun onDisplayChanged(displayId: Int) {
                if (displayId == Display.DEFAULT_DISPLAY) {
                    displayDirty.set(true)
                }
            }
        }
        dm.registerDisplayListener(displayListener, Handler(displayThread.looper))

        return try {
            ensureOrUpdateVirtualDisplay(projection, width, height, densityDpi, surface)
            requestSyncFrame(codec)

            val bufferInfo = MediaCodec.BufferInfo()
            var cachedConfig: ByteArray? = null
            var lastDimCheckMs = System.currentTimeMillis()

            while (active.get() && currentCoroutineContext().isActive) {
                val nowMs = System.currentTimeMillis()
                if (displayDirty.compareAndSet(true, false) || nowMs - lastDimCheckMs >= 90L) {
                    lastDimCheckMs = nowMs
                    val (curW, curH, curDpi) = computeCaptureDimensions()
                    if (curW != width || curH != height) {
                        Log.i(TAG, "Orientação alterada (${codecType.name}): ${width}x${height} -> ${curW}x${curH}")
                        val next = try {
                            createConfiguredEncoder(codecType, curW, curH, adaptiveController.currentTier)
                        } catch (e: Exception) {
                            Log.w(TAG, "Falha ao reconfigurar ${codecType.name} na rotação (${curW}x${curH}): ${e.message}")
                            return false
                        }

                        // Informa o receptor para reiniciar o descodificador mantendo a mesma ligação TCP e VirtualDisplay
                        sendFrame(AudioConstants.VIDEO_MAGIC_RESET, byteArrayOf(0, 0, 0, 1))
                        ensureOrUpdateVirtualDisplay(projection, curW, curH, curDpi, next.second)
                        requestSyncFrame(next.first)

                        val oldCodec = codec
                        val oldSurface = surface
                        codec = next.first
                        surface = next.second
                        mediaCodec = codec
                        inputSurface = surface
                        cachedConfig = null
                        width = curW
                        height = curH
                        densityDpi = curDpi

                        try {
                            oldCodec.stop()
                        } catch (_: Exception) {}
                        try {
                            oldCodec.release()
                        } catch (_: Exception) {}
                        try {
                            oldSurface.release()
                        } catch (_: Exception) {}
                        continue
                    }
                }

                val outIndex = codec.dequeueOutputBuffer(bufferInfo, 20_000L)
                when {
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFormat = codec.outputFormat
                        val csd0 = extractCsdBytes(outFormat.getByteBuffer("csd-0"))
                        val csd1 = extractCsdBytes(outFormat.getByteBuffer("csd-1"))
                        val combined = csd0 + csd1
                        if (combined.isNotEmpty()) {
                            cachedConfig = combined
                            val splitNals = VideoCodecCapabilities.splitAnnexBNals(combined)
                            for (nal in splitNals) {
                                sendFrame(videoMagic, nal)
                            }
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
                                val normalized = ensureAnnexBPrefix(data)
                                cachedConfig = normalized
                                val splitNals = VideoCodecCapabilities.splitAnnexBNals(normalized)
                                for (nal in splitNals) {
                                    sendFrame(videoMagic, nal)
                                }
                            } else {
                                val isKeyFrame = (bufferInfo.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                                val frameNowMs = System.currentTimeMillis()
                                if (adaptiveController.shouldSendFrame(frameNowMs, isImportantFrame = isKeyFrame)) {
                                    val nalPayload = if (isKeyFrame && cachedConfig != null && !startsWithConfigNal(data, isHevc)) {
                                        cachedConfig!! + ensureAnnexBPrefix(data)
                                    } else {
                                        ensureAnnexBPrefix(data)
                                    }
                                    val sendStartMs = System.currentTimeMillis()
                                    val senderClockMs = if (sendTimestamps) (sendStartMs and 0x7FFFFFFFL) else null
                                    sendVideoPacket(videoMagic, nalPayload, senderClockMs)
                                    val sendElapsedMs = System.currentTimeMillis() - sendStartMs
                                    _framesSentCount.value = _framesSentCount.value + 1L

                                    val newTier = adaptiveController.recordFrameSent(sendElapsedMs, sendStartMs)
                                    if (newTier != null) {
                                        _qualityTier.value = newTier
                                        applyEncoderBitrate(codec, newTier.bitrateFor(isHevc))
                                        Log.i(TAG, "Qualidade Wi-Fi adaptada: ${newTier.labelPt} (${newTier.bitrateFor(isHevc) / 1000} kbps, ${newTier.targetFps} fps)")
                                    }
                                }
                            }
                        }
                        codec.releaseOutputBuffer(outIndex, false)
                    }
                }
            }
            true
        } catch (e: Exception) {
            Log.w(TAG, "Erro durante encoding ${codecType.name}: ${e.message}")
            _framesSentCount.value > 0L
        } finally {
            try {
                dm.unregisterDisplayListener(displayListener)
            } catch (_: Exception) {}
            try {
                displayThread.quitSafely()
            } catch (_: Exception) {}
            releaseEncoderResources()
        }
    }

    @SuppressLint("WrongConstant")
    private suspend fun runJpegStreamLoop(projection: MediaProjection, sendTimestamps: Boolean) {
        val thread = HandlerThread("SinalLivreJpegCapture").apply { start() }
        imageThread = thread
        val handler = Handler(thread.looper)

        val baos = ByteArrayOutputStream(64 * 1024)
        var reusableBitmap: Bitmap? = null
        var tightPixelBuffer: ByteArray? = null
        val jpegSwapLock = Any()

        fun createAndBindReader(w: Int, h: Int, dpi: Int) {
            val newReader = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
            newReader.setOnImageAvailableListener({ r ->
                val image = try {
                    r.acquireLatestImage()
                } catch (_: Exception) {
                    null
                } ?: return@setOnImageAvailableListener

                try {
                    if (!active.get()) return@setOnImageAvailableListener
                    synchronized(jpegSwapLock) {
                        if (imageReader !== r) return@setOnImageAvailableListener
                        val now = System.currentTimeMillis()
                        if (!adaptiveController.shouldSendFrame(now, isImportantFrame = false)) {
                            return@setOnImageAvailableListener
                        }

                        val plane = image.planes.firstOrNull() ?: return@setOnImageAvailableListener
                        val buffer = plane.buffer
                        val pixelStride = plane.pixelStride
                        val rowStride = plane.rowStride
                        if (pixelStride <= 0) return@setOnImageAvailableListener

                        val bmp = reusableBitmap?.takeIf { it.width == w && it.height == h }
                            ?: Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also {
                                reusableBitmap?.recycle()
                                reusableBitmap = it
                            }

                        val tightRowBytes = w * pixelStride
                        val tightTotalBytes = tightRowBytes * h
                        buffer.rewind()

                        if (rowStride == tightRowBytes && buffer.remaining() >= tightTotalBytes) {
                            bmp.copyPixelsFromBuffer(buffer)
                        } else {
                            val pixels = tightPixelBuffer?.takeIf { it.size == tightTotalBytes }
                                ?: ByteArray(tightTotalBytes).also { tightPixelBuffer = it }
                            val limit = buffer.limit()
                            for (row in 0 until h) {
                                val rowStart = row * rowStride
                                if (rowStart + tightRowBytes > limit) break
                                buffer.position(rowStart)
                                buffer.get(pixels, row * tightRowBytes, tightRowBytes)
                            }
                            bmp.copyPixelsFromBuffer(ByteBuffer.wrap(pixels))
                        }

                        baos.reset()
                        val quality = adaptiveController.currentTier.jpegQuality
                        bmp.compress(Bitmap.CompressFormat.JPEG, quality, baos)
                        val jpegBytes = baos.toByteArray()
                        if (jpegBytes.isNotEmpty()) {
                            val sendStartMs = System.currentTimeMillis()
                            val senderClockMs = if (sendTimestamps) (sendStartMs and 0x7FFFFFFFL) else null
                            sendVideoPacket(AudioConstants.VIDEO_MAGIC_JPEG, jpegBytes, senderClockMs)
                            val sendElapsedMs = System.currentTimeMillis() - sendStartMs
                            _framesSentCount.value = _framesSentCount.value + 1L

                            adaptiveController.recordFrameSent(sendElapsedMs, sendStartMs)?.let { newTier ->
                                _qualityTier.value = newTier
                            }
                        }
                    }
                } catch (ioEx: java.io.IOException) {
                    if (active.get()) {
                        Log.w(TAG, "Ligação encerrada no stream JPEG: ${ioEx.message}")
                        active.set(false)
                    }
                } catch (e: Exception) {
                    if (active.get() && imageReader === r) {
                        Log.w(TAG, "Frame JPEG ignorado: ${e.message}")
                    }
                } finally {
                    try {
                        image.close()
                    } catch (_: Exception) {}
                }
            }, handler)

            val oldReader: ImageReader?
            synchronized(jpegSwapLock) {
                oldReader = imageReader
                imageReader = newReader
                ensureOrUpdateVirtualDisplay(projection, w, h, dpi, newReader.surface, handler)
            }
            try {
                oldReader?.setOnImageAvailableListener(null, null)
                oldReader?.close()
            } catch (_: Exception) {}
        }

        try {
            var (width, height, densityDpi) = computeCaptureDimensions()
            Log.i(TAG, "Captura JPEG configurada para ${width}x${height}")
            createAndBindReader(width, height, densityDpi)

            while (active.get() && currentCoroutineContext().isActive) {
                kotlinx.coroutines.delay(90L)
                val (curW, curH, curDpi) = computeCaptureDimensions()
                if (curW != width || curH != height) {
                    Log.i(TAG, "Orientação alterada (JPEG): ${width}x${height} -> ${curW}x${curH}")
                    width = curW
                    height = curH
                    densityDpi = curDpi
                    createAndBindReader(width, height, densityDpi)
                }
            }
        } finally {
            synchronized(jpegSwapLock) {
                reusableBitmap?.recycle()
                reusableBitmap = null
                tightPixelBuffer = null
            }
            releaseJpegResources()
        }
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

    private fun startsWithConfigNal(data: ByteArray, isHevc: Boolean): Boolean {
        return if (isHevc) {
            VideoCodecCapabilities.isHevcConfigNal(VideoCodecCapabilities.extractHevcNalType(data))
        } else {
            VideoCodecCapabilities.extractH264NalType(data) == 7
        }
    }

    private fun sendVideoPacket(magic: Int, payload: ByteArray, senderTimestampMs: Long?) {
        synchronized(sendLock) {
            val out = dataOut ?: return
            if (senderTimestampMs != null) {
                out.writeInt(AudioConstants.VIDEO_MAGIC_TIMESTAMP)
                out.writeInt(8)
                out.writeLong(senderTimestampMs)
            }
            out.writeInt(magic)
            out.writeInt(payload.size)
            out.write(payload)
            out.flush()
        }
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
            imageReader?.setOnImageAvailableListener(null, null)
            imageReader?.close()
        } catch (_: Exception) {}
        imageReader = null

        try {
            imageThread?.quitSafely()
        } catch (_: Exception) {}
        imageThread = null
    }

    private fun releaseVirtualDisplay() {
        try {
            virtualDisplay?.release()
        } catch (_: Exception) {}
        virtualDisplay = null
    }

    private fun stopResourcesOnly() {
        active.set(false)
        _isStreaming.value = false
        releaseVirtualDisplay()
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
