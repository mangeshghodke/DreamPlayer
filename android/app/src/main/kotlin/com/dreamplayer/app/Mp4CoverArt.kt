package com.dreamplayer.app

import java.io.File
import java.io.RandomAccessFile

/**
 * Reads the embedded picture of an MP4/M4A/MOV container by parsing the `covr`
 * atom directly. Pure Kotlin (no Android APIs) so it is unit-testable on the
 * JVM - see `Mp4CoverArtTest`.
 *
 * WHY THIS EXISTS: `MediaMetadataRetriever.embeddedPicture` is the first
 * choice, but it returns null for plenty of valid files - an Atmos (E-AC3)
 * m4a the platform MP4 extractor refuses, some MediaTek boxes that report no
 * picture for a valid atom (Discord report 2026-11-30: the vinyl art showed
 * on one Android box and not another), and every source read through the SMB
 * loopback proxy where the extractor has to seek to the END of a file whose
 * `moov` sits there. Without a direct parse those files show NO album art at
 * all: the vinyl disc and the plain-art card both fall back to the painted
 * vinyl, and the blurred album-art backdrop never renders.
 *
 * Atom layout (ISO-BMFF), for a `covr` fourCC found at offset `i`:
 *
 * ```
 * i+0   'c','o','v','r'           the fourCC we scan for
 * i+4   data atom size (u32 BE)   e.g. 0x0000231f for a ~8 KB picture
 * i+8   'd','a','t','a'           the fourCC the earlier code looked for at i+4
 * i+12  data type (13 = JPEG, 14 = PNG)
 * i+16  locale (0)
 * i+20  picture payload
 * ```
 *
 * The payload therefore starts at `i + 20`, and the data atom's size field (at
 * `i + 4`) covers its 8-byte header plus the 8 bytes of type+locale, so
 * `payloadLen = size - 16`.
 */
object Mp4CoverArt {

    /** Head and tail window: `moov` sits at the end of non-faststart files. */
    const val WINDOW_BYTES: Int = 8 * 1024 * 1024

    private val COVR = "covr".toByteArray(Charsets.US_ASCII)
    private val DATA = "data".toByteArray(Charsets.US_ASCII)

    /** Extensions whose pictures this parser knows how to find. */
    fun isSupportedPath(path: String): Boolean {
        val ext = path.substringAfterLast('.', "").lowercase()
        return ext == "mp4" || ext == "m4a" || ext == "m4b" || ext == "mov"
    }

    /**
     * Reads the head and tail of the file at [filePath] and returns the first
     * valid `covr` payload found, or null when there is none (or the file
     * cannot be read / is not a supported container).
     */
    fun read(filePath: String): ByteArray? {
        if (!isSupportedPath(filePath)) return null
        val f = File(filePath)
        if (!f.exists()) return null
        return try {
            val len = f.length()
            // A file shorter than one window is scanned whole.
            val headSize = minOf(len, WINDOW_BYTES.toLong()).toInt()
            val head = ByteArray(headSize)
            RandomAccessFile(f, "r").use { raf ->
                raf.readFully(head)
                if (len > headSize) {
                    val tailSize = minOf(len, WINDOW_BYTES.toLong()).toInt()
                    val tail = ByteArray(tailSize)
                    raf.seek(len - tailSize)
                    raf.readFully(tail)
                    parseCovr(head) ?: parseCovr(tail)
                } else {
                    parseCovr(head)
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    /**
     * Scans one byte window for a `covr` atom and returns its picture payload.
     * Every occurrence is checked against the `data` fourCC at `i + 8`, so a
     * picture whose own bytes contain "covr" cannot fool the walk.
     */
    fun parseCovr(buf: ByteArray): ByteArray? {
        var i = indexOf(buf, COVR, 0)
        while (i >= 4) {
            // The covr atom's payload is a 'data' atom: size(u32) + fourCC +
            // type(4) + locale(4). The fourCC therefore lives at i+8 and the
            // payload at i+20.
            if (i + 20 <= buf.size && matches(buf, i + 8, DATA)) {
                val dataSize = readUInt32BE(buf, i + 4)
                val payloadLen = dataSize - 16
                if (payloadLen > 0 && i + 20 + payloadLen <= buf.size) {
                    return buf.copyOfRange(i + 20, i + 20 + payloadLen)
                }
            }
            i = indexOf(buf, COVR, i + 1)
        }
        return null
    }

    private fun indexOf(haystack: ByteArray, needle: ByteArray, from: Int): Int {
        if (needle.isEmpty()) return -1
        outer@ for (i in from..(haystack.size - needle.size)) {
            for (j in needle.indices) {
                if (haystack[i + j] != needle[j]) continue@outer
            }
            return i
        }
        return -1
    }

    private fun matches(buf: ByteArray, at: Int, needle: ByteArray): Boolean {
        if (at < 0 || at + needle.size > buf.size) return false
        for (j in needle.indices) {
            if (buf[at + j] != needle[j]) return false
        }
        return true
    }

    private fun readUInt32BE(buf: ByteArray, at: Int): Int =
        ((buf[at].toInt() and 0xFF) shl 24) or
            ((buf[at + 1].toInt() and 0xFF) shl 16) or
            ((buf[at + 2].toInt() and 0xFF) shl 8) or
            (buf[at + 3].toInt() and 0xFF)
}