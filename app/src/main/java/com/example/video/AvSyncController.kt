package com.example.video

import kotlin.math.abs

/**
 * Decisão de apresentação de um frame de vídeo relativamente ao relógio de áudio.
 */
sealed class AvSyncDecision {
    data object RenderNow : AvSyncDecision()
    data class Delay(val waitMs: Long) : AvSyncDecision()
    data object DropLateFrame : AvSyncDecision()
}

/**
 * Controlador de sincronização Áudio/Vídeo baseado em timestamps do emissor e estimativa
 * contínua de deriva de relógio (EMA) entre emissor e receptor.
 */
class AvSyncController(
    private val syncDeadbandMs: Long = 22L,
    private val maxVideoHoldMs: Long = 140L,
    private val lateDropThresholdMs: Long = 85L,
    private val audioClockStaleMs: Long = 1500L
) {
    private val lock = Any()

    private var clockOffsetMs: Double? = null
    private var lastAudioSenderTsMs: Long = -1L
    private var lastAudioLocalAtMs: Long = 0L
    private var audioPlayoutLagMs: Long = 40L

    private var lastVideoSenderTsMs: Long = -1L
    private var lastVideoLocalAtMs: Long = 0L
    private var avDriftCorrectionMs: Long = 0L

    /**
     * Regista a recepção/reprodução de áudio com o timestamp original do emissor
     * e a latência estimada do buffer/AudioTrack local.
     */
    fun onAudioTimestamp(
        senderTimestampMs: Long,
        localNowMs: Long = System.currentTimeMillis(),
        playoutLagMs: Long = 40L
    ) {
        if (senderTimestampMs <= 0L) return
        synchronized(lock) {
            val sampleOffset = (localNowMs - senderTimestampMs).toDouble()
            val prevOffset = clockOffsetMs
            clockOffsetMs = if (prevOffset == null) {
                sampleOffset
            } else {
                val delta = sampleOffset - prevOffset
                // Descarta picos extremos de rede ao actualizar deriva, mas segue desvios reais
                val alpha = if (abs(delta) > 250.0) 0.02 else 0.08
                prevOffset + alpha * delta
            }
            lastAudioSenderTsMs = senderTimestampMs
            lastAudioLocalAtMs = localNowMs
            audioPlayoutLagMs = playoutLagMs.coerceIn(0L, 400L)
        }
    }

    /**
     * Avalia se o frame de vídeo deve ser apresentado imediatamente, atrasado para alinhar
     * com o buffer de áudio, ou descartado (apenas não-keyframes) caso esteja atrasado.
     */
    fun evaluateVideoFrame(
        senderTimestampMs: Long?,
        isKeyFrame: Boolean,
        localNowMs: Long = System.currentTimeMillis(),
        hasAudioStream: Boolean = true
    ): AvSyncDecision {
        synchronized(lock) {
            if (!hasAudioStream || senderTimestampMs == null || senderTimestampMs <= 0L) {
                return evaluateArrivalPacingLocked(localNowMs, isKeyFrame)
            }

            if (lastAudioSenderTsMs <= 0L || (localNowMs - lastAudioLocalAtMs) > audioClockStaleMs) {
                // Sem referência recente de áudio; usa apenas cadência local sem acumular atraso
                lastVideoSenderTsMs = senderTimestampMs
                lastVideoLocalAtMs = localNowMs
                return AvSyncDecision.RenderNow
            }

            // Posição estimada do relógio do emissor que está a sair neste momento no altifalante
            val elapsedSinceAudioPacket = (localNowMs - lastAudioLocalAtMs).coerceAtLeast(0L)
            val audioNowAtSpeakerSenderClock =
                lastAudioSenderTsMs + elapsedSinceAudioPacket - audioPlayoutLagMs

            // leadMs > 0 => o frame de vídeo pertence a um instante futuro face ao áudio ouvido agora
            // leadMs < 0 => o vídeo está atrasado relativamente ao áudio
            val leadMs = senderTimestampMs - audioNowAtSpeakerSenderClock
            avDriftCorrectionMs = leadMs
            lastVideoSenderTsMs = senderTimestampMs
            lastVideoLocalAtMs = localNowMs

            return when {
                leadMs > syncDeadbandMs -> {
                    AvSyncDecision.Delay(leadMs.coerceAtMost(maxVideoHoldMs))
                }
                leadMs < -lateDropThresholdMs && !isKeyFrame -> {
                    AvSyncDecision.DropLateFrame
                }
                else -> AvSyncDecision.RenderNow
            }
        }
    }

    private fun evaluateArrivalPacingLocked(localNowMs: Long, isKeyFrame: Boolean): AvSyncDecision {
        val prevLocal = lastVideoLocalAtMs
        lastVideoLocalAtMs = localNowMs
        if (prevLocal <= 0L) return AvSyncDecision.RenderNow
        val gap = localNowMs - prevLocal
        // Se um lote de frames ficou preso e chegou de rajada (< 4ms), descarta não-keyframes intermédios
        if (gap < 4L && !isKeyFrame) {
            return AvSyncDecision.DropLateFrame
        }
        return AvSyncDecision.RenderNow
    }

    fun currentDriftMs(): Long = synchronized(lock) { avDriftCorrectionMs }

    fun reset() {
        synchronized(lock) {
            clockOffsetMs = null
            lastAudioSenderTsMs = -1L
            lastAudioLocalAtMs = 0L
            audioPlayoutLagMs = 40L
            lastVideoSenderTsMs = -1L
            lastVideoLocalAtMs = 0L
            avDriftCorrectionMs = 0L
        }
    }
}
