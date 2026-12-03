package com.dreamplayer.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * STREAMINFO bit layout regression test (bug fixed 2026-12-03):
 *
 * The FLAC parser read bytes data+0..3 (the min/max BLOCK SIZE, e.g. 0x1000)
 * instead of data+10..13 (the 20/3/5-bit sample rate / channels / bit depth),
 * so every FLAC reported a garbage sample rate (0x1000 misread -> 65537) and a
 * garbage bit depth - the player's "HI-RES LOSSLESS" badge never appeared.
 *
 * STREAMINFO (34 bytes) layout:
 *   0..1   min block size
 *   2..3   max block size
 *   4..9   min/max frame size (3 + 3)
 *   10..12 sample rate (20 bits) | channels (3 bits) | bps high bit
 *   13     bps low 4 bits (bps+1)
 *   14..17 total samples (36 bits)
 */
class AudioTagParserStreamInfoTest {

    /** Builds a valid `fLaC` head with one STREAMINFO block. */
    private fun flacHead(rate: Int, channels: Int, bits: Int): ByteArray {
        val b = ByteArray(4 + 4 + 34)
        b[0] = 'f'.code.toByte()
        b[1] = 'L'.code.toByte()
        b[2] = 'a'.code.toByte()
        b[3] = 'C'.code.toByte()
        b[4] = 0x80.toByte() // STREAMINFO, last-block flag
        b[5] = 0
        b[6] = 0
        b[7] = 34
        val d = 8
        // min/max block size = 4096 (0x1000) - the bytes the old buggy code read
        b[d] = 0x10
        b[d + 1] = 0x00
        b[d + 2] = 0x10
        b[d + 3] = 0x00
        b[d + 10] = ((rate shr 12) and 0xFF).toByte()
        b[d + 11] = ((rate shr 4) and 0xFF).toByte()
        b[d + 12] = (((rate and 0x0F) shl 4) or (((channels - 1) and 0x07) shl 1) or
            (((bits - 1) shr 4) and 0x01)).toByte()
        b[d + 13] = (((bits - 1) and 0x0F) shl 4).toByte()
        return b
    }

    @Test
    fun `24-bit 96kHz stereo parses exactly`() {
        val r = AudioTagParser.parse(flacHead(rate = 96000, channels = 2, bits = 24))
        assertEquals(96000, r.sampleRate)
        assertEquals(24, r.bits)
        assertEquals(2, r.channels)
    }

    @Test
    fun `24-bit 48kHz and 32-bit 192kHz 5_1 round-trip`() {
        val a = AudioTagParser.parse(flacHead(rate = 48000, channels = 2, bits = 24))
        assertEquals(48000, a.sampleRate)
        assertEquals(24, a.bits)

        val b = AudioTagParser.parse(flacHead(rate = 192000, channels = 6, bits = 32))
        assertEquals(192000, b.sampleRate)
        assertEquals(32, b.bits)
        assertEquals(6, b.channels)
    }

    @Test
    fun `16-bit 44100 is lossless but not hi-res`() {
        val r = AudioTagParser.parse(flacHead(rate = 44100, channels = 2, bits = 16))
        assertEquals(44100, r.sampleRate)
        assertEquals(16, r.bits)
    }

    @Test
    fun `the reported rate is never the block size`() {
        // The bug: data+0..3 held 0x1000 and was returned as "65537".
        val r = AudioTagParser.parse(flacHead(rate = 96000, channels = 2, bits = 24))
        org.junit.Assert.assertNotEquals(65537, r.sampleRate)
        org.junit.Assert.assertNotEquals(30720, r.sampleRate)
        org.junit.Assert.assertNotEquals(73729, r.sampleRate)
    }

    @Test
    fun `garbage input parses to nulls, never throws`() {
        val r = AudioTagParser.parse(ByteArray(48) { (it * 7 % 256).toByte() })
        assertNull(r.sampleRate)
        assertNull(r.bits)
    }
}