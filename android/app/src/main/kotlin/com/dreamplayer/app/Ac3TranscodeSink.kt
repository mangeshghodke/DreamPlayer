package com.dreamplayer.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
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
    private val trackLock = Any()
    private val mainHandler by lazy {
        Looper.getMainLooper()?.let { Handler(it) }
    }
    private val idleReleaseRunnable = Runnable { onIdleReleaseTimeout() }
    private var audioTrack: AudioTrack? = null
    private var encoderHandle: Long = 0
    private var selectedEncoding = AudioFormat.ENCODING_AC3
    private var selectedBufferSize = 32 * 1024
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
    private var paused = false
    private var handledEndOfStream = false
    private var eosDrainRetries = 0
    private val pendingWrites = ArrayDeque<ByteArray>()
    private var pendingOffset = 0
    /** Consecutive handleBuffer callbacks the AudioTrack failed to drain. */
    private var failStreak = 0
    /** Playback head as of the last failed drain - the liveness signal. */
    private var lastHeadPosition = 0
    /** Wall-clock ms at which the current (frozen) fail streak began. */
    private var failStreakStartedAt = 0L
    /** Configure args retained so a mid-stream fallback can re-arm the delegate. */
    private var lastInputFormat: Format? = null
    /** handleBuffer call counter for first-calls diagnostics. */
    private var bufferCalls = 0
    private var lastOutputStreamOffsetUs = 0
    private var lastOutputPcmSampleRateHint: IntArray? = null

    companion object {
        /** Failed drains before a FROZEN head is treated as a dead track. */
        private const val AUDIO_DEADLOCK_FAILURES = 60
        /** Minimum frozen wall time before giving up on the AC3 track. */
        private const val AUDIO_DEADLOCK_MIN_MS = 5000L
        /** Grace period after pause() before releasing the AC-3 AudioTrack so the AVR drops AC-3. */
        internal const val PAUSE_RELEASE_DELAY_MS = 2_000L
        /** Poll interval while draining queued AC-3 frames after EOS. */
        private const val EOS_RETRY_DELAY_MS = 100L
        /** Max EOS drain polls (~3 s) before releasing even if the HAL stalls. */
        private const val EOS_MAX_DRAIN_RETRIES = 30

        internal fun computeEosReleaseDelayMs(
            bufferSizeBytes: Int,
            sampleRate: Int,
            channels: Int,
            useIec61937: Boolean,
        ): Long {
            if (bufferSizeBytes <= 0 || sampleRate <= 0) return 1_500L
            val bytesPerSec = if (useIec61937) {
                sampleRate.toLong() * 4L
            } else {
                Ac3Encoder.bitRateFor(channels).toLong() / 8L
            }
            if (bytesPerSec <= 0L) return 1_500L
            val bufferedMs = (bufferSizeBytes.toLong() * 1_000L) / bytesPerSec
            return maxOf(bufferedMs + 500L, 1_500L).coerceAtMost(4_000L)
        }
    }

    private fun cancelIdleReleaseLocked() {
        mainHandler?.removeCallbacks(idleReleaseRunnable)
    }

    private fun scheduleIdleReleaseLocked(delayMs: Long) {
        val handler = mainHandler ?: return
        handler.removeCallbacks(idleReleaseRunnable)
        handler.postDelayed(idleReleaseRunnable, delayMs)
    }

    private fun createAudioTrack(enc: Int, rate: Int, bufSize: Int): AudioTrack {
        val audioFormat = AudioFormat.Builder()
            .setEncoding(enc)
            .setSampleRate(rate)
            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
            .build()
        return AudioTrack.Builder()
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
    }

    private fun reopenAudioTrackLocked(): AudioTrack? {
        if (!transcoding) return null
        return try {
            val track = createAudioTrack(selectedEncoding, pcmSampleRate, selectedBufferSize)
            track.setVolume(volume)
            audioTrack = track
            failStreak = 0
            lastHeadPosition = 0
            failStreakStartedAt = 0
            Log.i(
                TAG,
                "reopened AC3 AudioTrack (enc=$selectedEncoding, rate=$pcmSampleRate, buf=$selectedBufferSize)",
            )
            track
        } catch (e: Exception) {
            Log.w(TAG, "failed to reopen AC3 AudioTrack: ${e.message}")
            null
        }
    }

    private fun releaseAudioTrackLocked(flushEncoder: Boolean) {
        val track = audioTrack
        audioTrack = null
        started = false
        failStreak = 0
        lastHeadPosition = 0
        failStreakStartedAt = 0
        pendingWrites.clear()
        pendingOffset = 0
        if (flushEncoder && encoderHandle != 0L) {
            Ac3Encoder.nativeFlush(encoderHandle)
        }
        track?.let {
            try {
                if (it.playState == AudioTrack.PLAYSTATE_PLAYING) {
                    it.pause()
                }
                it.flush()
                it.release()
            } catch (e: Exception) {
                Log.w(TAG, "error releasing idle AC3 track: ${e.message}")
            }
        }
    }

    private fun onIdleReleaseTimeout() {
        synchronized(trackLock) {
            if (!transcoding) return
            if (paused) {
                Log.i(TAG, "releasing idle AC3 AudioTrack after pause timeout")
                releaseAudioTrackLocked(flushEncoder = true)
            } else if (handledEndOfStream) {
                val track = audioTrack ?: return
                if (pendingWrites.isNotEmpty() && !drainPending(track)) {
                    if (eosDrainRetries < EOS_MAX_DRAIN_RETRIES) {
                        eosDrainRetries++
                        scheduleIdleReleaseLocked(EOS_RETRY_DELAY_MS)
                        return
                    }
                    Log.w(TAG, "EOS drain timed out after $eosDrainRetries retries - releasing AC3 AudioTrack")
                }
                eosDrainRetries = 0
                Log.i(TAG, "releasing AC3 AudioTrack after EOS drain")
                releaseAudioTrackLocked(flushEncoder = false)
            }
        }
    }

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
        if (!isSupportedPcm(inputFormat)) {
            android.util.Log.i(
                TAG,
                "configure: delegating (not PCM): ${inputFormat.sampleMimeType} " +
                    "${inputFormat.sampleRate}Hz/${inputFormat.channelCount}ch enc=${inputFormat.pcmEncoding}",
            )
        }
        if (transcoding) reset()
        synchronized(trackLock) {
            cancelIdleReleaseLocked()
            paused = false
            startMediaTimeUs = C.TIME_UNSET
            writtenFrames = 0L
            handledEndOfStream = false
            eosDrainRetries = 0
            failStreak = 0
            lastHeadPosition = 0
            failStreakStartedAt = 0
            pendingWrites.clear()
            pendingOffset = 0
            lastInputFormat = inputFormat
            lastOutputStreamOffsetUs = outputStreamOffsetUs
            lastOutputPcmSampleRateHint = outputPcmSampleRateHint
        }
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
                try {
                    track = createAudioTrack(enc, rate, bufSize)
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

        synchronized(trackLock) {
            transcoding = true
            encoderHandle = handle
            Ac3Encoder.registerActiveHandle(handle)
            selectedEncoding = selectedEnc
            selectedBufferSize = selectedBufSize
            pcmSampleRate = selectedRate
            useIec61937 = selectedIec
            audioTrack = track
            audioTrack?.setVolume(volume)
        }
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
        var shouldFallback = false
        val consumed = synchronized(trackLock) {
            if (!transcoding) return@synchronized true
            if (paused) {
                // Media3 may still retry handleBuffer() right after pause() (unconsumed
                // backpressure buffer or seek-while-paused preroll). Hold the buffer without
                // restarting AudioTrack or resetting the pause-release timer.
                return@synchronized false
            }
            if (handledEndOfStream) {
                handledEndOfStream = false
                eosDrainRetries = 0
            }
            cancelIdleReleaseLocked()
            val track = audioTrack ?: reopenAudioTrackLocked() ?: return@synchronized true
            bufferCalls++
            if (bufferCalls <= 10 || bufferCalls % 500 == 0) {
                Log.i(
                    TAG,
                    "handleBuffer#$bufferCalls rem=${buffer.remaining()} pos=$presentationTimeUs " +
                        "playState=${track.playState} started=$started pending=${pendingWrites.size}",
                )
            }
            // Self-start the track: Media3 only calls play() after the renderer
            // enters STATE_STARTED, which happens AFTER readiness - if configure()
            // ran after that first play() call (or play() did not happen at all
            // because the player was still buffering), `started` stayed false and
            // the track never drained, which deadlocked the whole player
            // (audio renderer never ready -> stuck in BUFFERING with video frames
            // already in the SurfaceView).
            if (track.playState != AudioTrack.PLAYSTATE_PLAYING) {
                track.play()
                started = true
            }
            if (pendingWrites.isNotEmpty() && !drainPending(track)) {
                shouldFallback = checkAudioDeadlockLocked(presentationTimeUs)
                return@synchronized false
            }
            val remaining = buffer.remaining()
            val bytesPerFrame = inputBytesPerSample * inputChannels
            if (remaining <= 0 || bytesPerFrame <= 0) return@synchronized true
            val usableBytes = (remaining / bytesPerFrame) * bytesPerFrame
            if (usableBytes <= 0) return@synchronized true

            if (startMediaTimeUs == C.TIME_UNSET) startMediaTimeUs = presentationTimeUs
            val bytes = ByteArray(usableBytes)
            buffer.get(bytes)
            val samplesPerChannel = usableBytes / bytesPerFrame
            writtenFrames += samplesPerChannel
            val frames = Ac3Encoder.nativeEncode(encoderHandle, bytes, samplesPerChannel)
                ?: return@synchronized true
            enqueueAc3Frames(track, frames)
            // Track/encoder are healthy: reset the deadlock watchdog.
            failStreak = 0
            lastHeadPosition = 0
            failStreakStartedAt = 0
            true
        }
        if (shouldFallback) {
            fallbackToPcm()
        }
        return consumed
    }

    /**
     * Safety net: if the AC3 AudioTrack REALLY stops draining (some TV HALs
     * accept an ENCODING_AC3 track that never consumes - or the AVR rejects the
     * bitstream), pending writes grow and the audio renderer retries the same
     * buffer forever, freezing the whole player in BUFFERING. After a bounded
     * number of failed drains, drop to the normal PCM delegate so playback
     * always continues.
     *
     * Liveness is PROVEN, not assumed (regression 2026-12-09, the contributor's
     * Amlogic box): a failed drain only means the track's buffer is full, and
     * that is NORMAL start-up backpressure on any box where Media3's decoder
     * fills faster than the bitstream plays - a healthy track's
     * playbackHeadPosition advances while its queue is full. The old code
     * counted those as a deadlock and downgraded a working transcode to PCM.
     * Now: an advancing head resets the streak, and only a FROZEN head for
     * both a streak AND a minimum wall time can give up.
     */
    private fun checkAudioDeadlockLocked(presentationTimeUs: Long): Boolean {
        val track = audioTrack
        val head = track?.playbackHeadPosition ?: 0
        if (head != lastHeadPosition) {
            // Consuming audio - the queue is merely full because the decoder
            // ran ahead of the bitstream. Not a deadlock.
            lastHeadPosition = head
            failStreak = 0
            failStreakStartedAt = 0
            return false
        }
        lastHeadPosition = head
        failStreak++
        if (failStreak == 1) failStreakStartedAt = android.os.SystemClock.elapsedRealtime()
        val pendingBytes = pendingWrites.sumOf { it.size.toLong() }
        val frozenFor = android.os.SystemClock.elapsedRealtime() - failStreakStartedAt
        if (failStreak == 1 || failStreak == 20 || failStreak == AUDIO_DEADLOCK_FAILURES) {
            Log.w(
                TAG,
                "AC3 track not draining: pending=${pendingBytes}B failStreak=$failStreak " +
                    "head=$head frozenFor=${frozenFor}ms playState=${track?.playState} " +
                    "pos=$presentationTimeUs",
            )
        }
        if (failStreak >= AUDIO_DEADLOCK_FAILURES && frozenFor >= AUDIO_DEADLOCK_MIN_MS) {
            Log.e(
                TAG,
                "AC3 track appears dead (head frozen for ${frozenFor}ms over " +
                    "$failStreak failed drains) - falling back to the PCM delegate sink",
            )
            return true
        }
        return false
    }

    private fun fallbackToPcm() {
        val formatToReconfigure = synchronized(trackLock) {
            cancelIdleReleaseLocked()
            val track = audioTrack
            pendingWrites.clear()
            pendingOffset = 0
            audioTrack = null
            started = false
            paused = false
            transcoding = false
            failStreak = 0
            lastHeadPosition = 0
            failStreakStartedAt = 0
            try {
                if (encoderHandle != 0L) {
                    Ac3Encoder.unregisterActiveHandle(encoderHandle)
                    Ac3Encoder.nativeClose(encoderHandle)
                    encoderHandle = 0
                }
                track?.let {
                    if (it.playState == AudioTrack.PLAYSTATE_PLAYING) it.pause()
                    it.flush()
                    it.release()
                }
            } catch (e: Exception) {
                Log.w(TAG, "error releasing dead AC3 track: ${e.message}")
            }
            Triple(lastInputFormat, lastOutputStreamOffsetUs, lastOutputPcmSampleRateHint)
        }
        formatToReconfigure.first?.let { format ->
            try {
                super.configure(
                    format,
                    formatToReconfigure.second,
                    formatToReconfigure.third,
                )
            } catch (e: Exception) {
                Log.e(TAG, "PCM delegate configure failed too: ${e.message}")
            }
        }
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
            synchronized(trackLock) {
                if (!transcoding) return@synchronized
                paused = false
                cancelIdleReleaseLocked()
                val track = audioTrack ?: reopenAudioTrackLocked()
                track?.play()
                started = track != null
                Log.i(TAG, "play() -> track started, playState=${track?.playState}")
            }
        } else super.play()
    }

    override fun pause() {
        if (transcoding) {
            synchronized(trackLock) {
                if (!transcoding) return@synchronized
                val wasPaused = paused
                paused = true
                started = false
                audioTrack?.let { track ->
                    if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                        track.pause()
                    }
                    if (!wasPaused) {
                        scheduleIdleReleaseLocked(PAUSE_RELEASE_DELAY_MS)
                    }
                }
            }
        } else super.pause()
    }

    override fun flush() {
        if (transcoding) {
            synchronized(trackLock) {
                if (!transcoding) return@synchronized
                cancelIdleReleaseLocked()
                pendingWrites.clear()
                pendingOffset = 0
                handledEndOfStream = false
                eosDrainRetries = 0
                failStreak = 0
                lastHeadPosition = 0
                failStreakStartedAt = 0
                audioTrack?.let { track ->
                    if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                        track.pause()
                    }
                    track.flush()
                }
                if (encoderHandle != 0L) Ac3Encoder.nativeFlush(encoderHandle)
                startMediaTimeUs = C.TIME_UNSET
                writtenFrames = 0
            }
        } else super.flush()
    }

    override fun reset() {
        if (transcoding) {
            synchronized(trackLock) {
                cancelIdleReleaseLocked()
                pendingWrites.clear()
                pendingOffset = 0
                handledEndOfStream = false
                eosDrainRetries = 0
                failStreak = 0
                lastHeadPosition = 0
                failStreakStartedAt = 0
                paused = false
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
                transcoding = false
            }
        } else super.reset()
    }

    override fun release() {
        if (transcoding) {
            reset()
        } else {
            synchronized(trackLock) { cancelIdleReleaseLocked() }
        }
        super.release()
    }

    override fun handleDiscontinuity() {
        if (!transcoding) { super.handleDiscontinuity(); return }
        synchronized(trackLock) {
            if (!transcoding) return@synchronized
            if (encoderHandle != 0L) {
                val tail = Ac3Encoder.nativeDrain(encoderHandle)
                val track = audioTrack
                if (tail != null && track != null) enqueueAc3Frames(track, tail)
            }
            failStreak = 0
            lastHeadPosition = 0
            failStreakStartedAt = 0
        }
    }

    override fun getCurrentPositionUs(sourceEnded: Boolean): Long {
        if (!transcoding) return super.getCurrentPositionUs(sourceEnded)
        if (inputSampleRate <= 0) return C.TIME_UNSET
        // The media clock must keep advancing from the first written frame,
        // even before play() reached us - DefaultAudioSink does the same and
        // Media3 refuses to leave BUFFERING while the audio clock is frozen.
        val posUs = writtenFrames * 1_000_000L / inputSampleRate
        return if (startMediaTimeUs != C.TIME_UNSET) startMediaTimeUs + posUs else posUs
    }

    private fun drainPendingAtEosLocked() {
        if (!handledEndOfStream || pendingWrites.isEmpty()) return
        val track = audioTrack ?: return
        if (drainPending(track) && pendingWrites.isEmpty()) {
            scheduleIdleReleaseLocked(
                computeEosReleaseDelayMs(selectedBufferSize, pcmSampleRate, pcmChannels, useIec61937),
            )
        }
    }

    override fun isEnded(): Boolean {
        if (!transcoding) return super.isEnded()
        return synchronized(trackLock) {
            drainPendingAtEosLocked()
            handledEndOfStream && pendingWrites.isEmpty()
        }
    }

    override fun hasPendingData(): Boolean {
        if (!transcoding) return super.hasPendingData()
        return synchronized(trackLock) {
            if (handledEndOfStream) {
                drainPendingAtEosLocked()
                // Draining the tail after EOS: ready until the AC3 queue empties.
                pendingWrites.isNotEmpty()
            } else {
                // During playback there is always audio in flight (written, not yet
                // played) once we have consumed any buffer - this mirrors
                // DefaultAudioSink.hasDataToPlay and is what keeps MediaCodecAudioRenderer
                // "ready" so the player can leave BUFFERING and advance the clock.
                writtenFrames > 0
            }
        }
    }

    override fun playToEndOfStream() {
        if (!transcoding) {
            super.playToEndOfStream()
            return
        }
        synchronized(trackLock) {
            if (!transcoding) return@synchronized
            handledEndOfStream = true
            eosDrainRetries = 0
            val track = audioTrack
            if (encoderHandle != 0L && track != null) {
                val tail = Ac3Encoder.nativeDrain(encoderHandle)
                if (tail != null) enqueueAc3Frames(track, tail)
            }
            if (track != null) {
                if (!paused && track.playState != AudioTrack.PLAYSTATE_PLAYING) {
                    track.play()
                }
                started = !paused
                if (pendingWrites.isNotEmpty()) {
                    drainPending(track)
                }
                val delayMs = if (paused) {
                    PAUSE_RELEASE_DELAY_MS
                } else if (pendingWrites.isEmpty()) {
                    computeEosReleaseDelayMs(selectedBufferSize, pcmSampleRate, pcmChannels, useIec61937)
                } else {
                    EOS_RETRY_DELAY_MS
                }
                scheduleIdleReleaseLocked(delayMs)
            }
        }
    }

    override fun setVolume(volume: Float) {
        this.volume = volume
        if (transcoding) {
            synchronized(trackLock) { audioTrack?.setVolume(volume) }
        } else super.setVolume(volume)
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
