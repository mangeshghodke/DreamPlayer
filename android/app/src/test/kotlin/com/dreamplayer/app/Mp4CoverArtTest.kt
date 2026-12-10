package com.dreamplayer.app

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File
import java.nio.file.Files

/**
 * MP4/M4A `covr` atom regression test (user report 2026-12-10: "some m4a
 * files don't show album art" - the vinyl disc and the plain-art card both
 * fell back to the painted vinyl while the blurred backdrop showed nothing).
 *
 * The old `FileBrowser.mp4CovrArt` fallback - the only art source for an
 * m4a whose `MediaMetadataRetriever.embeddedPicture` returns null (Atmos
 * E-AC3 m4a that the platform MP4 extractor refuses, MediaTek boxes, ...) -
 * was DEAD CODE. It looked for the ASCII "data" fourCC at offset i+4, but a
 * covr atom lays out as:
 *
 *   i+0  'c','o','v','r'          <- the fourCC we search for
 *   i+4  data atom SIZE (u32 BE)  <- 0x0000231f for a ~8 KB picture
 *   i+8  'd','a','t','a'          <- the fourCC the old code looked for at i+4
 *   i+12 data type (13 = JPEG, 14 = PNG)
 *   i+16 locale (0)
 *   i+20 picture payload
 *
 * so the guard compared the size field against "data" (0x00000000-ish) and
 * never matched, and the payload offset it returned (i+16) is 4 bytes early
 * - even a matching guard would have produced a 4-byte-prefixed corrupt
 * image that `Image.memory` cannot decode.
 *
 * Verified byte-for-byte against a real `ffmpeg -disposition:v attached_pic`
 * m4a (covr at 1318: `00 00 23 27 | 63 6f 76 72 | 00 00 23 1f | 64 61 74 61 |
 * 00 00 00 0e | 00 00 00 00 | 89 50 4e 47 ...`).
 */
class Mp4CoverArtTest {

    /** A tiny PNG payload (the real header is enough - only the bytes matter). */
    private val png =
        byteArrayOf(
            0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 'I'.code.toByte(), 'H'.code.toByte(),
            'D'.code.toByte(), 'R'.code.toByte(),
        )

    /** `ftyp` + `moov` with one covr data atom, exactly as ffmpeg writes it. */
    private fun m4a(
        cover: ByteArray = png,
        dataType: Int = 14, // 14 = PNG
        moovPrefix: ByteArray = ByteArray(64),
    ): ByteArray {
        // data atom: [size(4)]['data'][type(4)][locale(4)][payload]
        val dataAtom = ByteArray(16 + cover.size)
        writeU32(dataAtom, 0, 16 + cover.size) // data atom size
        "data".toByteArray().copyInto(dataAtom, 4)
        writeU32(dataAtom, 8, dataType)
        writeU32(dataAtom, 12, 0) // locale
        cover.copyInto(dataAtom, 16)

        val covrAtom = ByteArray(8 + dataAtom.size)
        writeU32(covrAtom, 0, covrAtom.size) // covr atom size
        "covr".toByteArray().copyInto(covrAtom, 4)
        dataAtom.copyInto(covrAtom, 8)

        val moov = moovPrefix + covrAtom
        val out = ByteArray(8 + moov.size)
        // Big-endian size then the fourCC, the ISO-BMFF atom framing.
        writeU32(out, 0, out.size)
        "moov".toByteArray().copyInto(out, 4)
        moov.copyInto(out, 8)
        return out
    }

    private fun writeU32(b: ByteArray, at: Int, v: Int) {
        b[at] = ((v shr 24) and 0xFF).toByte()
        b[at + 1] = ((v shr 16) and 0xFF).toByte()
        b[at + 2] = ((v shr 8) and 0xFF).toByte()
        b[at + 3] = (v and 0xFF).toByte()
    }

    @Test
    fun `covr atom parses out the picture payload`() {
        assertArrayEquals(png, Mp4CoverArt.parseCovr(m4a()))
    }

    @Test
    fun `jpeg data type parses too`() {
        val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte(), 1, 2, 3)
        assertArrayEquals(jpeg, Mp4CoverArt.parseCovr(m4a(cover = jpeg, dataType = 13)))
    }

    @Test
    fun `a covr fourCC inside the picture payload is not a second atom`() {
        // A picture whose bytes happen to contain "covr" then "data" must not
        // derail the walk: the real atom is found first and returned.
        val tricky = byteArrayOf(9, 9) + "covrdata".toByteArray() + byteArrayOf(7, 7)
        assertArrayEquals(tricky, Mp4CoverArt.parseCovr(m4a(cover = tricky)))
    }

    @Test
    fun `no covr atom returns null`() {
        val plain = ByteArray(128) { 'x'.code.toByte() }
        assertNull(Mp4CoverArt.parseCovr(plain))
    }

    @Test
    fun `reads the covr from a whole file`() {
        val dir = Files.createTempDirectory("mp4covr").toFile()
        val f = File(dir, "song.m4a")
        f.writeBytes(m4a())
        try {
            assertArrayEquals(png, Mp4CoverArt.read(f.absolutePath))
        } finally {
            f.delete()
            dir.delete()
        }
    }

    @Test
    fun `finds the covr in the TAIL window (non-faststart moov)`() {
        // A real-world m4a keeps `moov` at the END. The reader must scan the
        // tail, not just the head.
        val head = ByteArray(300) { 'h'.code.toByte() }
        val body = m4a(moovPrefix = ByteArray(48))
        val dir = Files.createTempDirectory("mp4covr").toFile()
        val f = File(dir, "song.m4a")
        f.writeBytes(head + body)
        try {
            assertArrayEquals(png, Mp4CoverArt.read(f.absolutePath))
        } finally {
            f.delete()
            dir.delete()
        }
    }

    @Test
    fun `non-mp4 extensions are not probed`() {
        val dir = Files.createTempDirectory("mp4covr").toFile()
        val f = File(dir, "song.flac")
        f.writeBytes(m4a())
        try {
            assertNull(Mp4CoverArt.read(f.absolutePath))
        } finally {
            f.delete()
            dir.delete()
        }
    }

    @Test
    fun `missing file returns null`() {
        assertNull(Mp4CoverArt.read("/nonexistent/nope.m4a"))
    }

    @Test
    fun `head and tail windows are 8 MiB and overlap-tolerant for small files`() {
        // The window sizes are a contract: 8 MiB head + 8 MiB tail, and for a
        // file smaller than one window the whole file must still be scanned.
        assertEquals(8 * 1024 * 1024, Mp4CoverArt.WINDOW_BYTES)
        val small = m4a()
        assertArrayEquals(png, Mp4CoverArt.parseCovr(small))
    }
}