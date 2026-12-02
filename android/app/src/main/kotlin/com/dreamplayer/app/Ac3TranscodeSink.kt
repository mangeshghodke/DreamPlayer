package com.dreamplayer.app

import android.content.Context
import android.media.AudioAttributes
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
 * support AC3 over HDMI.
 *
 * Wraps the normal [DefaultAudioSink] ([delegate]): AC3/DTS bitstreams pass
 * through untouched, while decoded PCM / raw LPCM inputs (8/16/24/32-bit LE/BE
 * or Float32, any sample rate, 1..8+ channels) are converted/resampled/downmixed
 * by libswresample + ac3_fixed in [Ac3Encoder] and written to an [AudioTrack]
 * opened with [AudioFormat.ENCODING_AC3] (preferred) or [AudioFormat.ENCODING_IEC61937].
 */
class Ac3TranscodeSink(
    private val context: Context,
    delegate: AudioSink,
) : ForwardingAudioSink(delegate) {

    private var transcoding = false
    private var audioTrack: AudioTrack? = null
    private var encoderHandle: Long = 0
    private var useIec61937 = true
    private var inputSampleRate = 48000
    private var pcmSampleRate = 48000
    private var inputBytesPerSample = 2
    /** Media time (us) of the first sample written, for position tracking. */
    private var startMediaTimeUs = C.TIME_UNSET
    /** Total input PCM frames written, for position calculation across seeks/resampling. */
    private var writtenFrames = 0L
    /** Channels sent to the AC3 encoder (clamped to 6 max - AC3 supports 5.1, not 7.1). */
    private var pcmChannels = 2
    /** Actual input channel count from the decoder/demuxer. */
    private var inputChannels = 2
    private var volume = 1f
    private var playbackParameters = PlaybackParameters.DEFAULT
    private var skipSilence = false
    private var started = false
    private var handledEndOfStream = false
    private val pendingWrites = ArrayDeque<ByteArray>()
    private var pendingOffset = 0

    private fun isSupportedPcm(format: Format): Boolean =
        format.sampleRate > 0 &&
            format.channelCount > 0 &&
            format.sampleMimeType == MimeTypes.AUDIO_RAW &&
            Ac3Encoder.pcmBytesPerSample(format.pcmEncoding) > 0

    override fun supportsFormat(format: Format): Boolean {
        val passthrough = PlayerCodecs.passthroughFormatWithTranscode(
            format.sampleMimeType,
            transcodeActive = true,
            transcodeAllFormats = PlayerCodecs.transcodeAllFormatsActive(context),
        )
        if (passthrough) {
            return super.supportsFormat(format)
        }
        if (isSupportedPcm(format)) return true
        if (format.sampleMimeType?.startsWith("audio/") == true) return false
        return super.supportsFormat(format)
    }

    override fun getFormatSupport(format: Format): Int {
        val passthrough = PlayerCodecs.passthroughFormatWithTranscode(
            format.sampleMimeType,
            transcodeActive = true,
            transcodeAllFormats = PlayerCodecs.transcodeAllFormatsActive(context),
        )
        if (passthrough) {
            return super.getFormatSupport(format)
        }
        if (isSupportedPcm(format)) {
            // Prefer PCM16 directly so FfmpegAudioRenderer avoids extra float conversions,
            // while still accepting 24/32-bit LPCM (e.g. Blu-ray MKVs) and PCM_FLOAT.
            return if (format.pcmEncoding == C.ENCODING_PCM_16BIT) {
                AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY
            } else {
                AudioSink.SINK_FORMAT_SUPPORTED_WITH_TRANSCODING
            }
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
        val bps = Ac3Encoder.pcmBytesPerSample(inputFormat.pcmEncoding)
        if (!isSupportedPcm(inputFormat) || bps <= 0) {
            transcoding = false
            super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
            return
        }
        if (!Ac3Encoder.ensureLoaded()) {
            Log.w(TAG, "ac3enc lib unavailable - falling back to delegate PCM sink")
            transcoding = false
            super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
            return
        }

        inputSampleRate = inputFormat.sampleRate
        inputChannels = inputFormat.channelCount.coerceAtLeast(1)
        inputBytesPerSample = bps
        pcmChannels = inputChannels.coerceAtMost(6)

        val channelMask = AudioFormat.CHANNEL_OUT_STEREO
        val encodingCandidates = listOf(
            AudioFormat.ENCODING_AC3 to false,
            AudioFormat.ENCODING_IEC61937 to true,
        )
        val rateCandidates = Ac3Encoder.candidateAc3SampleRates(inputSampleRate)

        var track: AudioTrack? = null
        var selectedEnc = AudioFormat.ENCODING_AC3
        var selectedIec = false
        var selectedRate = 48_000
        var selectedBufSize = 32 * 1024

        outer@ for ((enc, isIec) in encodingCandidates) {
            for (rate in rateCandidates) {
                val minBuf = AudioTrack.getMinBufferSize(rate, channelMask, enc)
                if (minBuf <= 0) continue
                val bufSize = maxOf(minBuf * 4, 32 * 1024)
                val audioFormat = AudioFormat.Builder()
                    .setEncoding(enc)
                    .setSampleRate(rate)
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
                    selectedRate = rate
                    selectedBufSize = bufSize
                    break@outer
                } catch (e: Exception) {
                    Log.w(TAG, "AC3 AudioTrack failed for enc=$enc rate=$rate (${e.message})")
                }
            }
        }
        if (track == null) {
            Log.w(TAG, "AC3 AudioTrack unavailable - falling back to PCM sink")
            transcoding = false
            super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
            return
        }

        val handle = Ac3Encoder.nativeOpen(
            inSampleRate = inputSampleRate,
            inChannels = inputChannels,
            inEncoding = inputFormat.pcmEncoding,
            outSampleRate = selectedRate,
            outChannels = pcmChannels,
            bitRate = Ac3Encoder.bitRateFor(pcmChannels),
        )
        if (handle == 0L) {
            Log.w(TAG, "AC3 encoder open failed - falling back to delegate PCM sink")
            track.release()
            transcoding = false
            super.configure(inputFormat, outputStreamOffsetUs, outputPcmSampleRateHint)
            return
        }

        transcoding = true
        encoderHandle = handle
        Ac3Encoder.registerActiveHandle(handle)
        pcmSampleRate = selectedRate
        useIec61937 = selectedIec
        audioTrack = track
        audioTrack?.setVolume(volume)
        Log.i(
            TAG,
            "transcoding PCM ${inputSampleRate}Hz/${inputChannels}ch/enc=${inputFormat.pcmEncoding} -> " +
                "AC3 ${pcmSampleRate}Hz/${pcmChannels}ch ${if (selectedIec) "IEC61937" else "RAW"} " +
                "(enc=$selectedEnc, buf=$selectedBufSize)",
        )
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
        if (pendingWrites.isNotEmpty() && !drainPending(track)) {
            return false
        }
        val remaining = buffer.remaining()
        val bytesPerFrame = inputBytesPerSample * inputChannels
        if (remaining <= 0 || bytesPerFrame <= 0) return true
        val usableBytes = (remaining / bytesPerFrame) * bytesPerFrame
        if (usableBytes <= 0) return true

        if (startMediaTimeUs == C.TIME_UNSET) startMediaTimeUs = presentationTimeUs
        val bytes = ByteArray(usableBytes)
        buffer.get(bytes)
        val samplesPerChannel = usableBytes / bytesPerFrame
        writtenFrames += samplesPerChannel
        val frames = Ac3Encoder.nativeEncode(encoderHandle, bytes, samplesPerChannel)
            ?: return true
        enqueueAc3Frames(track, frames)
        return true
    }

    private fun enqueueAc3Frames(track: AudioTrack, data: ByteArray) {
        if (!useIec61937) {
            pendingWrites.addLast(data)
            drainPending(track)
            return
        }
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
            val packed = packAc3Iec61937(frame)
            if (packed.size < 6144) packed.copyOf(6144) else packed
        } else {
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
                if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                    track.pause()
                }
                track.flush()
            }
            if (encoderHandle != 0L) Ac3Encoder.nativeFlush(encoderHandle)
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
                Ac3Encoder.unregisterActiveHandle(encoderHandle)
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
        if (encoderHandle != 0L) {
            val tail = Ac3Encoder.nativeDrain(encoderHandle)
            val track = audioTrack
            if (tail != null && track != null) enqueueAc3Frames(track, tail)
        }
    }

    override fun getCurrentPositionUs(sourceEnded: Boolean): Long {
        if (!transcoding) return super.getCurrentPositionUs(sourceEnded)
        if (!started) return startMediaTimeUs
        if (inputSampleRate <= 0) return C.TIME_UNSET
        val posUs = writtenFrames * 1_000_000L / inputSampleRate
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
