package com.example.video

/**
 * Níveis adaptativos de qualidade de vídeo ajustados conforme o desempenho do Wi-Fi.
 */
enum class VideoQualityTier(
    val h264BitrateBps: Int,
    val hevcBitrateBps: Int,
    val targetFps: Int,
    val minFrameIntervalMs: Long,
    val jpegQuality: Int,
    val labelPt: String
) {
    LOW(
        h264BitrateBps = 600_000,
        hevcBitrateBps = 420_000,
        targetFps = 12,
        minFrameIntervalMs = 83L,
        jpegQuality = 40,
        labelPt = "Rede lenta"
    ),
    BALANCED(
        h264BitrateBps = 1_100_000,
        hevcBitrateBps = 750_000,
        targetFps = 18,
        minFrameIntervalMs = 55L,
        jpegQuality = 54,
        labelPt = "Adaptado"
    ),
    STANDARD(
        h264BitrateBps = 1_850_000,
        hevcBitrateBps = 1_250_000,
        targetFps = 24,
        minFrameIntervalMs = 41L,
        jpegQuality = 68,
        labelPt = "Estável"
    ),
    HIGH(
        h264BitrateBps = 2_600_000,
        hevcBitrateBps = 1_750_000,
        targetFps = 30,
        minFrameIntervalMs = 33L,
        jpegQuality = 78,
        labelPt = "Alta"
    );

    fun bitrateFor(isHevc: Boolean): Int = if (isHevc) hevcBitrateBps else h264BitrateBps
}

/**
 * Controlador adaptativo de bitrate e FPS baseado no tempo de envio TCP (contrapressão de rede)
 * com histerese para evitar oscilações bruscas.
 */
class AdaptiveVideoController(
    initialTier: VideoQualityTier = VideoQualityTier.STANDARD
) {
    private val tiers = VideoQualityTier.entries
    private val lock = Any()

    private var currentTierIndex = tiers.indexOf(initialTier).coerceAtLeast(0)
    private var smoothedSendMs = 8.0
    private var smoothStreak = 0
    private var lastAdjustmentMs = 0L
    private var lastEmittedFrameMs = 0L

    val currentTier: VideoQualityTier
        get() = synchronized(lock) { tiers[currentTierIndex] }

    /**
     * Verifica se já passou tempo suficiente desde o último frame enviado no patamar de FPS actual.
     * Frames de configuração e keyframes não devem ser limitados.
     */
    fun shouldSendFrame(nowMs: Long, isImportantFrame: Boolean): Boolean {
        synchronized(lock) {
            if (isImportantFrame) {
                lastEmittedFrameMs = nowMs
                return true
            }
            val minInterval = tiers[currentTierIndex].minFrameIntervalMs
            if (nowMs - lastEmittedFrameMs >= minInterval) {
                lastEmittedFrameMs = nowMs
                return true
            }
            return false
        }
    }

    /**
     * Regista o tempo que demorou a enviar um frame e devolve o novo patamar caso tenha havido ajuste.
     */
    fun recordFrameSent(sendDurationMs: Long, nowMs: Long = System.currentTimeMillis()): VideoQualityTier? {
        synchronized(lock) {
            val clamped = sendDurationMs.coerceAtLeast(0L).toDouble()
            smoothedSendMs = smoothedSendMs * 0.78 + clamped * 0.22

            val downgradeCooldownPassed = (nowMs - lastAdjustmentMs) >= 1400L
            val upgradeCooldownPassed = (nowMs - lastAdjustmentMs) >= 5500L

            // Pico severo ou envio continuamente congestionado -> reduz qualidade imediatamente
            if ((clamped >= 140.0 || smoothedSendMs >= 46.0) &&
                currentTierIndex > 0 &&
                downgradeCooldownPassed
            ) {
                currentTierIndex -= 1
                smoothStreak = 0
                lastAdjustmentMs = nowMs
                return tiers[currentTierIndex]
            }

            if (smoothedSendMs <= 16.0 && clamped <= 24.0) {
                smoothStreak++
                if (smoothStreak >= 36 && currentTierIndex < tiers.lastIndex && upgradeCooldownPassed) {
                    currentTierIndex += 1
                    smoothStreak = 0
                    lastAdjustmentMs = nowMs
                    return tiers[currentTierIndex]
                }
            } else if (clamped > 32.0) {
                smoothStreak = (smoothStreak - 3).coerceAtLeast(0)
            }

            return null
        }
    }

    fun reset(tier: VideoQualityTier = VideoQualityTier.STANDARD) {
        synchronized(lock) {
            currentTierIndex = tiers.indexOf(tier).coerceAtLeast(0)
            smoothedSendMs = 8.0
            smoothStreak = 0
            lastAdjustmentMs = 0L
            lastEmittedFrameMs = 0L
        }
    }
}
