package com.dreamplayer.app

import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Issue #70: IEC 61937 AC3 packing + the transcode passthrough rule. */
class Ac3TranscodeTest {

    // ── packAc3Iec61937 (pure) ─────────────────────────────────────────────

    @Test
    fun `packer writes sync words, AC3 type and bit length little-endian (native)`() {
        // fake AC3 frame: byte 5 carries the bitstream mode (0x07 & 0x7)
        val frame = byteArrayOf(0x0B, 0x77, 0x10, 0x20, 0x30, 0x05, 0x60, 0x70)
        val packed = packAc3Iec61937(frame)
        // Pa/Pb sync words stored as native little-endian uint16_t:
        // 0xF872 -> [0x72, 0xF8], 0x4E1F -> [0x1F, 0x4E]
        assertEquals(0x72.toByte(), packed[0])
        assertEquals(0xF8.toByte(), packed[1])
        assertEquals(0x1F.toByte(), packed[2])
        assertEquals(0x4E.toByte(), packed[3])
        // Pc = type AC3 (0x0001) | bsmod(0x05) << 8 = 0x0501, little-endian
        assertEquals(0x01.toByte(), packed[4])
        assertEquals(0x05.toByte(), packed[5])
        // Pd = frame size in bits = 8 * 8 = 64 = 0x0040, little-endian
        assertEquals(0x40.toByte(), packed[6])
        assertEquals(0x00.toByte(), packed[7])
        // payload: 16-bit words byte-swapped (big-endian frame -> little-endian), even-padded
        assertEquals(8 + 8, packed.size)
        assertEquals(0x77.toByte(), packed[8]) // swap(0x0B,0x77) -> 77 0B
        assertEquals(0x0B.toByte(), packed[9])
    }

    @Test
    fun `packer pads an odd-sized frame to even length`() {
        val frame = byteArrayOf(0x0B, 0x77, 0x55) // 3 bytes, bsmod = 0x55 & 7 = 5
        val packed = packAc3Iec61937(frame)
        assertEquals(8 + 4, packed.size)
        assertEquals(0x18.toByte(), packed[6]) // 3 * 8 = 24 bits = 0x0018, LE low byte
        assertEquals(0x00.toByte(), packed[7]) // LE high byte
        assertEquals(0x00.toByte(), packed[8 + 3]) // pad byte stays zero
    }

    // ── passthroughFormatWithTranscode (pure) ──────────────────────────────

    @Test
    fun `transcode off keeps the full passthrough set`() {
        assertTrue(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_AC3, false))
        assertTrue(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_E_AC3_JOC, false))
        assertTrue(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_DTS_HD, false))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_AAC, false))
    }

    @Test
    fun `transcode on allows AC3 and DTS to pass through`() {
        assertTrue(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_AC3, true))
        assertTrue(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_DTS, true))
        assertTrue(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_DTS_HD, true))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_E_AC3, true))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_E_AC3_JOC, true))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_TRUEHD, true))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_AAC, true))
    }

    @Test
    fun `transcode all formats disables passthrough even for AC3 and DTS`() {
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_AC3, true, true))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_DTS, true, true))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_DTS_HD, true, true))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_E_AC3, true, true))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_TRUEHD, true, true))
        assertFalse(PlayerCodecs.passthroughFormatWithTranscode(MimeTypes.AUDIO_AAC, true, true))
    }

    @Test
    fun `ac3 bitrate is 640k for multichannel and 320k for stereo`() {
        assertEquals(640_000, Ac3Encoder.bitRateFor(6))
        assertEquals(640_000, Ac3Encoder.bitRateFor(8))
        assertEquals(320_000, Ac3Encoder.bitRateFor(2))
        assertEquals(320_000, Ac3Encoder.bitRateFor(1))
    }

    @Test
    fun `pcmBytesPerSample accepts all linear and float encodings`() {
        assertEquals(1, Ac3Encoder.pcmBytesPerSample(C.ENCODING_PCM_8BIT))
        assertEquals(2, Ac3Encoder.pcmBytesPerSample(C.ENCODING_PCM_16BIT))
        assertEquals(2, Ac3Encoder.pcmBytesPerSample(C.ENCODING_PCM_16BIT_BIG_ENDIAN))
        assertEquals(3, Ac3Encoder.pcmBytesPerSample(C.ENCODING_PCM_24BIT))
        assertEquals(3, Ac3Encoder.pcmBytesPerSample(C.ENCODING_PCM_24BIT_BIG_ENDIAN))
        assertEquals(4, Ac3Encoder.pcmBytesPerSample(C.ENCODING_PCM_32BIT))
        assertEquals(4, Ac3Encoder.pcmBytesPerSample(C.ENCODING_PCM_32BIT_BIG_ENDIAN))
        assertEquals(4, Ac3Encoder.pcmBytesPerSample(C.ENCODING_PCM_FLOAT))
        assertEquals(0, Ac3Encoder.pcmBytesPerSample(C.ENCODING_AC3))
    }

    @Test
    fun `candidateAc3SampleRates preserves 32-44-48k with 48k fallback and resamples others to 48k`() {
        assertEquals(listOf(48_000), Ac3Encoder.candidateAc3SampleRates(48_000))
        assertEquals(listOf(44_100, 48_000), Ac3Encoder.candidateAc3SampleRates(44_100))
        assertEquals(listOf(32_000, 48_000), Ac3Encoder.candidateAc3SampleRates(32_000))
        assertEquals(listOf(48_000), Ac3Encoder.candidateAc3SampleRates(96_000))
        assertEquals(listOf(48_000), Ac3Encoder.candidateAc3SampleRates(192_000))
        assertEquals(listOf(48_000), Ac3Encoder.candidateAc3SampleRates(24_000))
    }

    @Test
    fun `computeVolumeGains combines master amplification, trims and mutes`() {
        val def = Ac3Encoder.computeVolumeGains(0f, false, 0f, false, 0f, false, 0f, false)
        assertEquals(1f, def.front, 1e-4f)
        assertEquals(1f, def.center, 1e-4f)
        assertEquals(1f, def.surround, 1e-4f)
        assertEquals(1f, def.lfe, 1e-4f)

        val g = Ac3Encoder.computeVolumeGains(6f, false, -6f, false, 6f, false, 0f, true)
        assertEquals(1f, g.front, 1e-2f)     // +6 + (-6) = 0 dB
        assertEquals(3.981f, g.center, 1e-2f) // +12 dB
        assertEquals(0f, g.surround, 1e-5f)   // muted
        assertEquals(1.995f, g.lfe, 1e-2f)    // +6 dB

        val allMuted = Ac3Encoder.computeVolumeGains(12f, true, 6f, false, 6f, false, 6f, false)
        assertEquals(0f, allMuted.front, 1e-5f)
        assertEquals(0f, allMuted.center, 1e-5f)
        assertEquals(0f, allMuted.surround, 1e-5f)
        assertEquals(0f, allMuted.lfe, 1e-5f)
    }

    @Test
    fun `eos release delay covers buffered AC3 and IEC61937 audio and caps cleanly`() {
        // 5.1 raw AC-3 at 640 kbps (80 KB/s): 49.2 KB = 615 ms -> +500 ms -> min 1500 ms.
        assertEquals(
            1_500L,
            Ac3TranscodeSink.computeEosReleaseDelayMs(
                bufferSizeBytes = 49_200,
                sampleRate = 48_000,
                channels = 6,
                useIec61937 = false,
            ),
        )
        // 2.0 raw AC-3 at 320 kbps (40 KB/s): 49.2 KB = 1230 ms -> +500 ms = 1730 ms.
        assertEquals(
            1_730L,
            Ac3TranscodeSink.computeEosReleaseDelayMs(
                bufferSizeBytes = 49_200,
                sampleRate = 48_000,
                channels = 2,
                useIec61937 = false,
            ),
        )
        // IEC 61937 at 48 kHz stereo (192 KB/s): 49.2 KB = 256 ms -> min 1500 ms.
        assertEquals(
            1_500L,
            Ac3TranscodeSink.computeEosReleaseDelayMs(
                bufferSizeBytes = 49_200,
                sampleRate = 48_000,
                channels = 6,
                useIec61937 = true,
            ),
        )
        // Huge buffer is capped so the AVR still drops AC-3 promptly.
        assertEquals(
            4_000L,
            Ac3TranscodeSink.computeEosReleaseDelayMs(
                bufferSizeBytes = 1_000_000,
                sampleRate = 48_000,
                channels = 2,
                useIec61937 = false,
            ),
        )
        assertEquals(
            1_500L,
            Ac3TranscodeSink.computeEosReleaseDelayMs(
                bufferSizeBytes = 0,
                sampleRate = 48_000,
                channels = 6,
                useIec61937 = false,
            ),
        )
    }
}
