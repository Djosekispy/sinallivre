package com.example.video

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VideoSection1Test {

    @Test
    fun `AvSyncController paces early frames, keeps deadband, and drops only late non-keyframes`() {
        val sync = AvSyncController(
            syncDeadbandMs = 20L,
            maxVideoHoldMs = 140L,
            lateDropThresholdMs = 80L
        )

        // Áudio chegou com timestamp 10_000 ms e lag local no altifalante de 40 ms -> posição ouvida agora = 9_960 ms
        sync.onAudioTimestamp(senderTimestampMs = 10_000L, localNowMs = 50_000L, playoutLagMs = 40L)

        // Vídeo dentro da banda morta (±20ms) -> renderizar imediatamente
        val onTime = sync.evaluateVideoFrame(senderTimestampMs = 9_970L, isKeyFrame = false, localNowMs = 50_000L)
        assertEquals(AvSyncDecision.RenderNow, onTime)

        // Vídeo adiantado 70ms -> segurar exactamente 70ms para manter lábios sincronizados
        val early = sync.evaluateVideoFrame(senderTimestampMs = 10_030L, isKeyFrame = false, localNowMs = 50_000L)
        assertEquals(AvSyncDecision.Delay(70L), early)

        // Vídeo extremamente adiantado -> limitado ao máximo de 140ms
        val veryEarly = sync.evaluateVideoFrame(senderTimestampMs = 10_500L, isKeyFrame = false, localNowMs = 50_000L)
        assertEquals(AvSyncDecision.Delay(140L), veryEarly)

        // Vídeo atrasado > 80ms num frame P/B -> descartar para recuperar atraso
        val lateNonKey = sync.evaluateVideoFrame(senderTimestampMs = 9_850L, isKeyFrame = false, localNowMs = 50_000L)
        assertEquals(AvSyncDecision.DropLateFrame, lateNonKey)

        // Keyframe atrasado nunca deve ser descartado para não corromper a imagem
        val lateKey = sync.evaluateVideoFrame(senderTimestampMs = 9_850L, isKeyFrame = true, localNowMs = 50_000L)
        assertEquals(AvSyncDecision.RenderNow, lateKey)
    }

    @Test
    fun `AdaptiveVideoController steps down on Wi-Fi congestion and recovers on smooth delivery`() {
        val controller = AdaptiveVideoController(initialTier = VideoQualityTier.STANDARD)
        assertEquals(VideoQualityTier.STANDARD, controller.currentTier)

        // Pico de latência TCP (>140ms) força redução imediata após cooldown
        val down1 = controller.recordFrameSent(sendDurationMs = 160L, nowMs = 2_000L)
        assertEquals(VideoQualityTier.BALANCED, down1)

        // Cooldown impede queda dupla instantânea
        val ignoredCooldown = controller.recordFrameSent(sendDurationMs = 180L, nowMs = 2_300L)
        assertNull(ignoredCooldown)

        // Novo pico após cooldown desce para LOW
        val down2 = controller.recordFrameSent(sendDurationMs = 180L, nowMs = 4_000L)
        assertEquals(VideoQualityTier.LOW, down2)

        // Vários frames rápidos (<16ms) após o cooldown de subida recuperam para BALANCED
        var recovered: VideoQualityTier? = null
        var t = 10_500L
        for (i in 0 until 45) {
            t += 40L
            recovered = controller.recordFrameSent(sendDurationMs = 6L, nowMs = t) ?: recovered
        }
        assertEquals(VideoQualityTier.BALANCED, recovered)
        assertTrue(VideoQualityTier.STANDARD.bitrateFor(isHevc = true) < VideoQualityTier.STANDARD.bitrateFor(isHevc = false))
    }

    @Test
    fun `AdaptiveVideoController enforces target FPS spacing while never dropping keyframes`() {
        val controller = AdaptiveVideoController(initialTier = VideoQualityTier.LOW) // 83ms min interval
        assertTrue(controller.shouldSendFrame(nowMs = 1_000L, isImportantFrame = false))
        assertFalse(controller.shouldSendFrame(nowMs = 1_030L, isImportantFrame = false))
        assertTrue(controller.shouldSendFrame(nowMs = 1_030L, isImportantFrame = true))
        assertTrue(controller.shouldSendFrame(nowMs = 1_120L, isImportantFrame = false))
    }

    @Test
    fun `VideoCodecCapabilities parses H264 and HEVC NAL headers and splits combined Annex-B CSD`() {
        val h264Sps = byteArrayOf(0, 0, 0, 1, 0x67, 0x42, 0x00)
        val h264Idr3 = byteArrayOf(0, 0, 1, 0x65, 0x88.toByte())
        assertEquals(7, VideoCodecCapabilities.extractH264NalType(h264Sps))
        assertEquals(5, VideoCodecCapabilities.extractH264NalType(h264Idr3))

        // HEVC NAL header: (byte >> 1) & 0x3F -> VPS(32)=0x40, SPS(33)=0x42, PPS(34)=0x44, IDR(19)=0x26
        val hevcVps = byteArrayOf(0, 0, 0, 1, 0x40, 0x01)
        val hevcSps = byteArrayOf(0, 0, 0, 1, 0x42, 0x01)
        val hevcPps = byteArrayOf(0, 0, 0, 1, 0x44, 0x01)
        val hevcIdr = byteArrayOf(0, 0, 0, 1, 0x26, 0x01)

        assertEquals(32, VideoCodecCapabilities.extractHevcNalType(hevcVps))
        assertTrue(VideoCodecCapabilities.isHevcConfigNal(32))
        assertTrue(VideoCodecCapabilities.isHevcConfigNal(33))
        assertTrue(VideoCodecCapabilities.isHevcConfigNal(34))
        assertFalse(VideoCodecCapabilities.isHevcConfigNal(19))
        assertTrue(VideoCodecCapabilities.isHevcKeyFrameNal(VideoCodecCapabilities.extractHevcNalType(hevcIdr)))

        val combined = hevcVps + hevcSps + hevcPps
        val split = VideoCodecCapabilities.splitAnnexBNals(combined)
        assertEquals(3, split.size)
        assertEquals(32, VideoCodecCapabilities.extractHevcNalType(split[0]))
        assertEquals(33, VideoCodecCapabilities.extractHevcNalType(split[1]))
        assertEquals(34, VideoCodecCapabilities.extractHevcNalType(split[2]))
        assertNotNull(split[0])
    }
}
