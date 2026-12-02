package com.dreamplayer.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioTrack
import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackParameters
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import java.nio.ByteBuffer

private const val TAG = "Ac3TranscodeSink"

/**
 * Issue #70 - "Transcode audio to AC3" (Dolby Digital) for receivers that only
 * support AC3 over HDMI (the reporter's Android TV box; Kodi does the same via
 * its AEEncoderFFmpeg).
 *
 * Wraps the normal [DefaultAudioSink] ([delegate]): compressed bitstream
 * formats (AC3 passthrough) keep flowing to the delegate untouched, while PCM
 * formats are re-encoded to AC3 with the FFmpeg AC3 encoder (see [Ac3Encoder])
 * and written to an [AudioTrack] opened with [AudioFormat.ENCODING_IEC61937],
 * IEC61937-packed per [packAc3Iec61937].
 *
 * Only installed by [DreamRenderersFactory.buildAudioSink] when
 * [PlayerCodecs.transcodeAc3Active] is true, so the default path is untouched.
 */
class Ac3TranscodeSink(
    private val context: Context,
    delegate: AudioSink,
) : ForwardingAudioSink(delegate) {

    private var transcoding = false
    private var audioTrack: AudioTrack? = null
    private var encoderHandle: Long = 0
    private var useIec61937 = true
    private var pcmSampleRate = 48000
    /** Media time (us) of the first sample written, for position tracking. */
    private var startMediaTimeUs = C.TIME_UNSET
    /** Total PCM frames written, for position calculation across seeks/flushes. */
    private var writtenFrames = 0L
    /** Channels sent to the AC3 encoder (clamped to 6 max - AC3 supports 5.1, not 7.1). */
    private var pcmChannels = 2
    /** Actual input channel count from the decoder (may exceed encoder max). */
    private var inputChannels = 2
    private var volume = 1f
    private var playbackParameters = PlaybackParameters.DEFAULT
    private var skipSilence = false
    private var started = false
    private var handledEndOfStream = false
    private val pendingWrites = ArrayDeque<ByteArray>()
    private var pendingOffset = 0

    override fun supportsFormat(format: Format): Boolean {
        // When transcoding, reject unsupported compressed bitstream formats
        // (E-AC3/TrueHD/...) so Media3 decodes them to PCM first, then we
        // re-encode to AC3. AC3 and DTS delegate to the underlying sink so they
        // pass through untouched when supported by the receiver.
        if (PlayerCodecs.passthroughFormatWithTranscode(format.sampleMimeType, true)) {
            return super.supportsFormat(format)
        }
        if (format.sampleRate > 0 && format.channelCount > 0 &&
            format.sampleMimeType == MimeTypes.AUDIO_RAW
        ) return true
        // Reject other compressed formats so they decode to PCM first.
        if (format.sampleMimeType?.startsWith("audio/") == true &&
            format.sampleMimeType != MimeTypes.AUDIO_RAW) return false
        return super.supportsFormat(format)
    }

    override fun getFormatSupport(format: Format): Int {
        if (PlayerCodecs.passthroughFormatWithTranscode(format.sampleMimeType, true)) {
            return super.getFormatSupport(format)
        }
        if (format.sampleRate > 0 && format.channelCount > 0 &&
            format.sampleMimeType == MimeTypes.AUDIO_RAW
        ) {
            return AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY
        }
        if (format.sampleMimeType?.startsWith("audio/") == true &&
            format.sampleMimeType != MimeTypes.AUDIO_RAW) return AudioSink.SINK_FORMAT_UNSUPPORTED
        return super.getFormatSupport(format)
    }

    override fun configure(
        inputFormat: Format,
        outputStreamOffsetUs: Int,
        outputPcmSampleRateHint: IntArray?,
    ) {
        if (transcoding) reset()
        startMediaTimeUs = C.TIME_UNSET
        writtenFrames = 0L
        handledEndOfStream = false
        val isPcm = inputFormat.sampleMimeType == MimeTypes.AUDIO_RAW &&
            inputFormat.sampleRate > 0 && inputFormat.channelCount > 0
        if (!isPcm) {
            transcoding = false
            super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
            return
        }
        transcoding = true
        pcmSampleRate = inputFormat.sampleRate
        inputChannels = inputFormat.channelCount.coerceAtLeast(1)
        // AC3 encoder max is 5.1 (6 channels) - 7.1/8ch input must be downmixed.
        pcmChannels = inputChannels.coerceAtMost(6)
        if (!Ac3Encoder.ensureLoaded()) {
            Log.w(TAG, "ac3enc lib unavailable - falling back to delegate PCM sink")
            transcoding = false
            super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
            return
        }
        encoderHandle = Ac3Encoder.nativeOpen(
            pcmSampleRate, pcmChannels, Ac3Encoder.bitRateFor(pcmChannels),
        )
        if (encoderHandle == 0L) {
            Log.w(TAG, "AC3 encoder open failed - falling back to delegate PCM sink")
            transcoding = false
            super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
            return
        }
        // IEC 61937 transport is always a 2-channel (stereo) carrier regardless
        // of the actual channel count in the bitstream - Kodi's AESinkAUDIOTRACK
        // forces CHANNEL_OUT_STEREO for all IEC 61937 formats. Android TV
        // rejects ENCODING_IEC61937 with CHANNEL_OUT_5POINT1 or MONO.
        val channelMask = AudioFormat.CHANNEL_OUT_STEREO
        // Try IEC61937 first (devices that expose it, e.g. Android 11+ with
        // AUDIO_FORMAT_IEC61937 in audio policy). Fall back to ENCODING_AC3
        // (raw AC3 frames, Android handles IEC packing in HAL) for devices
        // like Android 9 boxes that don't expose IEC61937.
        val audioFormatIec = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_IEC61937)
            .setSampleRate(pcmSampleRate)
            .setChannelMask(channelMask)
            .build()
        val audioFormatAc3 = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_AC3)
            .setSampleRate(pcmSampleRate)
            .setChannelMask(channelMask)
            .build()
        val minBufIec = AudioTrack.getMinBufferSize(
            pcmSampleRate, channelMask, AudioFormat.ENCODING_IEC61937,
        )
        val minBufAc3 = AudioTrack.getMinBufferSize(
            pcmSampleRate, channelMask, AudioFormat.ENCODING_AC3,
        )
        // Prefer IEC61937 if the device supports it; else raw AC3.
        val useIec = minBufIec > 0
        val audioFormat = if (useIec) audioFormatIec else audioFormatAc3
        val enc = if (useIec) AudioFormat.ENCODING_IEC61937 else AudioFormat.ENCODING_AC3
        val minBuf = if (useIec) minBufIec else minBufAc3
        useIec61937 = useIec
        val bufSize = if (minBuf > 0) minBuf * 4 else 32 * 1024
        val track = try {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                        .build(),
                )
                .setAudioFormat(audioFormat)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(bufSize)
                .build()
        } catch (e: Exception) {
            // IEC61937 might fail on some devices even if getMinBufferSize
            // returned >0 - try raw AC3 as fallback.
            if (useIec) {
                Log.w(TAG, "IEC61937 AudioTrack failed (${e.message}) - trying ENCODING_AC3")
                try {
                    useIec61937 = false
                    AudioTrack.Builder()
                        .setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_MEDIA)
                                .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                                .build(),
                        )
                        .setAudioFormat(audioFormatAc3)
                        .setTransferMode(AudioTrack.MODE_STREAM)
                        .setBufferSizeInBytes(if (minBufAc3 > 0) minBufAc3 * 4 else 32 * 1024)
                        .build()
                } catch (e2: Exception) {
                    Log.w(TAG, "ENCODING_AC3 AudioTrack also unavailable (${e2.message}) - falling back to PCM sink")
                    if (encoderHandle != 0L) {
                        Ac3Encoder.nativeClose(encoderHandle)
                        encoderHandle = 0
                    }
                    transcoding = false
                    super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
                    return
                }
            } else {
                // No IEC61937-capable output on this device (e.g. a phone with no
                // HDMI) - fall back to the normal PCM sink instead of failing.
                Log.w(TAG, "AudioTrack unavailable (${e.message}) - falling back to PCM sink")
                if (encoderHandle != 0L) {
                    Ac3Encoder.nativeClose(encoderHandle)
                    encoderHandle = 0
                }
                transcoding = false
                super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
                return
            }
        }
        audioTrack = track
        audioTrack?.setVolume(volume)
        Log.i(TAG, "transcoding PCM ${pcmSampleRate}Hz ${pcmChannels}ch -> AC3 ${if (useIec) "IEC61937" else "RAW"} (enc=$enc, buf=$bufSize)")
    }

    override fun handleBuffer(
        buffer: ByteBuffer,
        presentationTimeUs: Long,
        sampleCount: Int,
    ): Boolean {
        if (!transcoding) return super.handleBuffer(buffer, presentationTimeUs, sampleCount)
        val track = audioTrack ?: return true
        // Drain queued IEC bursts non-blockingly first. Returning false when the
        // AudioTrack FIFO is full (e.g. during pre-roll before play() starts)
        // lets ExoPlayer's playback thread finish preparing and call play()
        // instead of deadlocking inside AudioTrack.write().
        if (pendingWrites.isNotEmpty() && !drainPending(track)) {
            return false
        }
        // Track media time origin for position calculation (DefaultAudioSink
        // does the same) - playbackHeadPosition resets to 0 on flush, so we
        // can't rely on it alone across seeks.
        if (startMediaTimeUs == C.TIME_UNSET) startMediaTimeUs = presentationTimeUs
        val bytes = ByteArray(buffer.remaining())
        buffer.get(bytes)
        val samplesPerChannel = bytes.size / 2 / inputChannels
        if (samplesPerChannel <= 0) return true
        writtenFrames += samplesPerChannel
        val pcmToEncode = if (inputChannels == pcmChannels) bytes else downmix(bytes, inputChannels, pcmChannels, samplesPerChannel)
        val frames = Ac3Encoder.nativeEncode(encoderHandle, pcmToEncode, samplesPerChannel)
            ?: return true
        enqueueAc3Frames(track, frames)
        return true
    }

    private fun enqueueAc3Frames(track: AudioTrack, data: ByteArray) {
        // The encoder returns concatenated raw AC3 frames; each starts with
        // the 0x0B77 syncword. Split on syncwords and queue IEC-packed bursts.
        var start = -1
        var i = 0
        while (i + 1 < data.size) {
            if (data[i] == 0x0B.toByte() && data[i + 1] == 0x77.toByte()) {
                if (start >= 0) queueAc3Frame(data, start, i)
                start = i
            }
            i++
        }
        if (start >= 0) queueAc3Frame(data, start, data.size)
        drainPending(track)
    }

    private fun queueAc3Frame(data: ByteArray, from: Int, to: Int) {
        val frame = data.copyOfRange(from, to)
        val out = if (useIec61937) {
            // IEC 61937-3 burst period for AC3 = 6144 bytes (1536 stereo
            // 16-bit samples). Kodi's CAEPackIEC61937 zero-pads every burst
            // to this size; without padding, frames are sent ~2.4x too fast
            // and the AVR loses sync.
            val packed = packAc3Iec61937(frame)
            if (packed.size < 6144) packed.copyOf(6144) else packed
        } else {
            // Raw AC3 mode: Android HAL handles IEC packing. Write raw frame.
            frame
        }
        pendingWrites.addLast(out)
    }

    private fun drainPending(track: AudioTrack): Boolean {
        while (pendingWrites.isNotEmpty()) {
            val chunk = pendingWrites.first()
            val remaining = chunk.size - pendingOffset
            val written = track.write(chunk, pendingOffset, remaining, AudioTrack.WRITE_NON_BLOCKING)
            if (written < 0) {
                Log.w(TAG, "AudioTrack.write failed: $written")
                pendingWrites.clear()
                pendingOffset = 0
                return true
            }
            if (written == 0) return false
            pendingOffset += written
            if (pendingOffset >= chunk.size) {
                pendingWrites.removeFirst()
                pendingOffset = 0
            }
        }
        return true
    }

    /// Downmixes interleaved s16 PCM from `fromChannels` to `toChannels` by
    /// taking the first `toChannels` channels of each interleaved frame.
    /// For 7.1→5.1 this keeps FL,FR,FC,LFE,SL,SR and drops the two surround-back
    /// channels (AC3 does not support 7.1).
    private fun downmix(pcm: ByteArray, fromChannels: Int, toChannels: Int, samplesPerChannel: Int): ByteArray {
        val out = ByteArray(samplesPerChannel * toChannels * 2)
        val s = ShortArray(samplesPerChannel * fromChannels)
        for (i in s.indices) {
            val b0 = pcm[i * 2].toInt() and 0xFF
            val b1 = pcm[i * 2 + 1].toInt() and 0xFF
            s[i] = (b0 or (b1 shl 8)).toShort()
        }
        var o = 0
        for (i in 0 until samplesPerChannel) {
            for (c in 0 until toChannels) {
                val v = s[i * fromChannels + c].toInt()
                out[o++] = (v and 0xFF).toByte()
                out[o++] = (v shr 8).toByte()
            }
        }
        return out
    }

    override fun play() {
        if (transcoding) {
            audioTrack?.play()
            started = true
        } else super.play()
    }

    override fun pause() {
        if (transcoding) audioTrack?.pause() else super.pause()
    }

    override fun flush() {
        if (transcoding) {
            pendingWrites.clear()
            pendingOffset = 0
            handledEndOfStream = false
            audioTrack?.flush()
            if (encoderHandle != 0L) Ac3Encoder.nativeFlush(encoderHandle)
            // Reset position tracking on flush (seek resets the audio clock)
            startMediaTimeUs = C.TIME_UNSET
            writtenFrames = 0
        } else super.flush()
    }

    override fun reset() {
        if (transcoding) {
            pendingWrites.clear()
            pendingOffset = 0
            handledEndOfStream = false
            audioTrack?.flush()
            audioTrack?.release()
            audioTrack = null
            if (encoderHandle != 0L) {
                Ac3Encoder.nativeClose(encoderHandle)
                encoderHandle = 0
            }
            started = false
        } else super.reset()
    }

    override fun release() {
        if (transcoding) {
            reset()
        }
        super.release()
    }

    override fun handleDiscontinuity() {
        if (!transcoding) { super.handleDiscontinuity(); return }
        // Flush partial encoder frame, split on syncwords, enqueue each frame.
        if (encoderHandle != 0L) {
            val tail = Ac3Encoder.nativeFlush(encoderHandle)
            val track = audioTrack
            if (tail != null && track != null) enqueueAc3Frames(track, tail)
        }
    }

    override fun getCurrentPositionUs(sourceEnded: Boolean): Long {
        if (!transcoding) return super.getCurrentPositionUs(sourceEnded)
        if (!started) return startMediaTimeUs
        // Use writtenFrames * sampleRate as the position - playbackHeadPosition
        // resets to 0 on flush/seek, which breaks A/V sync. This tracks total
        // frames written since configure, adjusted by the media-time origin.
        if (pcmSampleRate <= 0) return C.TIME_UNSET
        val posUs = writtenFrames * 1_000_000L / pcmSampleRate
        return if (startMediaTimeUs != C.TIME_UNSET) startMediaTimeUs + posUs else posUs
    }

    override fun isEnded(): Boolean {
        if (!transcoding) return super.isEnded()
        return handledEndOfStream && pendingWrites.isEmpty()
    }

    override fun hasPendingData(): Boolean {
        if (!transcoding) return super.hasPendingData()
        val track = audioTrack ?: return pendingWrites.isNotEmpty()
        if (pendingWrites.isNotEmpty()) drainPending(track)
        return pendingWrites.isNotEmpty()
    }

    override fun playToEndOfStream() {
        if (!transcoding) {
            super.playToEndOfStream()
            return
        }
        handledEndOfStream = true
        val track = audioTrack
        if (encoderHandle != 0L && track != null) {
            val tail = Ac3Encoder.nativeFlush(encoderHandle)
            if (tail != null) enqueueAc3Frames(track, tail)
        }
        track?.play()
        started = true
    }

    override fun setVolume(volume: Float) {
        this.volume = volume
        if (transcoding) audioTrack?.setVolume(volume) else super.setVolume(volume)
    }

    override fun setPlaybackParameters(playbackParameters: PlaybackParameters) {
        this.playbackParameters = playbackParameters
        // Speed/pitch on an IEC bitstream output is not supported - AC3 frames
        // are fixed-rate. Accepted and ignored; Media3 still tracks the value.
        if (!transcoding) super.setPlaybackParameters(playbackParameters)
    }

    override fun getPlaybackParameters(): PlaybackParameters =
        if (transcoding) playbackParameters else super.getPlaybackParameters()

    override fun setSkipSilenceEnabled(skipSilenceEnabled: Boolean) {
        skipSilence = skipSilenceEnabled
        if (!transcoding) super.setSkipSilenceEnabled(skipSilenceEnabled)
    }

    override fun getSkipSilenceEnabled(): Boolean =
        if (transcoding) skipSilence else super.getSkipSilenceEnabled()

    override fun getAudioTrackBufferSizeUs(): Long {
        if (!transcoding) return super.getAudioTrackBufferSizeUs()
        val track = audioTrack ?: return C.TIME_UNSET
        val size = track.bufferSizeInFrames
        return if (pcmSampleRate > 0) size * 1_000_000L / pcmSampleRate else C.TIME_UNSET
    }

    override fun enableTunnelingV21() {
        if (!transcoding) super.enableTunnelingV21()
    }

    override fun disableTunneling() {
        if (!transcoding) super.disableTunneling()
    }
}
