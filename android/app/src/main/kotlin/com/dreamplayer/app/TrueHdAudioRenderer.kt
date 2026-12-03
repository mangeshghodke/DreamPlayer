package com.dreamplayer.app

import android.content.Context
import android.os.Handler
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.Util
import androidx.media3.decoder.CryptoConfig
import androidx.media3.decoder.DecoderException
import androidx.media3.decoder.DecoderInputBuffer
import androidx.media3.decoder.SimpleDecoder
import androidx.media3.decoder.SimpleDecoderOutputBuffer
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DecoderAudioRenderer

internal object TrueHdNative {
    external fun nativeOpen(outPcmEncoding: Int, initialSampleRate: Int, initialChannels: Int): Long
    external fun nativeDecode(
        handle: Long,
        input: ByteArray?,
        length: Int,
        reset: Boolean,
        isEos: Boolean,
        outInfo: IntArray,
    ): ByteArray?
    external fun nativeClose(handle: Long)
}

class TrueHdDecoderException(
    message: String,
    cause: Throwable? = null,
) : DecoderException(message, cause)

/**
 * Software Dolby TrueHD / MLP decoder backed by FFmpeg's `mlp` parser +
 * `truehd` decoder in `libac3enc.so`. Using `av_parser_parse2()` splits
 * Media3's `TrueHdSampleRechunker` multi-frame chunks back into single
 * access units before `avcodec_send_packet()`.
 */
class TrueHdDecoder(
    initialSampleRate: Int,
    initialChannels: Int,
    val outputEncoding: Int,
) : SimpleDecoder<DecoderInputBuffer, SimpleDecoderOutputBuffer, TrueHdDecoderException>(
    @Suppress("UNCHECKED_CAST")
    (arrayOfNulls<DecoderInputBuffer>(16) as Array<DecoderInputBuffer>),
    @Suppress("UNCHECKED_CAST")
    (arrayOfNulls<SimpleDecoderOutputBuffer>(16) as Array<SimpleDecoderOutputBuffer>),
) {
    @Volatile
    var channelCount: Int = initialChannels.coerceAtLeast(1)
        private set

    @Volatile
    var sampleRate: Int = initialSampleRate.coerceAtLeast(1)
        private set

    private var nativeHandle: Long = TrueHdNative.nativeOpen(outputEncoding, sampleRate, channelCount)
    private val infoScratch = IntArray(2)

    init {
        if (nativeHandle == 0L) {
            throw TrueHdDecoderException("Failed to initialize TrueHD native decoder")
        }
        setInitialInputBufferSize(64 * 1024)
    }

    override fun getName(): String = "TrueHdDecoder"

    override fun createInputBuffer(): DecoderInputBuffer =
        DecoderInputBuffer(DecoderInputBuffer.BUFFER_REPLACEMENT_MODE_DIRECT)

    override fun createOutputBuffer(): SimpleDecoderOutputBuffer =
        SimpleDecoderOutputBuffer { buffer -> releaseOutputBuffer(buffer) }

    override fun createUnexpectedDecodeException(error: Throwable): TrueHdDecoderException =
        TrueHdDecoderException("Unexpected TrueHD decode failure", error)

    override fun decode(
        inputBuffer: DecoderInputBuffer,
        outputBuffer: SimpleDecoderOutputBuffer,
        reset: Boolean,
    ): TrueHdDecoderException? {
        if (nativeHandle == 0L) {
            return TrueHdDecoderException("TrueHD decoder is released")
        }
        val dataBuf = inputBuffer.data
        val inBytes: ByteArray?
        val len: Int
        if (dataBuf != null && dataBuf.remaining() > 0) {
            len = dataBuf.remaining()
            inBytes = ByteArray(len)
            dataBuf.get(inBytes)
        } else {
            inBytes = null
            len = 0
        }
        val pcm = TrueHdNative.nativeDecode(
            nativeHandle,
            inBytes,
            len,
            reset,
            inputBuffer.isEndOfStream,
            infoScratch,
        ) ?: return TrueHdDecoderException("TrueHD nativeDecode failed")

        if (infoScratch[0] > 0) channelCount = infoScratch[0]
        if (infoScratch[1] > 0) sampleRate = infoScratch[1]

        debugCalls++
        if (debugCalls <= 20 || debugCalls % 500 == 0) {
            android.util.Log.i(
                "TrueHdDecoder",
                "decode#$debugCalls in=$len eos=${inputBuffer.isEndOfStream} out=${pcm.size} " +
                    "ch=$channelCount sr=$sampleRate",
            )
        }

        val out = outputBuffer.init(inputBuffer.timeUs, pcm.size)
        if (pcm.isNotEmpty()) {
            out.put(pcm)
        }
        out.flip()
        return null
    }

    private var debugCalls = 0

    override fun release() {
        super.release()
        if (nativeHandle != 0L) {
            TrueHdNative.nativeClose(nativeHandle)
            nativeHandle = 0L
        }
    }
}

/**
 * Custom [DecoderAudioRenderer] for Dolby TrueHD / MLP registered ahead of
 * nextlib's `FfmpegAudioRenderer` in [DreamRenderersFactory]. Preserves full
 * 24-bit PCM (`ENCODING_PCM_32BIT`) when the sink supports it (e.g.
 * [Ac3TranscodeSink]) and falls back to `ENCODING_PCM_16BIT` otherwise.
 */
class TrueHdAudioRenderer(
    private val appContext: Context,
    eventHandler: Handler,
    eventListener: AudioRendererEventListener,
    private val sink: AudioSink,
) : DecoderAudioRenderer<TrueHdDecoder>(eventHandler, eventListener, sink) {

    override fun getName(): String = "TrueHdAudioRenderer"

    override fun supportsFormatInternal(format: Format): Int {
        val mime = format.sampleMimeType
        if (mime != MimeTypes.AUDIO_TRUEHD && mime != "audio/mlp") {
            return C.FORMAT_UNSUPPORTED_TYPE
        }
        // When passthrough is ON (without AC3 transcoding) and the sink can
        // bitstream TrueHD directly, let MediaCodecAudioRenderer handle it.
        if (PlayerCodecs.passthroughEnabled(appContext) &&
            PlayerCodecs.effectivePassthroughFormat(appContext, mime) &&
            sink.supportsFormat(format)
        ) {
            return C.FORMAT_UNSUPPORTED_SUBTYPE
        }
        if (!Ac3Encoder.ensureLoaded()) {
            return C.FORMAT_UNSUPPORTED_SUBTYPE
        }
        val ch = if (format.channelCount != Format.NO_VALUE) format.channelCount else 6
        val sr = if (format.sampleRate != Format.NO_VALUE) format.sampleRate else 48000
        if (!sink.supportsFormat(Util.getPcmFormat(C.ENCODING_PCM_16BIT, ch, sr)) &&
            !sink.supportsFormat(Util.getPcmFormat(C.ENCODING_PCM_32BIT, ch, sr))
        ) {
            return C.FORMAT_UNSUPPORTED_SUBTYPE
        }
        if (format.cryptoType != C.CRYPTO_TYPE_NONE) {
            return C.FORMAT_UNSUPPORTED_DRM
        }
        return C.FORMAT_HANDLED
    }

    override fun createDecoder(format: Format, cryptoConfig: CryptoConfig?): TrueHdDecoder {
        val ch = if (format.channelCount != Format.NO_VALUE) format.channelCount else 6
        val sr = if (format.sampleRate != Format.NO_VALUE) format.sampleRate else 48000
        val pcm32 = Util.getPcmFormat(C.ENCODING_PCM_32BIT, ch, sr)
        val outEncoding = if (
            sink.supportsFormat(pcm32) &&
            sink.getFormatSupport(pcm32) != AudioSink.SINK_FORMAT_UNSUPPORTED
        ) {
            C.ENCODING_PCM_32BIT
        } else {
            C.ENCODING_PCM_16BIT
        }
        return TrueHdDecoder(sr, ch, outEncoding)
    }

    override fun getOutputFormat(decoder: TrueHdDecoder): Format =
        Util.getPcmFormat(decoder.outputEncoding, decoder.channelCount, decoder.sampleRate)

    private var renderCount = 0

    override fun onEnabled(joining: Boolean, mayRenderStartOfStream: Boolean) {
        android.util.Log.i("TrueHdAudioRenderer", "onEnabled joining=$joining")
        super.onEnabled(joining, mayRenderStartOfStream)
    }

    override fun onDisabled() {
        android.util.Log.i("TrueHdAudioRenderer", "onDisabled")
        super.onDisabled()
    }

    override fun onPositionReset(
        positionUs: Long,
        joining: Boolean,
        sampleStreamIsResetToKeyFrame: Boolean,
    ) {
        android.util.Log.i("TrueHdAudioRenderer", "onPositionReset pos=$positionUs")
        super.onPositionReset(positionUs, joining, sampleStreamIsResetToKeyFrame)
    }

    override fun onStarted() {
        android.util.Log.i("TrueHdAudioRenderer", "onStarted")
        super.onStarted()
    }

    override fun onStopped() {
        android.util.Log.i("TrueHdAudioRenderer", "onStopped")
        super.onStopped()
    }

    override fun render(positionUs: Long, elapsedRealtimeMs: Long) {
        renderCount++
        if (renderCount <= 10 || renderCount % 500 == 0) {
            android.util.Log.i(
                "TrueHdAudioRenderer",
                "render#$renderCount pos=$positionUs state=${getState()} ready=$isReady ended=$isEnded",
            )
        }
        super.render(positionUs, elapsedRealtimeMs)
    }
}
