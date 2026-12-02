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

    private fun isSupportedPcm16(format: Format): Boolean =
        format.sampleRate > 0 &&
            format.channelCount > 0 &&
            format.sampleMimeType == MimeTypes.AUDIO_RAW &&
            format.pcmEncoding == C.ENCODING_PCM_16BIT

    override fun supportsFormat(format: Format): Boolean {
        // When transcoding, reject unsupported compressed bitstream formats
        // (E-AC3/TrueHD/...) so Media3 decodes them to PCM16 first, then we
        // re-encode to AC3. Reject non-PCM16 raw formats (e.g. PCM_FLOAT from
        // FfmpegAudioRenderer) so Media3 keeps output at 16-bit integer PCM.
        if (PlayerCodecs.passthroughFormatWithTranscode(format.sampleMimeType, true)) {
            return super.supportsFormat(format)
        }
        if (isSupportedPcm16(format)) return true
        // Reject float/24/32-bit PCM and other compressed formats so Media3
        // outputs PCM16 instead.
        if (format.sampleMimeType?.startsWith("audio/") == true) return false
        return super.supportsFormat(format)
    }

    override fun getFormatSupport(format: Format): Int {
        if (PlayerCodecs.passthroughFormatWithTranscode(format.sampleMimeType, true)) {
            return super.getFormatSupport(format)
        }
        if (isSupportedPcm16(format)) {
            return AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY
        }
        if (format.sampleMimeType?.startsWith("audio/") == true) {
            return AudioSink.SINK_FORMAT_UNSUPPORTED
        }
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
        if (!isSupportedPcm16(inputFormat)) {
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
        // Prefer ENCODING_AC3 (raw AC3 frames packed by Android HAL/AudioFlinger,
        // matching Kodi's "AudioTrack (RAW)|Android IEC packer" which works on
        // Amlogic Android 11 and HiSilicon Android 9). Fall back to
        // ENCODING_IEC61937 only if ENCODING_AC3 is unavailable.
        val channelMask = AudioFormat.CHANNEL_OUT_STEREO
        val candidates = listOf(
            AudioFormat.ENCODING_AC3 to false,
            AudioFormat.ENCODING_IEC61937 to true,
        )
        var track: AudioTrack? = null
        var selectedEnc = AudioFormat.ENCODING_AC3
        var selectedIec = false
        var selectedBufSize = 32 * 1024
        for ((enc, isIec) in candidates) {
            val minBuf = AudioTrack.getMinBufferSize(pcmSampleRate, channelMask, enc)
            if (minBuf <= 0) continue
            val bufSize = maxOf(minBuf * 4, 32 * 1024)
            val audioFormat = AudioFormat.Builder()
                .setEncoding(enc)
                .setSampleRate(pcmSampleRate)
                .setChannelMask(channelMask)
                .build()
            try {
                track = AudioTrack.Builder()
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
                selectedEnc = enc
                selectedIec = isIec
                selectedBufSize = bufSize
                break
            } catch (e: Exception) {
                Log.w(TAG, "AC3 AudioTrack failed for enc=$enc (${e.message})")
            }
        }
        if (track == null) {
            Log.w(TAG, "AC3 AudioTrack unavailable - falling back to PCM sink")
            if (encoderHandle != 0L) {
                Ac3Encoder.nativeClose(encoderHandle)
                encoderHandle = 0
            }
            transcoding = false
            super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
            return
        }
        useIec61937 = selectedIec
        audioTrack = track
        audioTrack?.setVolume(volume)
        Log.i(TAG, "transcoding PCM ${pcmSampleRate}Hz ${pcmChannels}ch enc=${inputFormat.pcmEncoding} -> AC3 ${if (selectedIec) "IEC61937" else "RAW"} (enc=$selectedEnc, buf=$selectedBufSize)")
    }

    override fun handleBuffer(
        buffer: ByteBuffer,
        presentationTimeUs: Long,
        sampleCount: Int,
    ): Boolean {
        if (!transcoding) return super.handleBuffer(buffer, presentationTimeUs, sampleCount)
        val track = audioTrack ?: return true
        if (started && track.playState != AudioTrack.PLAYSTATE_PLAYING) {
            track.play()
        }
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
        if (!useIec61937) {
            // Raw AC3 mode: pass encoder packet bytes directly without scanning
            // for 0x0B77 inside compressed payloads.
            pendingWrites.addLast(data)
            drainPending(track)
            return
        }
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
        if (transcoding) {
            started = false
            audioTrack?.pause()
        } else super.pause()
    }

    override fun flush() {
        if (transcoding) {
            pendingWrites.clear()
            pendingOffset = 0
            handledEndOfStream = false
            audioTrack?.let { track ->
                // Android AudioTrack.flush() is a no-op while PLAYSTATE_PLAYING.
                if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                    track.pause()
                }
                track.flush()
            }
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
            audioTrack?.let { track ->
                if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                    track.pause()
                }
                track.flush()
                track.release()
            }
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
        // Drain partial encoder frame cleanly without leaving codec in EOF.
        if (encoderHandle != 0L) {
            val tail = Ac3Encoder.nativeDrain(encoderHandle)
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
            val tail = Ac3Encoder.nativeDrain(encoderHandle)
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
