package com.dreamplayer.app

import android.util.Log
import androidx.media3.common.C
import kotlin.math.pow

data class Ac3VolumeGains(
    val front: Float = 1f,
    val center: Float = 1f,
    val surround: Float = 1f,
    val lfe: Float = 1f,
)

/**
 * JNI wrapper around the minimal FFmpeg build that contains only the AC3
 * encoder (`libac3enc.so`, built from `ac3enc_jni.c` + `tool/build_ffmpeg_ac3.sh`).
 * Same encoder Kodi uses for "transcode to Dolby Digital"
 * (xbmc AEEncoderFFmpeg: AV_CODEC_ID_AC3, S16P planar, 1536-sample frames).
 *
 * Raw AC3 frames out; IEC61937 packing happens in [packAc3Iec61937].
 */
object Ac3Encoder {
    private const val TAG = "Ac3Encoder"
    private var libLoaded = false
    @Volatile
    var currentGains = Ac3VolumeGains()
        private set
    private var activeHandle: Long = 0L

    @Synchronized
    fun ensureLoaded(): Boolean {
        if (libLoaded) return true
        return try {
            System.loadLibrary("ac3enc")
            libLoaded = true
            true
        } catch (e: UnsatisfiedLinkError) {
            Log.w(TAG, "libac3enc not available on this ABI: ${e.message}")
            false
        }
    }

    external fun nativeOpen(
        inSampleRate: Int,
        inChannels: Int,
        inEncoding: Int,
        outSampleRate: Int,
        outChannels: Int,
        bitRate: Int,
    ): Long
    external fun nativeEncode(handle: Long, pcm: ByteArray, samplesPerChannel: Int): ByteArray?
    external fun nativeFlush(handle: Long)
    external fun nativeDrain(handle: Long): ByteArray?
    external fun nativeSetGains(
        handle: Long,
        frontGain: Float,
        centerGain: Float,
        surroundGain: Float,
        lfeGain: Float,
    )
    external fun nativeClose(handle: Long)

    fun computeVolumeGains(
        allDb: Float,
        allMuted: Boolean,
        frontDb: Float,
        frontMuted: Boolean,
        centerDb: Float,
        centerMuted: Boolean,
        surroundDb: Float,
        surroundMuted: Boolean,
    ): Ac3VolumeGains {
        val master = if (allMuted) 0f else 10.0.pow(allDb.coerceIn(0f, 30f) / 20.0).toFloat()
        return Ac3VolumeGains(
            front = master * (if (frontMuted) 0f else 10.0.pow(frontDb.coerceIn(-12f, 12f) / 20.0).toFloat()),
            center = master * (if (centerMuted) 0f else 10.0.pow(centerDb.coerceIn(-12f, 12f) / 20.0).toFloat()),
            surround = master * (if (surroundMuted) 0f else 10.0.pow(surroundDb.coerceIn(-12f, 12f) / 20.0).toFloat()),
            lfe = master,
        )
    }

    @Synchronized
    fun setVolumeConfig(
        allDb: Float,
        allMuted: Boolean,
        frontDb: Float,
        frontMuted: Boolean,
        centerDb: Float,
        centerMuted: Boolean,
        surroundDb: Float,
        surroundMuted: Boolean,
    ) {
        val g = computeVolumeGains(
            allDb, allMuted,
            frontDb, frontMuted,
            centerDb, centerMuted,
            surroundDb, surroundMuted,
        )
        currentGains = g
        if (activeHandle != 0L && libLoaded) {
            nativeSetGains(activeHandle, g.front, g.center, g.surround, g.lfe)
        }
    }

    @Synchronized
    fun registerActiveHandle(handle: Long) {
        activeHandle = handle
        if (handle != 0L && libLoaded) {
            val g = currentGains
            nativeSetGains(handle, g.front, g.center, g.surround, g.lfe)
        }
    }

    @Synchronized
    fun unregisterActiveHandle(handle: Long) {
        if (activeHandle == handle) {
            activeHandle = 0L
        }
    }

    /** AC3 bitrate: 640 kbps for multichannel (the AC3 5.1 ceiling), 320 kbps stereo. */
    fun bitRateFor(channels: Int): Int = if (channels > 2) 640_000 else 320_000

    /** Bytes per PCM sample for encodings supported by [Ac3TranscodeSink], or 0 if unsupported. */
    fun pcmBytesPerSample(pcmEncoding: Int): Int = when (pcmEncoding) {
        C.ENCODING_PCM_8BIT -> 1
        C.ENCODING_PCM_16BIT, C.ENCODING_PCM_16BIT_BIG_ENDIAN -> 2
        C.ENCODING_PCM_24BIT, C.ENCODING_PCM_24BIT_BIG_ENDIAN -> 3
        C.ENCODING_PCM_32BIT, C.ENCODING_PCM_32BIT_BIG_ENDIAN, C.ENCODING_PCM_FLOAT -> 4
        else -> 0
    }

    /**
     * AC-3 only allows 32 / 44.1 / 48 kHz. Prefer the native rate when valid
     * with a 48 kHz fallback; all other rates (e.g. 24/88.2/96/192 kHz)
     * resample cleanly to 48 kHz via libswresample.
     */
    fun candidateAc3SampleRates(inputSampleRate: Int): List<Int> = when (inputSampleRate) {
        32_000, 44_100 -> listOf(inputSampleRate, 48_000)
        48_000 -> listOf(48_000)
        else -> listOf(48_000)
    }
}

/**
 * IEC 61937 burst packing for one raw AC3 frame (per IEC 61937-1 and Kodi's
 * `CAEPackIEC61937::PackAC3`):
 *
 *   Pa = 0xF872, Pb = 0x4E1F  (sync words)
 *   Pc = 0x0001 | (bsmod << 8) (AC3 data type + bitstream mode from frame byte 5)
 *   Pd = frame size in BITS
 *
 * On little-endian Android, AudioTrack(ENCODING_IEC61937) expects native
 * little-endian 16-bit words throughout (header + payload). Kodi stores the
 * preamble as native uint16_t (so 0xF872 is [0x72, 0xF8] in memory) and swaps
 * each payload 16-bit word. We do the same: header little-endian, payload
 * byte-swapped from the frame's big-endian to little-endian.
 *
 * Pure function so it can be unit-tested on the JVM.
 */
fun packAc3Iec61937(frame: ByteArray): ByteArray {
    val bsmod = if (frame.size > 5) frame[5].toInt() and 0x7 else 0
    val type = 0x0001 or (bsmod shl 8)
    val bits = frame.size * 8
    val padded = frame.size + (frame.size and 1)
    val out = ByteArray(8 + padded)
    // Header as native little-endian uint16_t (matching Kodi's AESinkAUDIOTRACK)
    out[0] = 0x72.toByte() // Pa low
    out[1] = 0xF8.toByte() // Pa high
    out[2] = 0x1F.toByte() // Pb low
    out[3] = 0x4E.toByte() // Pb high
    out[4] = type.toByte()          // Pc low (LE)
    out[5] = (type shr 8).toByte()  // Pc high
    out[6] = bits.toByte()          // Pd low (LE)
    out[7] = (bits shr 8).toByte()  // Pd high
    var i = 0
    while (i + 1 < frame.size) {
        out[8 + i] = frame[i + 1]
        out[9 + i] = frame[i]
        i += 2
    }
    if (i < frame.size) {
        out[8 + i] = frame[i] // odd tail byte, next byte stays 0
    }
    return out
}
