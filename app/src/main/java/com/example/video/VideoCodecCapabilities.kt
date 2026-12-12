package com.example.video

import android.media.MediaCodecList
import android.media.MediaFormat

enum class VideoCodecType {
    H264,
    HEVC
}

/**
 * Utilitário para inspecção de suporte de hardware/plataforma HEVC (H.265)
 * e análise de cabeçalhos Annex-B para H.264 e HEVC.
 */
object VideoCodecCapabilities {

    fun hasHevcEncoder(): Boolean = hasCodec(MediaFormat.MIMETYPE_VIDEO_HEVC, isEncoder = true)

    fun hasHevcDecoder(): Boolean = hasCodec(MediaFormat.MIMETYPE_VIDEO_HEVC, isEncoder = false)

    private fun hasCodec(mimeType: String, isEncoder: Boolean): Boolean {
        return try {
            val infos = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            infos.any { info ->
                info.isEncoder == isEncoder &&
                    info.supportedTypes.any { it.equals(mimeType, ignoreCase = true) }
            }
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Devolve o deslocamento após o código de início Annex-B (0x00000001 ou 0x000001),
     * ou -1 se não houver bytes de cabeçalho suficientes.
     */
    fun findNalHeaderOffset(data: ByteArray): Int {
        if (data.size >= 5 && data[0] == 0.toByte() && data[1] == 0.toByte() &&
            data[2] == 0.toByte() && data[3] == 1.toByte()
        ) {
            return 4
        }
        if (data.size >= 4 && data[0] == 0.toByte() && data[1] == 0.toByte() &&
            data[2] == 1.toByte()
        ) {
            return 3
        }
        return -1
    }

    fun extractH264NalType(data: ByteArray): Int {
        val offset = findNalHeaderOffset(data)
        val idx = if (offset >= 0) offset else 0
        if (idx >= data.size) return -1
        return data[idx].toInt() and 0x1F
    }

    fun extractHevcNalType(data: ByteArray): Int {
        val offset = findNalHeaderOffset(data)
        val idx = if (offset >= 0) offset else 0
        if (idx >= data.size) return -1
        return (data[idx].toInt() ushr 1) and 0x3F
    }

    fun isHevcConfigNal(nalType: Int): Boolean = nalType in 32..34 // VPS(32), SPS(33), PPS(34)

    fun isHevcKeyFrameNal(nalType: Int): Boolean = nalType in 16..21 // BLA / IDR / CRA

    /**
     * Divide um buffer Annex-B que possa conter múltiplos NALs (ex.: VPS+SPS+PPS em csd-0 HEVC)
     * em pacotes individuais com prefixo 0x00000001.
     */
    fun splitAnnexBNals(data: ByteArray): List<ByteArray> {
        val result = mutableListOf<ByteArray>()
        var i = 0
        val startOffsets = mutableListOf<Pair<Int, Int>>() // startOfStartCode to prefixLen
        while (i <= data.size - 3) {
            if (data[i] == 0.toByte() && data[i + 1] == 0.toByte() && data[i + 2] == 1.toByte()) {
                if (i > 0 && data[i - 1] == 0.toByte()) {
                    startOffsets.add((i - 1) to 4)
                } else {
                    startOffsets.add(i to 3)
                }
                i += 3
            } else {
                i++
            }
        }
        if (startOffsets.isEmpty()) {
            if (data.isNotEmpty()) {
                result.add(byteArrayOf(0, 0, 0, 1) + data)
            }
            return result
        }
        for (idx in startOffsets.indices) {
            val (codePos, prefixLen) = startOffsets[idx]
            val bodyStart = codePos + prefixLen
            val bodyEnd = if (idx + 1 < startOffsets.size) startOffsets[idx + 1].first else data.size
            if (bodyEnd > bodyStart) {
                val nal = ByteArray(4 + (bodyEnd - bodyStart))
                nal[0] = 0
                nal[1] = 0
                nal[2] = 0
                nal[3] = 1
                System.arraycopy(data, bodyStart, nal, 4, bodyEnd - bodyStart)
                result.add(nal)
            }
        }
        return result
    }
}
