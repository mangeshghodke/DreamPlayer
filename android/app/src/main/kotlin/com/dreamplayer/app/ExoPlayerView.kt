package com.dreamplayer.app

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.graphics.Bitmap
import android.graphics.Color
import android.view.PixelCopy
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.content.ContentValues
import android.util.AttributeSet
import android.util.Log
import android.view.LayoutInflater
import android.view.SurfaceControl
import android.view.View
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.text.Cue
import androidx.media3.common.text.CueGroup
import androidx.media3.common.Effect
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Brightness
import androidx.media3.effect.Contrast
import androidx.media3.effect.HslAdjustment
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import com.dreamplayer.app.DreamRenderersFactory
import okhttp3.OkHttpClient
import android.provider.DocumentsContract
import androidx.documentfile.provider.DocumentFile
import java.io.File
import java.security.SecureRandom
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

@UnstableApi
class ExoPlayerViewFactory(
    private val activity: Activity,
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        return ExoPlayerView(activity, viewId, messenger)
    }
}

@UnstableApi
class ExoPlayerView(
    private val activity: Activity,
    viewId: Int,
    messenger: BinaryMessenger,
) : PlatformView {

    private val playerView = createPlayerView(activity).apply {
        useController = false
        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        setShutterBackgroundColor(android.graphics.Color.BLACK)
        setKeepContentOnPlayerReset(true)
        // Hybrid composition inserts this view into the Android view tree, so
        // Android-side focus steals the remote from Flutter's focus system: the
        // player's D-pad navigation stops working entirely on video (audio-only
        // playback still worked, which is what made this hard to see - user
        // report 2026-12-10). Block focus on the whole subtree: a surface has
        // nothing to focus, and the player's controls are Flutter widgets.
        descendantFocusability = android.view.ViewGroup.FOCUS_BLOCK_DESCENDANTS
        isFocusable = false
        isFocusableInTouchMode = false
    }

    /// True when [playerView] was created with a TextureView sink because the
    /// "Hardware SDR tone-mapping" setting was ON at view-creation time.
    private val textureBacked: Boolean =
        HwSdrToneMap.isEnabled(activity)

    /// Picks the surface the decoder renders into.
    ///
    /// Issue #64: on Qualcomm, `c2.qti.hevc.decoder` ignores
    /// `KEY_COLOR_TRANSFER_REQUEST` (= SDR_VIDEO) while rendering straight
    /// into a SurfaceView (hardware overlay), but performs the on-chip
    /// HDR→SDR conversion when its output sink is a SurfaceTexture
    /// (TextureView) - verified on a OnePlus Pad 2 against a reference player
    /// that logs `request_sdr_video=true output_standard=1 output_transfer=3
    /// source_transfer=6`. `c2.qti.dv.decoder` honours the
    /// request either way, which is why Dolby Vision already worked.
    ///
    /// The surface type is fixed at `PlayerView` creation (there is no public
    /// runtime setter), so the setting is read here: toggling it applies from
    /// the next player screen, because this platform view is recreated per
    /// `PlayerScreen`. When the setting is OFF the plain SurfaceView is used
    /// and native HDR/DV passthrough is untouched.
    private fun createPlayerView(activity: Activity): ForcedAspectPlayerView {
        if (HwSdrToneMap.isEnabled(activity)) {
            Log.i(
                "ExoPlayerView",
                "hardware SDR tone-map ON: using TextureView-backed player view (issue #64)",
            )
            return (LayoutInflater.from(activity)
                .inflate(R.layout.dream_texture_player_view, null) as ForcedAspectPlayerView)
                // Issue #67: the window background is TRANSPARENT (Fire TV
                // SurfaceView fix in MainActivity), and setShutterBackgroundColor
                // only paints the inner shutter inside exo_content_frame - the
                // letterbox area around a TextureView sink would otherwise stay
                // transparent and the screen behind (e.g. the TMDB backdrop)
                // bleeds through the black bars. Paint the outer PlayerView.
                .apply { setBackgroundColor(android.graphics.Color.BLACK) }
        }
        return ForcedAspectPlayerView(activity)
    }

    /// Last value handed to `Window.setDesiredHdrHeadroom`, to avoid re-setting
    /// the same ratio on every emit.
    private var hdrHeadroomSet = 1.0f

    /// Some devices allocate only 32 KiB input buffers for the MediaCodec FLAC
    /// decoder, which is too small for large FLAC frames (e.g. 24-bit
    /// multi-channel blocks ~54 KiB) and kills playback with
    /// `InsufficientCapacityException`. Route FLAC through the FFmpeg renderer,
    /// which sizes its buffers dynamically.
    ///
    /// On this OnePlus (OxygenOS), the codec2 resource manager repeatedly
    /// releases the Dolby hardware E-AC3 decoder (`c2.dolby.eac3.decoder`) as
    /// soon as it starts, so Media3's audio renderer spins in an endless
    /// re-init loop and no AudioTrack is ever created (silent playback). Skip
    /// the Dolby component for E-AC3/E-AC3-JOC so the AOSP decoder is used.
    ///
    /// **Audio passthrough (TV / eARC)**: when the user enables "Audio
    /// passthrough" in Settings AND an HDMI output is detected, we return an
    /// empty decoder list for all passthrough-capable formats (AC3, E-AC3,
    /// DTS, DTS-HD, TrueHD).  This forces ExoPlayer's `DefaultAudioSink` to
    /// route them through `AudioTrack` in passthrough mode - the encoded
    /// bitstream goes straight to the HDMI output for the TV / soundbar / AVR
    /// to decode.  The FfmpegAudioRenderer (appended last in
    /// DreamRenderersFactory) never fires for these formats because
    /// `MediaCodecAudioRenderer` claims them first via `audioSink.supportsFormat`.
    /// FLAC still falls through to FFmpeg (no FLAC passthrough exists).
    private val passthroughEnabled: Boolean =
        PlayerCodecs.passthroughEnabled(activity)

    private val mediaCodecSelector: MediaCodecSelector =
        PlayerCodecs.mediaCodecSelector(activity)

    // ---- Volume Boost + Night Mode ------------------------------------------
    /// Boost goes through PCM gain + peak limiter inside the audio sink, on
    /// whatever channel layout the decoder produced (issue #41).
    ///
    /// The platform alternative, `DynamicsProcessing`, was tried first and is
    /// still the "supported" API, but it is a VENDOR HAL effect and therefore
    /// behaves differently per device: this phone creates it, the reporter's
    /// OnePlus Pad 2 refuses to create it at all (`setEngineArchitecture()` ->
    /// "AudioEffect: bad parameter value"). The old fallback on that failure was
    /// `LoudnessEnhancer`, whose AOSP implementation is hard-wired for STEREO;
    /// attached to a 5.1 session it mangled the centre channel, which is the
    /// dialogue - exactly the reported symptom ("music continues, vocals
    /// disappear"). The reporter also confirmed that MPV, which applies plain
    /// gain and no effect chain, now sounds correct on the same speakers.
    ///
    /// So Media3 does the same thing MPV does: gain the decoded PCM, then limit
    /// peaks. One code path, identical on every device, and channel-agnostic.
    /// It cannot drop a channel because it never looks at the layout.
    ///
    /// Bitstream passthrough (HDMI/AVR) is unaffected: the sink only runs audio
    /// processors on PCM, so an encoded stream bypasses this exactly as it
    /// bypassed the old effect.
    private val boostProcessor get() = DreamRenderersFactory.audioBoostProcessor
    /// Volume boost is SESSION state, never restored.
    ///
    /// It used to be seeded from `flutter.dreamplayer.audioBoost`, which this
    /// class also wrote. That persisted the value across app restarts, so a
    /// session that ended at 200% reopened at 200% - the user has to start
    /// each video from a known 100% and deliberately swipe past it. Starting at
    /// unity here also means the stale pref can no longer cause a briefly
    /// boosted first frame before Dart pushes 1.0 down.
    private var audioBoost: Float = 1.0f
    /// Last boost (dB) written to the log, so the line appears once per real
    /// change instead of once per gesture frame.
    private var boostLoggedDb: Float = 0f
    private var nightModeEnabled: Boolean = run {
        val p = activity.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        p.getBoolean("flutter.dreamplayer.nightMode", false)
    }

    /// Downmix to stereo (Settings -> Audio). Pushed into the sink's
    /// DownmixAudioProcessor on every open - configure() reads it once per
    /// stream, so a mid-playback toggle applies on the next track/open.
    private var audioDownmixEnabled: Boolean = run {
        val p = activity.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        p.getBoolean("flutter.dreamplayer.audioDownmix", false)
    }

    // ---- Bass Boost (android.media.audiofx.BassBoost on the session) ----
    // Exists to offset the low-end thinning that HRTF spatialization causes.
    // 0 = off, 1 = Low, 2 = Medium, 3 = High (strength 0–1000).
    private var bassBoostLevel: Int = run {
        val p = activity.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        p.getInt("flutter.dreamplayer.bassBoost", 0).coerceIn(0, 3)
    }
    private var bassBoostFx: android.media.audiofx.BassBoost? = null

    // ---- Spatial audio (Android 13+ platform Spatializer) ----
    //
    // The effect lives at the AudioFlinger level: when the user enables
    // "Spatial audio" for their output device, multichannel PCM we decode
    // (DTS-HD / E-AC3 / TrueHD -> 5.1/7.1 into AudioTrack) is virtualized to
    // stereo automatically - Media3 routes through it with zero app code,
    // and it cannot be force-enabled from an app. Everything here is gated
    // to API 33+; on older devices (minSdk 21) this is a silent no-op and
    // no chip is shown. We only DETECT and report so the player top bar can
    // show a chip while it is engaged:
    //   on          - enabled + available for current routing + the track's
    //                 channel layout would actually be spatialized.
    //   available   - routing supports it, but the user toggle is off (or
    //                 the track is plain stereo, which stays flat).
    //   unavailable - no platform spatializer / API < 33 / probe failed.

    /// Whether the platform would virtualize a PCM stream with [channels]
    /// channels at [sampleRate] under media/movie attributes.
    private fun wouldBeSpatialized(channels: Int, sampleRate: Int): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        val mask = when {
            channels >= 8 -> android.media.AudioFormat.CHANNEL_OUT_7POINT1_SURROUND
            channels >= 6 -> android.media.AudioFormat.CHANNEL_OUT_5POINT1
            channels == 1 -> android.media.AudioFormat.CHANNEL_OUT_MONO
            else -> android.media.AudioFormat.CHANNEL_OUT_STEREO
        }
        return try {
            val fmt = android.media.AudioFormat.Builder()
                .setEncoding(android.media.AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(if (sampleRate > 0) sampleRate else 48_000)
                .setChannelMask(mask)
                .build()
            val attrs = android.media.AudioAttributes.Builder()
                .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MOVIE)
                .build()
            activity.getSystemService(android.media.AudioManager::class.java)
                .spatializer.canBeSpatialized(attrs, fmt)
        } catch (_: Exception) {
            false
        }
    }

    private fun spatialStatus(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return "unavailable"
        return try {
            val sp = activity
                .getSystemService(android.media.AudioManager::class.java)
                .spatializer
            val fmt = player.audioFormat
            val channels = fmt?.channelCount ?: 0
            when {
                !sp.isAvailable -> "unavailable"
                !sp.isEnabled || channels <= 2 -> "available"
                wouldBeSpatialized(channels, fmt?.sampleRate ?: 0) -> "on"
                else -> "available"
            }
        } catch (_: Exception) {
            "unavailable"
        }
    }

    /// Re-emits state when the system toggle flips or routing changes
    /// (headphones plugged / unplugged) while playing. Note the callback
    /// signatures take the Spatializer as first arg (public API differs
    /// from the hidden SystemApi docs floating around).
    private val spatialExecutor = java.util.concurrent.Executor { it.run() }
    private val spatialListener: android.media.Spatializer.OnSpatializerStateChangedListener? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            object : android.media.Spatializer.OnSpatializerStateChangedListener {
                override fun onSpatializerEnabledChanged(
                    sp: android.media.Spatializer,
                    enabled: Boolean,
                ) {
                    handler.post { emit() }
                }

                override fun onSpatializerAvailableChanged(
                    sp: android.media.Spatializer,
                    available: Boolean,
                ) {
                    handler.post { emit() }
                }
            }
        } else {
            null
        }
    private var spatialRegistered = false

    private fun registerSpatialListenerOnce() {
        if (spatialRegistered) return
        spatialRegistered = true
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        try {
            val sp = activity
                .getSystemService(android.media.AudioManager::class.java)
                .spatializer
            spatialListener?.let { sp.addOnSpatializerStateChangedListener(spatialExecutor, it) }
        } catch (_: Exception) {}
    }

    private fun unregisterSpatialListener() {
        if (!spatialRegistered) return
        spatialRegistered = false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        try {
            val sp = activity
                .getSystemService(android.media.AudioManager::class.java)
                .spatializer
            spatialListener?.let { sp.removeOnSpatializerStateChangedListener(it) }
        } catch (_: Exception) {}
    }

    /** Boost in dB for the current [audioBoost] + [nightModeEnabled], capped. */
    private fun currentBoostDb(): Float {
        val boostDb = (20f * kotlin.math.log10(audioBoost.toDouble()).toFloat()) +
                (if (nightModeEnabled) 4f else 0f)
        return boostDb.coerceIn(0f, 12f)
    }

    /**
     * Push the current boost to the PCM processor.
     *
     * Called at gesture rate, so it must stay a parameter write - the sink is
     * configured once per stream and nothing is rebuilt. The processor only
     * looks at samples, never at the channel layout, which is what makes it
     * safe for 5.1/7.1 (issue #41: the stereo-only `LoudnessEnhancer` used to
     * eat the centre channel).
     */
    private fun applyBoostGain() {
        val db = currentBoostDb()
        boostProcessor.setBoostDb(db)
        if (db != boostLoggedDb) {
            boostLoggedDb = db
            Log.i(
                "ExoPlayerView",
                if (db <= 0.01f) "volume boost off"
                else "volume boost via PCM gain+limiter at ${db}dB"
            )
        }
    }

    private fun applyAudioEffects() {
        try { bassBoostFx?.release() } catch (_: Exception) {}
        bassBoostFx = null
        val sessionId = player.audioSessionId
        val sessionOk = sessionId != 0 && sessionId != C.AUDIO_SESSION_ID_UNSET
        // Bass Boost is independent of the loudness guard - it applies even
        // at 1.0× boost / night mode off.
        if (sessionOk && bassBoostLevel > 0) {
            try {
                val bb = android.media.audiofx.BassBoost(0, sessionId)
                bb.setStrength(((bassBoostLevel * 333).coerceAtMost(1000)).coerceAtLeast(150).toShort())
                bb.enabled = true
                bassBoostFx = bb
            } catch (e: Exception) {
                Log.w("ExoPlayerView", "BassBoost failed", e)
            }
        }
        applyBoostGain()
    }

    /// Base source for non-file/content schemes. `DefaultDataSource` handles
    /// file/content/asset itself and delegates everything else (http, https,
    /// rtsp, ...) here - e.g. file managers that stream SMB files to players
    /// through a local HTTP proxy (CX Explorer hands out
    /// `http://127.0.0.1:<port>/SMB/...`, verified 4K HEVC at 60 fps).
    ///
    /// Playback uses OkHttp (not DefaultHttpDataSource, which wraps
    /// HttpURLConnection) so WebDAV servers with self-signed certificates can
    /// be played by swapping in a trust-all client per media item. HTTP
    /// headers (e.g. WebDAV Basic auth) are applied to the factory, not the
    /// MediaItem, in current Media3 - the player plays one item at a time, so
    /// setting default request properties at open time is correct.
    private val permissiveClient: OkHttpClient by lazy {
        val trustAll = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) = Unit
            override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) = Unit
            override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
        }
        val sslContext = SSLContext.getInstance("TLS")
        sslContext.init(null, arrayOf(trustAll), SecureRandom())
        OkHttpClient.Builder()
            .sslSocketFactory(sslContext.socketFactory, trustAll)
            .hostnameVerifier { _, _ -> true }
            .build()
    }

    /// Uses the system trust store (the default) or [permissiveClient] based on
    /// [allowSelfSigned], which is flipped per media item at open time.
    private val httpDataSourceFactory = object : HttpDataSource.Factory {
        private val standard = OkHttpDataSource.Factory(OkHttpClient())
        private val permissive = OkHttpDataSource.Factory(permissiveClient)
        @Volatile var allowSelfSigned = false

        override fun createDataSource(): HttpDataSource =
            (if (allowSelfSigned) permissive else standard).createDataSource()

        override fun setDefaultRequestProperties(defaultRequestProperties: Map<String, String>): HttpDataSource.Factory {
            standard.setDefaultRequestProperties(defaultRequestProperties)
            permissive.setDefaultRequestProperties(defaultRequestProperties)
            return this
        }

        fun setPermissive(value: Boolean) {
            allowSelfSigned = value
        }
    }

    /// Routes URIs to the correct data source based on scheme:
    ///  - smb:// → SmbDataSource (jcifs-ng streaming with ring buffer)
    ///  - everything else → DefaultDataSource (local + OkHttp for http/https)
    private val dataSourceFactory = object : DataSource.Factory {
        private val local = DefaultDataSource.Factory(activity, httpDataSourceFactory)

        override fun createDataSource(): DataSource = MultiplexDataSource(local, activity)
    }

    /// A [DataSource] that inspects the URI scheme on [open] and delegates to
    /// [SmbDataSource] for `smb://`, [FtpDataSource] for `ftp://`/`sftp://`,
    /// or to [local] for everything else.
    ///
    /// Network delegates are **reused across open()** for the same URI so a
    /// Matroska cue-seek (head → EOF → head) does not tear down SMB handles /
    /// ring / prefetch threads and rebuild them three times - that thrash was
    /// the dominant SMB start cost after the first chunk fill. Local/http
    /// still get a fresh [DefaultDataSource] per open (its contract).
    private class MultiplexDataSource(
        private val local: DefaultDataSource.Factory,
        private val context: Context,
    ) : BaseDataSource(/* isNetwork= */ true) {
        private var delegate: DataSource? = null
        private var delegateUri: Uri? = null

        override fun open(dataSpec: DataSpec): Long {
            val scheme = dataSpec.uri.scheme?.lowercase()
            val reuse = when (scheme) {
                "smb", "ftp", "sftp" -> {
                    val existing = delegate
                    if (existing is SmbDataSource || existing is FtpDataSource) {
                        existing
                    } else {
                        null
                    }
                }
                else -> null
            }
            if (reuse != null && delegateUri == dataSpec.uri) {
                // Same remote file: SmbDataSource.open handles seek-within-window
                // vs ring-reset; keep the live SMB session + secondary handles.
                return reuse.open(dataSpec)
            }
            // Different URI (or first open): retire the previous delegate so we
            // never leak a still-prefetching SmbDataSource.
            try {
                delegate?.close()
            } catch (_: Exception) {
            }
            delegateUri = dataSpec.uri
            delegate = when (scheme) {
                "smb" -> SmbDataSource(context)
                "ftp", "sftp" -> FtpDataSource(context)
                else -> local.createDataSource()
            }
            return delegate!!.open(dataSpec)
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int =
            delegate!!.read(buffer, offset, length)

        override fun getUri(): Uri? = delegate?.uri

        override fun close() {
            delegate?.close()
            delegate = null
            delegateUri = null
        }
    }

    private val subtitleParserFactory = DreamSubtitleParserFactory()

    private val mediaSourceFactory = DefaultMediaSourceFactory(
        dataSourceFactory,
        DefaultExtractorsFactory()
            .setSubtitleParserFactory(subtitleParserFactory),
        subtitleParserFactory,
    )

    /// Start playback almost immediately (2s of media buffered is enough),
    /// resume quickly after a stall (5s), but keep topping the buffer up to
    /// a big byte budget so network streams (e.g. the CX HTTP proxy) stay
    /// smooth. Defaults are 2.5s/5s and an 8MB byte cap, which is too tight
    /// for 4K REMUX. The byte budget scales down on small-heap devices
    /// ([BufferTuning]) - a fixed 96MB target OOMs the Fire TV Stick's 192MB
    /// app heap mid-playback ("io unspecified" source error).
    private val loadControl: LoadControl = run {
        BufferTuning.tune(activity)
        DefaultLoadControl.Builder()
            .setBufferDurationsMs(15_000, 50_000, BUFFER_FOR_PLAYBACK_MS, BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS)
            .setTargetBufferBytes(BufferTuning.media3TargetBytes)
            .setPrioritizeTimeOverSizeThresholds(true)
            .build()
    }

    /// Tracks the decoder mode the current player was created with so
    /// [open] can recreate it when the user switches modes.
    private var lastDecoderMode: String = PlayerCodecs.decoderMode(activity)

    private var player: ExoPlayer = createPlayer()
    private fun createPlayer(): ExoPlayer {
        lastDecoderMode = PlayerCodecs.decoderMode(activity)
        return ExoPlayer.Builder(activity)
            .setMediaSourceFactory(mediaSourceFactory)
            .setRenderersFactory(
                DreamRenderersFactory(activity)
                    .apply {
                        setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
                        setEnableDecoderFallback(true)
                        setAllowedVideoJoiningTimeMs(0L)
                        setMediaCodecSelector(mediaCodecSelector)
                    }
            )
            .setLoadControl(loadControl)
            .build()
            .also { p ->
                p.repeatMode = Player.REPEAT_MODE_OFF
                p.volume = 1f
                // Land every seek on the nearest sync sample instead of the exact
                // requested microsecond (Media3's default is SeekParameters.EXACT).
                //
                // EXACT asks the decoder to start mid-GOP and rebuild its reference
                // picture set from a non-keyframe. Some real-world MKVs can't do
                // that: the LG Dolby Vision demos carry duplicated Dolby Vision RPU
                // NAL units inside single access units and declare no video-track
                // duration, so after an EXACT seek the HEVC decoder lands at the
                // right position but never emits another frame - the picture freezes
                // while elapsed time keeps advancing, and the seekbar looks dead.
                // CLOSEST_SYNC always restarts from a clean I-frame. The cost is at
                // most one GOP of seek granularity (~4s on those files); every other
                // file seeks to the same sample it would have anyway whenever the
                // target is already on or beside a keyframe.
                p.setSeekParameters(SeekParameters.CLOSEST_SYNC)
                // Background-playback hygiene: proper audio-focus handling (pause
                // for phone calls / other apps' audio), pause when headphones are
                // unplugged, and CPU/Wi-Fi wake locks while playing in background
                // (network streams keep buffering with the screen off).
                p.setAudioAttributes(
                    androidx.media3.common.AudioAttributes.Builder()
                        .setUsage(C.USAGE_MEDIA)
                        .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                        .build(),
                    /* handleAudioFocus = */ true,
                )
                p.setHandleAudioBecomingNoisy(true)
                p.setWakeMode(C.WAKE_MODE_NETWORK)
                // No language preference: Media3's empty preferredAudioLanguages
                // already selects the container's DEFAULT-flagged audio track
                // (first track as last resort) - exactly the file's own default.
                p.addAnalyticsListener(object : AnalyticsListener {
                    override fun onVideoDecoderInitialized(
                        eventTime: AnalyticsListener.EventTime,
                        decoderName: String,
                        initializedTimestampMs: Long,
                        initializationDurationMs: Long,
                    ) {
                        currentVideoDecoderName = decoderName
                        handler.post { emit() }
                    }
                    override fun onAudioDecoderInitialized(
                        eventTime: AnalyticsListener.EventTime,
                        decoderName: String,
                        initializedTimestampMs: Long,
                        initializationDurationMs: Long,
                    ) {
                        currentAudioDecoderName = decoderName
                        handler.post { emit() }
                    }
                    override fun onVideoDecoderReleased(
                        eventTime: AnalyticsListener.EventTime,
                        decoderName: String,
                    ) {
                        // Keep last name until next init so the badge doesn't flicker.
                    }
                })
            }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var positionTicker: Runnable? = null

    /// True while MainActivity is in picture-in-picture mode (pushed via
    /// [onPipModeChanged]); Dart hides all overlay controls when set.
    @Volatile private var inPip = false

    /// Latch so [onActivityStopped] can tell a PiP dismissal (user closed the
    /// pip window → pause, don't keep playing invisibly) from an ordinary
    /// background stop.
    @Volatile private var pipSeen = false

    /// Display mode captured when the platform view attaches; restored on
    /// dispose so leaving playback returns the panel to the startup-selected
    /// rate (flutter_displaymode's high-refresh pick).
    private var initialModeId: Int? = null

    /// Auto-paired sideloaded subtitle: `(uri, display label)`.
    private var currentSubtitle: Pair<String, String>? = null
    private var subtitleOn = false

    /// URI scheme of the current source, captured at open. Used to label
    /// the source in the ⓘ info sheet (Local / SMB / WebDAV / FTP / …).
    @Volatile private var currentUriScheme: String = ""

    private var sink: EventChannel.EventSink? = null

    private val methodChannel = MethodChannel(
        messenger,
        "dreamplayer/exo_$viewId",
    )

    private val eventChannel = EventChannel(
        messenger,
        "dreamplayer/exo_events_$viewId",
    )

    /// User subtitle-size multiplier, mirrored from [applySubtitleStyle]. Bitmap
    /// (PGS/DVB) cues ignore SubtitleView's own sizing, so it is applied to
    /// them separately - see [applyBitmapCueScaling].
    private var subtitleSizeMult: Double = 1.0

    /// vPos the subtitle style defaults to, and where the two ranges below meet.
    private val bitmapDefaultVPos = 20

    /// Vertical subtitle position (0-255), mirrored from [applySubtitleStyle].
    /// Media3's setBottomPaddingFraction only reaches TEXT cues - it is read
    /// solely by drawTextLayout - so bitmap cues need the offset folded into the
    /// cue's line instead.
    private var subtitleVPos: Int = bitmapDefaultVPos

    /// Fraction of the video height at which a bottom-anchored bitmap cue's
    /// bottom edge should sit for a given vPos: 0 = flush with the video's
    /// bottom edge, 255 = top edge, matching the text-cue convention where
    /// Media3 lifts text from the bottom edge.
    ///
    /// The range deliberately stops at the video's bottom edge. Media3 sizes the
    /// SubtitleView to exactly the video content frame and its parent clips
    /// children, so a subtitle positioned past that edge is not drawn at all -
    /// it simply disappears. A cue can therefore never sit in the letterbox bar
    /// this way, however the value is mapped; that would need the SubtitleView
    /// itself to be grown past the video frame.
    private fun bitmapBottomFraction(vPos: Int): Float = 1f - vPos / 255f

    /// Last cue set pushed by the player, kept so a subtitle-size change can
    /// re-scale a bitmap cue that is already on screen.
    private var lastCueGroup: CueGroup? = null

    private val listener = object : Player.Listener {

        override fun onCues(cueGroup: CueGroup) {
            lastCueGroup = cueGroup
            applyBitmapCueScaling(cueGroup)
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            emit()
            if (playbackState == Player.STATE_READY) {
                matchRefreshRate()
                fireDeferredProbes()
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            updatePositionTicker()
            emit()
        }

        override fun onVideoSizeChanged(videoSize: androidx.media3.common.VideoSize) {
            enforcePictureEffectsHdrGate()
            emit()
            matchRefreshRate()
        }

        override fun onTracksChanged(tracks: androidx.media3.common.Tracks) {
            emit()
        }

        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int,
        ) {
            emit()
        }

        override fun onPlayerError(error: PlaybackException) {
            // Don't leave probes parked forever if we never reach READY.
            fireDeferredProbes()
            emit(
                errorCodeName = error.errorCodeName,
                errorMessage = error.message,
                errorCause = error.cause?.message,
            )
        }

        override fun onAudioSessionIdChanged(audioSessionId: Int) {
            handler.post { applyAudioEffects(); emit() }
        }
    }

    /// Whether this device ships a `video/dolby-vision` decoder (checked once -
    /// DV-capable hardware like the OnePlus's `c2.qti.dv.decoder`; absent on
    /// e.g. the Redmi Note 10).
    private val hasDvDecoder: Boolean by lazy {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { info ->
            !info.isEncoder && info.supportedTypes.contains(MimeTypes.VIDEO_DOLBY_VISION)
        }
    }

    /// Media3 reports DV tracks as `dvhe.<profile>.<level>` (mp4 sample entry
    /// + DOVI config), e.g. `dvhe.05.09` for Profile 5 Level 9.
    private fun isDvProfile5(codecs: String?): Boolean =
        codecs?.let { Regex("dv(?:he|h1|av)\\.05\\.").containsMatchIn(it) } == true

    /// Set once when a P5 stream is rejected on a DV-less device; reset on
    /// open() so a subsequent non-P5 file plays normally.
    private var dvRejectionShown = false

    /// Dolby Vision Profile 5 (IPTPQc2 color) cannot be rendered by a plain
    /// HEVC decoder: on devices without a `video/dolby-vision` codec it comes
    /// out pink/green (see [mediaCodecSelector] - P7/P8 base layers ARE HDR10
    /// HEVC and fall back correctly; P5 is not). Detect it as soon as the video
    /// format is known and fail with a clear message instead of garbage frames.
    /// Returns the error fields to surface, or null to keep normal playback.
    private fun dvP5Rejection(): Pair<String, String>? {
        if (hasDvDecoder || dvRejectionShown) return null
        if (!isDvProfile5(player.videoFormat?.codecs)) return null
        dvRejectionShown = true
        player.stop()
        return "UnsupportedDolbyVisionProfile5" to
            ("This device cannot decode Dolby Vision Profile 5. Play the HDR10 or " +
                "SDR version of this video, or use a device with Dolby Vision support.")
    }

    /// Whether the current video carries ST 2094-40 (HDR10+) dynamic metadata,
    /// found by probing the bitstream - Media3's format info cannot tell HDR10+
    /// from HDR10 (both are PQ transfer). Best-effort: a probe failure just
    /// leaves this false and the content plays with the plain HDR10 label.
    @Volatile private var hdr10PlusContent = false

    /// Whether the current video carries static HDR10 metadata (SEI payload types
    /// 137 = mastering display colour volume, 144 = content light level). This
    /// covers plain HDR10 files that omit the MKV Colour element - Media3's
    /// MatroskaExtractor doesn't populate `Format.colorInfo`, so the app would
    /// fall back to SDR. Probing the bitstream SEI restores the correct HDR10 label
    /// and engages the OPLUS EDR headroom path.
    @Volatile private var hdr10Content = false

    /// Set when BOTH SEI probes (hdr10 + hdr10plus) have finished for the
    /// current open. The picture-effects gate waits for this so it never
    /// engages the GL pipeline for an MKV that omits the Colour element
    /// (colorInfo=null) but is actually HDR10 — the probe is the only signal
    /// that catches those, and it runs async so it can complete after
    /// onVideoSizeChanged. Issue #72.
    @Volatile private var hdrProbesDone = false

    /// Counts completed SEI probes (hdr10 + hdr10plus) for the current open.
    /// When it reaches 2, hdrProbesDone is set and the picture-effects gate is
    /// re-run (issue #72).
    @Volatile private var hdrProbesCompleted = 0

    /// MKV chapters parsed from the local container on open (Media3 has no
    /// chapters API). Empty for network sources or files without chapters.
    @Volatile private var chapters: List<MkvChapters.Chapter> = emptyList()

    /// Bumped on every open() so the HDR10/HDR10+/chapters background probe
    /// threads (which can outlive the file they were scanning - e.g. the user
    /// opens a second file before the first file's probes finish, or a
    /// deferred remote probe's 400ms delay elapses after a newer open()) can
    /// tell a stale result apart from a current one instead of unconditionally
    /// overwriting hdr10PlusContent/hdr10Content/chapters with data that
    /// belongs to whatever was previously open.
    @Volatile private var openGeneration = 0

    /// True once [dispose] has run; probe callbacks check this before posting
    /// to [emit] so a late background result can't call stateMap()/emit()
    /// against an already-released player and torn-down event channel.
    @Volatile private var disposed = false

    /// The [openGeneration] captured when a remote source's probes were
    /// deferred (see [fireDeferredProbes]) - passed through explicitly rather
    /// than re-read at fire time, since [openGeneration] may already have
    /// advanced past it by the time the 400ms delay elapses.
    private var pendingProbesGeneration = 0

    /// Name of the video decoder currently in use (e.g. `c2.qti.hevc.decoder`
    /// for HW, `c2.android.hevc.decoder` for SW). Updated via
    /// `AnalyticsListener.onVideoDecoderInitialized`.
    @Volatile private var currentVideoDecoderName: String? = null

    /// `AnalyticsListener.onAudioDecoderInitialized` - surfaced for the
    /// playback-stats HUD (issue #71: audio decoder name next to the video
    /// decoder).
    @Volatile private var currentAudioDecoderName: String? = null

    // ---- In-player picture controls (Media3 GL video effects) ----
    // Wire range shared with the MPV panel: -100…100, 0 = neutral. Mapped to
    // Media3 effects: Brightness/Contrast take -1…1, HslAdjustment saturation
    // takes -100…100 directly. Gamma has no Media3 effect and stays MPV-only.
    // Armed per-open by Dart (`pictureEffectsArmed`) only for SDR content -
    // for HDR/DV the effect pipeline would strip the native HDR/DV layer from
    // the surface, so setVideoEffects is never called and passthrough wins.
    @Volatile private var picBrightness = 0f
    @Volatile private var picContrast = 0f
    @Volatile private var picSaturation = 0f
    @Volatile private var pictureEffectsArmed = false

    /// Builds the current effect list. Empty when everything is neutral.
    private fun buildPictureEffects(): List<Effect> {
        val effects = mutableListOf<Effect>()
        if (picBrightness != 0f) effects.add(Brightness(picBrightness / 100f))
        if (picContrast != 0f) effects.add(Contrast(picContrast / 100f))
        if (picSaturation != 0f) {
            effects.add(HslAdjustment.Builder().adjustSaturation(picSaturation).build())
        }
        return effects
    }

    /// Applies the current picture adjustments to the player. Skipped for
    /// HDR/DV content: the GL effect pipeline tone-maps to SDR and drops the
    /// DV RPU, so the direct decoder→SurfaceView path is kept instead.
    private fun applyPictureEffects(tag: String) {
        val p = player
        val fmt = p.videoFormat
        val ct = fmt?.colorInfo?.colorTransfer
        val isHdr = ct == C.COLOR_TRANSFER_ST2084 || ct == C.COLOR_TRANSFER_HLG ||
            (fmt?.codecs?.startsWith("dv") == true)
        if (isHdr) {
            Log.i("ExoPlayerView", "picture effects skipped ($tag): HDR/DV content keeps direct passthrough")
            return
        }
        try {
            p.setVideoEffects(buildPictureEffects())
        } catch (e: Exception) {
            Log.w("ExoPlayerView", "setVideoEffects failed ($tag)", e)
        }
    }

    /// Runs when the real video format is known (onVideoSizeChanged fires right
    /// after it). Two jobs:
    ///  1. A file that looked SDR at open() (filename hint) but is actually
    ///     HDR/DV must never engage the GL effect pipeline - the pipeline would
    ///     strip the native HDR/DV layer from the surface. So when the format is
    ///     HDR/DV we simply leave the pipeline off and keep the direct
    ///     decoder→SurfaceView passthrough.
    ///  2. When the format really is SDR and the user armed the controls, engage
    ///     the pipeline NOW (setVideoEffects after prepare is the supported live
    ///     path) so the initial slider/profile values are active from the first
    ///     rendered frame.
    private var pictureEffectsEngaged = false

    private fun enforcePictureEffectsHdrGate() {
        if (!pictureEffectsArmed || pictureEffectsEngaged) return
        // Issue #72: don't engage the GL pipeline until the SEI probes have
        // finished. An MKV that omits the Colour element has colorInfo=null,
        // so colorTransfer alone cannot tell HDR10 from SDR — the bitstream
        // probe (hdr10Content/hdr10PlusContent) is the only signal that catches
        // it, and it runs on a background thread that can complete after this
        // gate first fires (onVideoSizeChanged). Once the GL pipeline exists,
        // frames go through it even with an empty effect list and the native
        // HDR dataspace is stripped — so we must NOT engage before we know.
        if (!hdrProbesDone) return
        val fmt = player.videoFormat ?: return
        val ct = fmt.colorInfo?.colorTransfer
        val isHdr = ct == C.COLOR_TRANSFER_ST2084 || ct == C.COLOR_TRANSFER_HLG ||
            (fmt.codecs?.startsWith("dv") == true) ||
            hdr10Content || hdr10PlusContent
        if (isHdr) {
            pictureEffectsArmed = false
            Log.i("ExoPlayerView", "content is HDR/DV (${fmt.codecs}, hdr10=$hdr10Content, hdr10+=$hdr10PlusContent) - GL effect pipeline never engaged, direct passthrough kept")
            return
        }
        pictureEffectsEngaged = true
        try {
            player.setVideoEffects(buildPictureEffects())
            Log.i("ExoPlayerView", "SDR content: engaged GL picture-effects pipeline")
        } catch (e: Exception) {
            Log.w("ExoPlayerView", "engaging picture effects failed", e)
            pictureEffectsEngaged = false
        }
    }

    /// Called from each SEI probe thread when it finishes (found or not).
    /// When both probes are done, re-runs the picture-effects gate so the
    /// GL pipeline is only engaged for confirmed SDR (issue #72).
    private fun hdrProbeFinished() {
        val n = synchronized(this) { ++hdrProbesCompleted }
        if (n >= 2 && !hdrProbesDone) {
            hdrProbesDone = true
            handler.post { if (!disposed) enforcePictureEffectsHdrGate() }
        }
    }

    /// Scans the first video samples for an HDR10+ SEI (ITU-T T.35 user data,
    /// country 0xB5 / provider 0x003C = ST 2094-40) on a background thread and
    /// flips [hdr10PlusContent], re-emitting the event map so the UI upgrades
    /// the label from HDR10 to HDR10+. Never blocks playback or the main thread.
    private fun probeHdr10Plus(path: String?, uri: String?, headers: Map<String, String>, generation: Int = openGeneration) {
        Thread {
            try {
                if (scanForHdr10Plus(path, uri, headers) &&
                    !hdr10PlusContent &&
                    generation == openGeneration &&
                    !disposed
                ) {
                    hdr10PlusContent = true
                    handler.post { if (!disposed) emit() }
                }
            } catch (_: Throwable) {
                // Best-effort probe; never let it affect playback.
            } finally {
                hdrProbeFinished()
            }
        }.apply { isDaemon = true }.start()
    }

    private fun scanForHdr10Plus(
        path: String?,
        uri: String?,
        headers: Map<String, String>,
    ): Boolean {
        val extractor = MediaExtractor()
        var smbSource: SmbMediaDataSource? = null
        try {
            when {
                path != null -> extractor.setDataSource(path)
                uri != null -> {
                    val u = android.net.Uri.parse(uri)
                    when {
                        u.scheme.equals("smb", ignoreCase = true) -> {
                            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
                            val src = SmbMediaDataSource.create(uri, activity) ?: return false
                            smbSource = src
                            extractor.setDataSource(src)
                        }
                        u.scheme.equals("file", ignoreCase = true) ->
                            u.path?.let { extractor.setDataSource(it) } ?: return false
                        u.scheme.equals("content", ignoreCase = true) ->
                            extractor.setDataSource(activity, u, null)
                        else -> extractor.setDataSource(activity, u, headers.ifEmpty { null })
                    }
                }
                else -> return false
            }
            var videoTrack = -1
            for (i in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)
                if (mime?.startsWith("video/") == true) {
                    videoTrack = i
                    break
                }
            }
            if (videoTrack < 0) return false
            extractor.selectTrack(videoTrack)
            val buffer = ByteArray(512 * 1024)
            var samples = 0
            while (samples < 256) {
                val size = extractor.readSampleData(java.nio.ByteBuffer.wrap(buffer), 0)
                if (size <= 0) break
                if (sampleHasHdr10PlusSei(buffer, size)) return true
                samples++
                val timeUs = extractor.sampleTime
                if (timeUs > 0 && timeUs > 4_000_000L) break
                extractor.advance()
            }
            return false
        } catch (_: Exception) {
            return false
        } finally {
            extractor.release()
        }
    }

    /// Scans one encoded video sample for the HDR10+ SEI. Samples are usually
    /// AVCC length-prefixed NAL units; Annex-B (00 00 01 start codes, e.g. TS)
    /// is handled too.
    private fun sampleHasHdr10PlusSei(buf: ByteArray, size: Int): Boolean {
        val annexB = (size >= 4 && buf[0] == 0.toByte() && buf[1] == 0.toByte() &&
            buf[2] == 1.toByte()) ||
            (size >= 5 && buf[0] == 0.toByte() && buf[1] == 0.toByte() &&
                buf[2] == 0.toByte() && buf[3] == 1.toByte())
        if (annexB) {
            var i = nextStartCode(buf, size, 0)
            while (i >= 0) {
                val nalData = i + if (i + 3 < size && buf[i + 2] == 1.toByte()) 3 else 4
                val next = nextStartCode(buf, size, nalData)
                val nalEnd = if (next < 0) size else next
                if (nalHasHdr10PlusSei(buf, nalData, nalEnd - nalData)) return true
                i = next
            }
            return false
        }
        var off = 0
        while (off + 4 <= size) {
            val len = ((buf[off].toInt() and 0xFF) shl 24) or
                ((buf[off + 1].toInt() and 0xFF) shl 16) or
                ((buf[off + 2].toInt() and 0xFF) shl 8) or
                (buf[off + 3].toInt() and 0xFF)
            off += 4
            if (len <= 0 || off + len > size) break
            if (nalHasHdr10PlusSei(buf, off, len)) return true
            off += len
        }
        return false
    }

    private fun nextStartCode(buf: ByteArray, size: Int, from: Int): Int {
        var i = from
        while (i + 2 < size) {
            if (buf[i] == 0.toByte() && buf[i + 1] == 0.toByte() && buf[i + 2] == 1.toByte()) {
                return i
            }
            i++
        }
        return -1
    }

    /// True when this HEVC NAL unit is a SEI carrying ITU-T T.35 user data with
    /// country code 0xB5 and provider code 0x003C - the ST 2094-40 (HDR10+)
    /// dynamic-metadata signal. (Provider 0x0040 is Dolby Vision's ST 2094-20,
    /// which is handled by the codec check instead.)
    private fun nalHasHdr10PlusSei(buf: ByteArray, start: Int, len: Int): Boolean {
        if (len < 2) return false
        val nalType = ((buf[start].toInt() and 0xFF) shr 1) and 0x3F
        if (nalType != 39 && nalType != 40) return false // prefix/suffix SEI
        val end = start + len
        var i = start + 2
        while (i + 1 < end) {
            var payloadType = 0
            while (i < end && (buf[i].toInt() and 0xFF) == 0xFF) {
                payloadType += 255
                i++
            }
            if (i >= end) return false
            payloadType += buf[i].toInt() and 0xFF
            i++
            var payloadSize = 0
            while (i < end && (buf[i].toInt() and 0xFF) == 0xFF) {
                payloadSize += 255
                i++
            }
            if (i >= end) return false
            payloadSize += buf[i].toInt() and 0xFF
            i++
            if (payloadType == 4 && payloadSize >= 3 &&
                i + 3 <= end &&
                (buf[i].toInt() and 0xFF) == 0xB5 &&
                (buf[i + 1].toInt() and 0xFF) == 0x00 &&
                (buf[i + 2].toInt() and 0xFF) == 0x3C
            ) {
                return true
            }
            i += payloadSize
            if (i > end) return false
        }
        return false
    }

    /// True when this HEVC NAL unit is a SEI carrying static HDR10 metadata:
    /// payload type 137 (mastering display colour volume) or
    /// payload type 144 (content light level).
    private fun nalHasStaticHdrSei(buf: ByteArray, start: Int, len: Int): Boolean {
        if (len < 2) return false
        val nalType = ((buf[start].toInt() and 0xFF) shr 1) and 0x3F
        if (nalType != 39 && nalType != 40) return false // prefix/suffix SEI
        val end = start + len
        var i = start + 2
        while (i + 1 < end) {
            var payloadType = 0
            while (i < end && (buf[i].toInt() and 0xFF) == 0xFF) {
                payloadType += 255
                i++
            }
            if (i >= end) return false
            payloadType += buf[i].toInt() and 0xFF
            i++
            var payloadSize = 0
            while (i < end && (buf[i].toInt() and 0xFF) == 0xFF) {
                payloadSize += 255
                i++
            }
            if (i >= end) return false
            payloadSize += buf[i].toInt() and 0xFF
            i++
            if (payloadType == 137 && payloadSize == 24 && i + 24 <= end) {
                // ST 2086 mastering display colour volume: 24 B payload.
                // Validate max display luminance (bytes 16-19, uint32 BE in
                // 0.0001-nit units) - must be 50..10000 nits (500000..100000000)
                // to distinguish real HDR mastering from zeroed SDR placeholders.
                val maxNits = ((buf[i + 16].toInt() and 0xFF) shl 24) or
                    ((buf[i + 17].toInt() and 0xFF) shl 16) or
                    ((buf[i + 18].toInt() and 0xFF) shl 8) or
                    (buf[i + 19].toInt() and 0xFF)
                val minNits = ((buf[i + 20].toInt() and 0xFF) shl 24) or
                    ((buf[i + 21].toInt() and 0xFF) shl 16) or
                    ((buf[i + 22].toInt() and 0xFF) shl 8) or
                    (buf[i + 23].toInt() and 0xFF)
                if (maxNits in 500_000..100_000_000 && minNits < maxNits) return true
            } else if (payloadType == 144 && payloadSize == 4 && i + 4 <= end) {
                // Content light level: 4 B (maxCLL u16 + maxFALL u16).
                val maxCLL = ((buf[i].toInt() and 0xFF) shl 8) or
                    (buf[i + 1].toInt() and 0xFF)
                val maxFALL = ((buf[i + 2].toInt() and 0xFF) shl 8) or
                    (buf[i + 3].toInt() and 0xFF)
                if (maxCLL in 10..10000 && maxFALL <= maxCLL) return true
            }
            i += payloadSize
            if (i > end) return false
        }
        return false
    }

    /// Scans one encoded video sample for static HDR10 SEI (payload types
    /// 137 = mastering display colour volume, 144 = content light level).
    private fun sampleHasStaticHdrSei(buf: ByteArray, size: Int): Boolean {
        val annexB = (size >= 4 && buf[0] == 0.toByte() && buf[1] == 0.toByte() &&
            buf[2] == 1.toByte()) ||
            (size >= 5 && buf[0] == 0.toByte() && buf[1] == 0.toByte() &&
                buf[2] == 0.toByte() && buf[3] == 1.toByte())
        if (annexB) {
            var i = nextStartCode(buf, size, 0)
            while (i >= 0) {
                val nalData = i + if (i + 3 < size && buf[i + 2] == 1.toByte()) 3 else 4
                val next = nextStartCode(buf, size, nalData)
                val nalEnd = if (next < 0) size else next
                if (nalHasStaticHdrSei(buf, nalData, nalEnd - nalData)) return true
                i = next
            }
            return false
        }
        var off = 0
        while (off + 4 <= size) {
            val len = ((buf[off].toInt() and 0xFF) shl 24) or
                ((buf[off + 1].toInt() and 0xFF) shl 16) or
                ((buf[off + 2].toInt() and 0xFF) shl 8) or
                (buf[off + 3].toInt() and 0xFF)
            off += 4
            if (len <= 0 || off + len > size) break
            if (nalHasStaticHdrSei(buf, off, len)) return true
            off += len
        }
        return false
    }

    private fun scanForStaticHdr(
        path: String?,
        uri: String?,
        headers: Map<String, String>,
    ): Boolean {
        val extractor = MediaExtractor()
        var smbSource: SmbMediaDataSource? = null
        try {
            when {
                path != null -> extractor.setDataSource(path)
                uri != null -> {
                    val u = android.net.Uri.parse(uri)
                    when {
                        u.scheme.equals("smb", ignoreCase = true) -> {
                            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
                            val src = SmbMediaDataSource.create(uri, activity) ?: return false
                            smbSource = src
                            extractor.setDataSource(src)
                        }
                        u.scheme.equals("file", ignoreCase = true) ->
                            u.path?.let { extractor.setDataSource(it) } ?: return false
                        u.scheme.equals("content", ignoreCase = true) ->
                            extractor.setDataSource(activity, u, null)
                        else -> extractor.setDataSource(activity, u, headers.ifEmpty { null })
                    }
                }
                else -> return false
            }
            var videoTrack = -1
            for (i in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)
                if (mime?.startsWith("video/") == true) {
                    videoTrack = i
                    break
                }
            }
            if (videoTrack < 0) return false
            extractor.selectTrack(videoTrack)
            val buffer = ByteArray(512 * 1024)
            var samples = 0
            while (samples < 256) {
                val size = extractor.readSampleData(java.nio.ByteBuffer.wrap(buffer), 0)
                if (size <= 0) break
                if (sampleHasStaticHdrSei(buffer, size)) return true
                samples++
                val timeUs = extractor.sampleTime
                if (timeUs > 0 && timeUs > 4_000_000L) break
                extractor.advance()
            }
            return false
        } catch (_: Exception) {
            return false
        } finally {
            extractor.release()
        }
    }

    /// Remote probes are parked here until the first STATE_READY so they do
    /// not steal NAS bandwidth from the ring fill (see open() handler).
    private var pendingProbes: Triple<String?, String?, Map<String, String>>? = null
    private var pendingProbesSelfSigned = false
    @Volatile private var probesFired = true

    private fun fireDeferredProbes() {
        if (probesFired) return
        val p = pendingProbes
        if (p == null) {
            // No probes were scheduled (e.g. an error path in open()) - mark
            // them done so the picture-effects gate is not blocked forever.
            if (!hdrProbesDone) {
                hdrProbesDone = true
                handler.post { if (!disposed) enforcePictureEffectsHdrGate() }
            }
            return
        }
        probesFired = true
        pendingProbes = null
        val (path, uri, headers) = p
        val selfSigned = pendingProbesSelfSigned
        // Small delay after READY so the ring has a head start even if the
        // first frame arrived from a partial buffer.
        val gen = pendingProbesGeneration
        handler.postDelayed({
            probeChapters(path, uri, headers, selfSigned, gen)
            probeHdr10Plus(path, uri, headers, gen)
            probeHdr10(path, uri, headers, gen)
        }, 200)
    }

    private fun probeHdr10(path: String?, uri: String?, headers: Map<String, String>, generation: Int = openGeneration) {
        Thread {
            try {
                if (scanForStaticHdr(path, uri, headers) &&
                    !hdr10Content &&
                    generation == openGeneration &&
                    !disposed
                ) {
                    hdr10Content = true
                    handler.post { if (!disposed) emit() }
                }
            } catch (_: Throwable) {
                // Best-effort probe; never let it affect playback.
            } finally {
                hdrProbeFinished()
            }
        }.apply { isDaemon = true }.start()
    }

    /// Parses chapters off the main thread and re-emits so the Dart side
    /// gains the chapters list once available. MKV via [MkvChapters], MP4
    /// (`moov/udta/chpl` Nero) via [Mp4Chapters]. Local files via
    /// `parse(path)`, SMB via `parseSmb`, WebDAV/generic HTTP via
    /// `parseHttp` (Range: bytes=0-8M). Best-effort: tries the format matching
    /// the file extension first, then falls back to the other container so
    /// extension-less or mislabelled files still surface chapters.
    private fun probeChapters(
        path: String?,
        uri: String?,
        headers: Map<String, String> = emptyMap(),
        allowSelfSigned: Boolean = false,
        generation: Int = openGeneration,
    ) {
        // WHICH FIELD CARRIES THE SOURCE - read this before touching the
        // scheme logic.
        //
        // Dart passes an `smb://` URL in `path` and leaves `uri` null, so
        // `isLocal = path != null` classified every SMB file as a LOCAL file:
        // the local parser opened a RandomAccessFile on "smb://..." (always
        // fails) and the smb/ftp/http branches below were all skipped because
        // they only ever looked at `uri`. That is why chapters worked on local
        // files and silently returned 0 for SMB, on any engine.
        //
        // So: resolve the source from whichever field has it, and decide the
        // scheme from THAT. A `path` with a remote scheme is not a local path.
        val sourceUri: String? = when {
            !uri.isNullOrEmpty() -> uri
            !path.isNullOrEmpty() -> path
            else -> null
        }
        val scheme = sourceUri?.substringBefore(':')?.lowercase()
        val isSmb = scheme == "smb"
        val isFtp = scheme == "ftp" || scheme == "sftp"
        val isHttp = scheme == "http" || scheme == "https"
        val isLocal = !path.isNullOrEmpty() && !isSmb && !isFtp && !isHttp
        val base = sourceUri?.substringBefore('?')?.lowercase() ?: ""
        val isHttpMkv = isHttp && (base.endsWith(".mkv") || base.endsWith(".mka") ||
            base.endsWith(".mk3d") || base.endsWith(".webm"))
        val isHttpMp4 = isHttp && (base.endsWith(".mp4") || base.endsWith(".mov") ||
            base.endsWith(".m4v") || base.endsWith(".m4a") || base.endsWith(".m4b") ||
            base.endsWith(".3gp"))
        val pathExt = path?.substringAfterLast('.', "")?.lowercase() ?: ""
        val isLocalMkv = isLocal && (pathExt == "mkv" || pathExt == "mka" || pathExt == "mk3d" || pathExt == "webm")
        val isLocalMp4 = isLocal && (pathExt == "mp4" || pathExt == "mov" || pathExt == "m4v" ||
            pathExt == "m4a" || pathExt == "m4b" || pathExt == "3gp")
        val smbExt = sourceUri?.substringBefore('?')?.substringAfterLast('.', "")?.lowercase() ?: ""
        val isSmbMkv = isSmb && (smbExt == "mkv" || smbExt == "mka" || smbExt == "mk3d" || smbExt == "webm")
        val isSmbMp4 = isSmb && (smbExt == "mp4" || smbExt == "mov" || smbExt == "m4v" ||
            smbExt == "m4a" || smbExt == "m4b" || smbExt == "3gp")
        val isFtpMkv = isFtp && (base.endsWith(".mkv") || base.endsWith(".mka") ||
            base.endsWith(".mk3d") || base.endsWith(".webm"))
        val isFtpMp4 = isFtp && (base.endsWith(".mp4") || base.endsWith(".mov") ||
            base.endsWith(".m4v") || base.endsWith(".m4a") || base.endsWith(".m4b") ||
            base.endsWith(".3gp"))
        Log.i(
            "MkvChapters",
            "probe: local=$isLocal($path) smb=$isSmb ftp=$isFtp http=$isHttp source=$sourceUri",
        )
        if (!isLocal && !isSmb && !isFtp && !isHttpMkv && !isHttpMp4) {
            // Unknown remote scheme (e.g. content://) - still probe local-like files
            // when a path is available, otherwise nothing to read.
            if (!isLocalMkv && !isLocalMp4 && isLocal) {
                // Fall through: extension-less local file - try both.
            } else if (!isLocal) return
        }
        Thread {
            try {
                val parsed: List<MkvChapters.Chapter> = when {
                    isLocalMp4 || isSmbMp4 || isHttpMp4 || isFtpMp4 -> {
                        val mp4: List<Mp4Chapters.Chapter> = when {
                            isLocal -> Mp4Chapters.parse(path!!)
                            isSmb -> Mp4Chapters.parseSmb(sourceUri!!, activity)
                            isFtp -> Mp4Chapters.parseFtp(sourceUri!!, activity)
                            else -> Mp4Chapters.parseHttp(sourceUri!!, headers, allowSelfSigned)
                        }
                        if (mp4.isNotEmpty()) mp4.map { MkvChapters.Chapter(it.title, it.startMs, it.endMs) }
                        else {
                            // Fallback to MKV parser for mislabelled files.
                            when {
                                isLocal -> MkvChapters.parse(path!!)
                                isSmb -> MkvChapters.parseSmb(sourceUri!!, activity)
                                isFtp -> MkvChapters.parseFtp(sourceUri!!, activity)
                                else -> MkvChapters.parseHttp(sourceUri!!, headers, allowSelfSigned)
                            }
                        }
                    }
                    isLocalMkv || isSmbMkv || isHttpMkv || isFtpMkv -> {
                        val mkv = when {
                            isLocal -> MkvChapters.parse(path!!)
                            isSmb -> MkvChapters.parseSmb(sourceUri!!, activity)
                            isFtp -> MkvChapters.parseFtp(sourceUri!!, activity)
                            else -> MkvChapters.parseHttp(sourceUri!!, headers, allowSelfSigned)
                        }
                        if (mkv.isNotEmpty()) mkv
                        else {
                            val mp4: List<Mp4Chapters.Chapter> = when {
                                isLocal -> Mp4Chapters.parse(path!!)
                                isSmb -> Mp4Chapters.parseSmb(sourceUri!!, activity)
                                isFtp -> Mp4Chapters.parseFtp(sourceUri!!, activity)
                                else -> Mp4Chapters.parseHttp(sourceUri!!, headers, allowSelfSigned)
                            }
                            mp4.map { MkvChapters.Chapter(it.title, it.startMs, it.endMs) }
                        }
                    }
                    isLocal -> {
                        // Extension-less or unknown local file - try MKV then MP4.
                        val mkv = MkvChapters.parse(path!!)
                        if (mkv.isNotEmpty()) mkv
                        else Mp4Chapters.parse(path).map { MkvChapters.Chapter(it.title, it.startMs, it.endMs) }
                    }
                    isSmb -> {
                        val mkv = MkvChapters.parseSmb(sourceUri!!, activity)
                        if (mkv.isNotEmpty()) mkv
                        else Mp4Chapters.parseSmb(sourceUri, activity).map { MkvChapters.Chapter(it.title, it.startMs, it.endMs) }
                    }
                    isFtp -> {
                        // Extension-less remote file - try MKV then MP4.
                        val mkv = MkvChapters.parseFtp(sourceUri!!, activity)
                        if (mkv.isNotEmpty()) mkv
                        else Mp4Chapters.parseFtp(sourceUri, activity).map { MkvChapters.Chapter(it.title, it.startMs, it.endMs) }
                    }
                    else -> {
                        val mkv = MkvChapters.parseHttp(sourceUri!!, headers, allowSelfSigned)
                        if (mkv.isNotEmpty()) mkv
                        else Mp4Chapters.parseHttp(sourceUri, headers, allowSelfSigned).map { MkvChapters.Chapter(it.title, it.startMs, it.endMs) }
                    }
                }
                Log.i("MkvChapters", "probe result: ${parsed.size} chapters")
                if (parsed.isNotEmpty()) {
                    chapters = parsed
                    handler.post { emit() }
                }
            } catch (e: Throwable) {
                Log.i("MkvChapters", "probe threw ${e.javaClass.simpleName}: ${e.message}")
                // Best-effort; never let it affect playback.
            }
        }.apply { isDaemon = true }.start()
    }

    init {
        playerView.player = player
        player.addListener(listener)
        playerView.keepScreenOn = true

        initialModeId = currentDisplay()?.mode?.modeId

        // Fire TV fix: lift the video SurfaceView above any dim layers the
        // framework inserts between dual SurfaceViews in the same window.
        // Combined with a transparent window background (set in MainActivity),
        // this lets the video show through - matching Nova Player's approach.
        (playerView.videoSurfaceView as? android.view.SurfaceView)
            ?.setZOrderMediaOverlay(true)

        methodChannel.setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
            when (call.method) {
                "open" -> {
                    try {
                        registerSpatialListenerOnce()
                        // Downmix-to-stereo: push the pref into the sink
                        // processor BEFORE the first audio format configures
                        // the chain (configure() reads it once per stream).
                        DreamRenderersFactory.audioDownmixProcessor.setEnabled(audioDownmixEnabled)
                        // Recreate the player when the decoder mode changed so
                        // renderers are rebuilt with the new MediaCodecSelector
                        // (the lambda reads prefs live on every query). Prefer the
                        // decoderMode arg passed straight through the channel
                        // (bootstrapped from prefs on the Dart side), falling back
                        // to a direct prefs read for older callers.
                        val currentMode = call.argument<String>("decoderMode")
                            ?.takeIf { it.isNotEmpty() }
                            ?: PlayerCodecs.decoderMode(activity)
                        // Issue #64: the TextureView/SurfaceView choice is fixed
                        // at view creation, so a setting toggle only fully applies
                        // from the next player screen. The codec-level request
                        // still applies live per open; log the mismatch so it
                        // is diagnosable from logcat.
                        val toneMapNow = HwSdrToneMap.isEnabled(activity)
                        if (toneMapNow != textureBacked) {
                            Log.i(
                                "ExoPlayerView",
                                "hwSdrToneMap setting is now $toneMapNow but this view is " +
                                    "${if (textureBacked) "TextureView" else "SurfaceView"}-backed; " +
                                    "the surface switch applies on the next player screen",
                            )
                        }
                        if (currentMode != lastDecoderMode) {
                            val previousMode = lastDecoderMode
                            Log.i("ExoPlayerView", "Decoder mode changed: $lastDecoderMode -> $currentMode (from open channel), recreating player.")
                            // Build the replacement BEFORE releasing the current
                            // one: if createPlayer() throws (extension/renderer
                            // construction failure, OOM - most likely exactly
                            // when a device is already struggling to decode,
                            // which is when the software-fallback path forces
                            // this exact recreation), the old player is still
                            // alive and attached, so playback degrades to "mode
                            // switch didn't apply this time" instead of every
                            // future play/pause/seek call hitting a released
                            // player with no recovery.
                            val newPlayer = try {
                                createPlayer()
                            } catch (e: Exception) {
                                Log.e(
                                    "ExoPlayerView",
                                    "createPlayer() failed while switching to decoder mode " +
                                        "$currentMode; keeping existing player",
                                    e,
                                )
                                // createPlayer() sets lastDecoderMode as its first
                                // step, so a failure partway through construction
                                // can leave it pointing at the mode that never
                                // actually took effect - revert it so a later
                                // open() retries the recreation instead of
                                // wrongly believing it already matches.
                                lastDecoderMode = previousMode
                                null
                            }
                            if (newPlayer != null) {
                                player.removeListener(listener)
                                player.release()
                                player = newPlayer
                                player.addListener(listener)
                                playerView.player = player
                            }
                        } else {
                            Log.i("ExoPlayerView", "Decoder mode unchanged: $currentMode, no player recreation.")
                        }
                      val path = call.argument<String>("path")
                      val uri = call.argument<String>("uri")
                      val subtitleUri = call.argument<String>("subtitleUri")
                      // Drop any VobSub index left over from a previous file. It is
                      // only ever populated by buildSideloadSubtitleConfig below, and
                      // a stale one would silently pair the wrong descriptor with the
                      // next file's payload.
                      VobSubInitializationData.clear()
                    val startMs = call.argument<Number>("startPositionMs")?.toLong() ?: 0L
                    // HTTP request headers for this media item (e.g. WebDAV
                    // Basic auth). Media3 removed per-MediaItem headers; they
                    // now live on the HttpDataSource factory, which clearAndSet's
                    // them - so always call, clearing when empty.
                    val headers: Map<String, String> =
                        call.argument<Map<String, String>>("headers") ?: emptyMap()
                    httpDataSourceFactory.setDefaultRequestProperties(headers)
                    // Self-signed WebDAV servers: swap in the trust-all client.
                    val allowSelfSigned = call.argument<Boolean>("allowSelfSigned") ?: false
                    httpDataSourceFactory.setPermissive(allowSelfSigned)
                    // Reading language (Nova-style auto-select): the derived
                    // preferred text language for Media3. Empty / "system" = no
                    // preference (Media3 keeps its default non-selection of
                    // non-forced subtitles).
                    val readingLanguage = call.argument<String>("readingLanguage")
                        ?.trim()
                        ?.takeIf { it.isNotEmpty() && !it.equals("system", true) }
                        ?: null
                    // A new media item: allow DV P5 rejection to fire again if
                    // this one is also Profile 5 on a DV-less device.
                    dvRejectionShown = false
                    hdr10PlusContent = false
                    hdr10Content = false
                    hdrProbesDone = false
                    hdrProbesCompleted = 0
                    // Per-open state for the hardware SDR tone-map request
                    // (issue #55): the next codec decides again whether it
                    // gets the request, and the previous codec's output
                    // transfer must not be reported for this file.
                    HwSdrToneMap.reset()
                    chapters = emptyList()
                    currentVideoDecoderName = null
                    currentAudioDecoderName = null
                    probesFired = true
                    pendingProbes = null
                    openGeneration++
                    // Capture the source URI scheme so the ⓘ info sheet can
                    // label the source ("Local" / "SMB" / "WebDAV" / etc.).
                    val resolvedUri = when {
                        !uri.isNullOrEmpty() -> android.net.Uri.parse(uri)
                        path != null -> schemeOrFileUri(path!!)
                        else -> null
                    }
                    currentUriScheme = resolvedUri?.scheme?.lowercase() ?: ""
                    // Reset any pinch-zoom from a previous session.
                    playerView.zoomScale = 1f
                    playerView.applyForced()
                    val mediaItem = MediaItem.Builder()
                        .apply {
                            when {
                                !uri.isNullOrEmpty() -> setUri(android.net.Uri.parse(uri))
                                path != null -> setUri(schemeOrFileUri(path!!))
                                else -> {
                                    result.error("bad_args", "Missing path or uri", null)
                                    return@setMethodCallHandler
                                }
                            }
                        }
                        .apply {
                            // Subtitle candidates: explicit subtitleUri wins,
                            // then external subtitles from the server (Jellyfin),
                            // then auto-paired siblings next to the video file.
                            // For SAF bookmarked folders the path is `tree:<id>/...`
                            // (synthetic, not a real File) - resolve via DocumentFile.
                            // For files opened from a bookmarked folder the VideoItem
                            // carries a `content://com.android.externalstorage.documents`
                            // tree URI (child.uri) instead of the synthetic `tree:`.
                            val isTreePath = path != null && path.startsWith("tree:")
                            val contentTreeUriString = when {
                                !uri.isNullOrEmpty() && uri.startsWith("content://com.android.externalstorage.documents") -> uri
                                path != null && path.startsWith("content://com.android.externalstorage.documents") -> path
                                else -> null
                            }
                            val treeSubtitleEntries: List<Pair<Uri, String>> = when {
                                subtitleUri.isNullOrEmpty() && isTreePath -> findTreeSiblingSubtitleEntries(path!!)
                                subtitleUri.isNullOrEmpty() && contentTreeUriString != null -> findContentTreeSiblingEntries(contentTreeUriString)
                                else -> emptyList()
                            }
                            val paired: List<File> = if (subtitleUri.isNullOrEmpty() && path != null && !isTreePath) {
                                SubtitleFormats.findSiblingSubtitles(path)
                            } else {
                                emptyList()
                            }
                            val localCandidates = if (subtitleUri.isNullOrEmpty()) {
                                paired
                            } else if (subtitleUri.startsWith("smb://") ||
                                       subtitleUri.startsWith("http://") ||
                                       subtitleUri.startsWith("https://") ||
                                       subtitleUri.startsWith("content://") ||
                                       subtitleUri.startsWith("file://")) {
                                // Remote subtitle URI (SMB, WebDAV, HTTP) - pass
                                // as-is, not wrapped in File().
                                emptyList()
                            } else {
                                listOf(File(subtitleUri))
                            }
                            android.util.Log.i(
                                "DreamSub",
                                "OPEN path=$path subtitleUri=$subtitleUri " +
                                    "paired=${paired.map { it.name }} " +
                                    "local=${localCandidates.map { it.name }}",
                            )
                            // External subtitles from the server (e.g. Jellyfin
                            // DeliveryUrl). These are remote HTTP URLs.
                            val rawExternalSubs =
                                call.argument<List<Map<String, Any>>>("externalSubtitles")
                            val externalConfigs = rawExternalSubs?.mapNotNull { entry ->
                                val url = entry["uri"] as? String ?: return@mapNotNull null
                                if (url.isEmpty()) return@mapNotNull null
                                val label = entry["label"] as? String ?: "Track"
                                val language = entry["language"] as? String ?: ""
                                val mimeType = entry["mimeType"] as? String
                                    ?: "application/x-subrip"
                                val isDefault = entry["isDefault"] as? Boolean == true
                                MediaItem.SubtitleConfiguration.Builder(
                                    android.net.Uri.parse(url),
                                )
                                    .setMimeType(mimeType)
                                    .setLanguage(language)
                                    .setRoleFlags(C.ROLE_FLAG_SUBTITLE)
                                    .setLabel(label)
                                    .setSelectionFlags(
                                        if (isDefault) C.SELECTION_FLAG_DEFAULT else 0,
                                    )
                                    .build()
                            } ?: emptyList()

                            // Local subtitles (siblings or explicit local subtitleUri).
                            val localConfigs = localCandidates.mapIndexedNotNull { i, sub ->
                                buildSideloadSubtitleConfig(activity, Uri.fromFile(sub), sub.name)
                                    ?.setSelectionFlags(
                                        if (i == 0) C.SELECTION_FLAG_DEFAULT else 0,
                                    )
                                    ?.build()
                            }
                            // SAF tree subtitles (bookmarked folders, Shield/Galaxy SAF).
                            val treeConfigs = treeSubtitleEntries.mapIndexedNotNull { i, entry ->
                                val (uri, name) = entry
                                buildSideloadSubtitleConfig(activity, uri, name)
                                    ?.setSelectionFlags(
                                        if (i == 0) C.SELECTION_FLAG_DEFAULT else 0,
                                    )
                                    ?.build()
                            }
                            // Remote explicit subtitleUri (smb://, http://, content://, file://).
                            val remoteExplicitConfig = if (!subtitleUri.isNullOrEmpty() &&
                                localCandidates.isEmpty()
                            ) {
                                val ext = subtitleUri.substringAfterLast('.', "srt")
                                val mimeType = SubtitleFormats.mimeTypeFor("file.$ext")
                                val rawUri = android.net.Uri.parse(subtitleUri)
                                // content:// / file:// from CX / system picker need
                                // to be copied to a UTF-8 cache file so Media3 can
                                // read them reliably (CX's SMB content provider
                                // isn't directly readable by ExoPlayer's DataSource).
                                val finalUri = if (subtitleUri.startsWith("content://") ||
                                    subtitleUri.startsWith("file://")) {
                                    SubtitleFormats.toUtf8(activity, rawUri)
                                } else {
                                    rawUri
                                }
                                val explicitName = subtitleUri.substringAfterLast('/')
                                // Real file name when the source exposes one
                                // (downloaded subs, "Load subtitle file…");
                                // fall back to a neutral label for provider
                                // URIs (content://) with no readable name.
                                val explicitLabel = if (explicitName.contains('.')) {
                                    SubtitleFormats.labelFromFileName(subtitleUri)
                                } else {
                                    "Subtitle"
                                }
                                listOf(
                                    MediaItem.SubtitleConfiguration.Builder(finalUri)
                                        .setMimeType(mimeType)
                                        .setRoleFlags(C.ROLE_FLAG_SUBTITLE)
                                        .setLabel(explicitLabel)
                                        .setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
                                        .build(),
                                )
                            } else {
                                emptyList()
                            }
                            val allConfigs = localConfigs + treeConfigs + remoteExplicitConfig + externalConfigs
                            if (allConfigs.isNotEmpty()) {
                                currentSubtitle = if (localCandidates.isNotEmpty()) {
                                    localCandidates.first().absolutePath to
                                        SubtitleFormats.labelFromFileName(
                                            localCandidates.first().name,
                                        )
                                } else if (treeSubtitleEntries.isNotEmpty()) {
                                    treeSubtitleEntries.first().first.toString() to
                                        SubtitleFormats.labelFromFileName(
                                            treeSubtitleEntries.first().second,
                                        )
                                } else {
                                    val first = rawExternalSubs?.firstOrNull()
                                    (first?.get("uri") as? String ?: "") to
                                        (first?.get("label") as? String ?: "Track")
                                }
                                setSubtitleConfigurations(allConfigs)
                            } else {
                                currentSubtitle = null
                            }
                        }
                        .build()
                    player.setMediaItem(mediaItem)
                    applyReadingLanguage(readingLanguage)
                    // Picture controls (Media3 GL video effects): the filename
                    // hint (`pictureEffectsArmed`) only says the user WANTS the
                    // pipeline. It is NOT applied before prepare() anymore:
                    // arming there creates the GL pipeline up front, and once
                    // it exists the decoder frames go through GL even with an
                    // empty effect list - the native HDR/DV dataspace is lost
                    // and the picture washes out to SDR (seen when a
                    // continue-watching entry lost its hdrHint and looked SDR
                    // at open). Instead the pipeline is engaged lazily in
                    // enforcePictureEffectsHdrGate(), only once the REAL video
                    // format is known to be SDR - HDR/DV never engages it and
                    // keeps the direct decoder→SurfaceView passthrough.
                    pictureEffectsArmed = call.argument<Boolean>("pictureEffectsArmed") == true
                    pictureEffectsEngaged = false
                    picBrightness = (call.argument<Number>("pictureBrightness")?.toFloat() ?: 0f).coerceIn(-100f, 100f)
                    picContrast = (call.argument<Number>("pictureContrast")?.toFloat() ?: 0f).coerceIn(-100f, 100f)
                    picSaturation = (call.argument<Number>("pictureSaturation")?.toFloat() ?: 0f).coerceIn(-100f, 100f)
                    player.prepare()
                    if (startMs > 0L) player.seekTo(startMs)
                    player.play()
                    // Background playback: wrap the player in a media session
                    // + foreground-service notification from the first open.
                    PlaybackManager.attach(activity, player)
                    PlaybackManager.setTitle(
                        call.argument<String>("title")
                            ?: uri?.substringAfterLast('/')
                            ?: path?.substringAfterLast('/'),
                    )
                    subtitleOn = currentSubtitle != null
                    // Remote sources: DEFER HDR/chapter probes until STATE_READY.
                    // Firing them at prepare() opened 2–3 extra SMB sessions
                    // (MediaExtractor + chapter walk) that raced the ring fill
                    // and made SMB startup take far longer than MPV's single
                    // SmbHttpProxy stream. Local files still probe immediately.
                    // Same trap as probeChapters: SMB arrives in `path`, not
                    // `uri`. Testing only `uri` made remoteProbe false for
                    // every SMB file, so its probes fired at prepare() instead
                    // of being deferred to STATE_READY - the extra SMB sessions
                    // this deferral exists to avoid.
                    val probeSource = when {
                        !uri.isNullOrEmpty() -> uri
                        !path.isNullOrEmpty() -> path
                        else -> null
                    }
                    val remoteProbe = probeSource?.startsWith("smb://", ignoreCase = true) == true ||
                        probeSource?.startsWith("http://", ignoreCase = true) == true ||
                        probeSource?.startsWith("https://", ignoreCase = true) == true ||
                        probeSource?.startsWith("ftp://", ignoreCase = true) == true ||
                        probeSource?.startsWith("sftp://", ignoreCase = true) == true
                    if (remoteProbe) {
                        // Defer chapters to STATE_READY so the main playback
                        // session is established first. Running them at open()
                        // raced the ring fill and (with libsmb2) could fail
                        // because the NAS rejected the extra concurrent session.
                        pendingProbes = Triple(path, uri, headers)
                        pendingProbesSelfSigned = allowSelfSigned
                        pendingProbesGeneration = openGeneration
                        probesFired = false
                    } else {
                        pendingProbes = null
                        probesFired = true
                        probeHdr10Plus(path, uri, headers)
                        probeHdr10(path, uri, headers)
                        probeChapters(path, uri, headers, allowSelfSigned)
                    }
                    result.success(null)
                    } catch (e: Exception) {
                        Log.e("ExoPlayerView", "open failed", e)
                        result.error("open_failed", e.message, e.stackTraceToString())
                    }
                }
                "play" -> {
                    player.play()
                    result.success(null)
                }
                "pause" -> {
                    player.pause()
                    result.success(null)
                }
                "seekTo" -> {
                    val ms = call.argument<Number>("positionMs")?.toLong() ?: 0L
                    player.seekTo(ms)
                    result.success(null)
                }
                "setVolume" -> {
                    val volume = call.argument<Number>("volume")?.toFloat() ?: 1f
                    player.volume = volume.coerceIn(0f, 1f)
                    result.success(null)
                }
                "setMuted" -> {
                    val muted = call.argument<Boolean>("muted") ?: false
                    player.volume = if (muted) 0f else 1f
                    result.success(null)
                }
                "getAudioTracks" -> {
                    result.success(buildAudioTracks())
                }
                // Pushes a fresh snapshot to the event stream and returns the
                // current state. Dart uses it after a background/foreground
                // cycle to detect whether the platform view was recreated
                // (player reset to IDLE) so it can reopen the media.
                "getState" -> {
                    emit()
                    result.success(stateMap())
                }
                // Playback stats HUD: raw engine telemetry for the Dart side
                // to poll once per second while the HUD is open. Field names
                // are pinned against media3-exoplayer 1.10.1 DecoderCounters
                // (renderedOutputBufferCount / droppedBufferCount).
                "getStats" -> {
                    val dc = player.videoDecoderCounters
                    val vf = player.videoFormat
                    val af = player.audioFormat
                    val size = player.videoSize
                    result.success(
                        mapOf(
                            "videoWidth" to
                                (size.width.takeIf { it > 0 }),
                            "videoHeight" to
                                (size.height.takeIf { it > 0 }),
                            "videoFps" to vf?.frameRate,
                            // Format bitrate is BITS per second.
                            "videoBitrate" to vf?.bitrate,
                            "audioBitrate" to af?.bitrate,
                            // Issue #71: MediaInfo-style info sheet fields.
                            "audioSampleRate" to af?.sampleRate,
                            "audioChannels" to af?.channelCount,
                            "renderedOutputBufferCount" to
                                dc?.renderedOutputBufferCount,
                            "droppedBufferCount" to
                                (dc?.droppedBufferCount ?: 0),
                            "playbackSpeed" to player.playbackParameters.speed,
                            "positionMs" to player.currentPosition,
                            "durationMs" to
                                (if (player.duration == C.TIME_UNSET)
                                    0L else player.duration),
                        )
                    )
                }
                "setAudioTrack" -> {
                    val index = call.argument<Number>("index")?.toInt() ?: -1
                    selectAudioTrack(index)
                    result.success(null)
                }
                "setPictureAdjustments" -> {
                    // Live picture controls (brightness/contrast/saturation,
                    // -100…100). No-op for HDR/DV content: applyPictureEffects
                    // keeps the direct passthrough path there.
                    picBrightness = (call.argument<Number>("brightness")?.toFloat() ?: 0f).coerceIn(-100f, 100f)
                    picContrast = (call.argument<Number>("contrast")?.toFloat() ?: 0f).coerceIn(-100f, 100f)
                    picSaturation = (call.argument<Number>("saturation")?.toFloat() ?: 0f).coerceIn(-100f, 100f)
                    if (pictureEffectsArmed) {
                        applyPictureEffects("setPictureAdjustments")
                    } else {
                        Log.i("ExoPlayerView", "setPictureAdjustments ignored: effect pipeline not armed for this content")
                    }
                    result.success(null)
                }
                "setSubtitles" -> {
                    val on = call.argument<Boolean>("on") ?: true
                    setSubtitles(on)
                    result.success(null)
                }
                "getSubtitleTracks" -> {
                    result.success(buildSubtitleTracks())
                }
                "setSubtitleTrack" -> {
                    val index = call.argument<Number>("index")?.toInt() ?: -1
                    selectSubtitleTrack(index)
                    result.success(null)
                }
                "setSubtitleStyle" -> {
                    applySubtitleStyle(
                        (call.argument<Number>("size")?.toDouble()) ?: 1.0,
                        call.argument<Number>("color")?.toInt() ?: 0xFFFFFFFF.toInt(),
                        call.argument<Number>("bg")?.toInt() ?: 0x80000000.toInt(),
                        call.argument<String>("edge") ?: "outline",
                        call.argument<String>("font") ?: "system",
                        (call.argument<Number>("delayMs")?.toLong()) ?: 0L,
                        (call.argument<Number>("vPos")?.toInt()) ?: 20,
                        (call.argument<Number>("bgOpacity")?.toInt()) ?: 128,
                        call.argument<String>("fontPath"),
                    )
                    result.success(null)
                }
                "setResizeMode" -> {
                    applyFitMode(call.argument<Number>("mode")?.toInt() ?: 0)
                    result.success(null)
                }
                "setNowPlayingArtwork" -> {
                    // TMDB poster for the lock screen / system media card. The
                    // manager downloads it off the main thread and invalidates
                    // the request if another video opens first.
                    PlaybackManager.setArtwork(activity, call.argument<String>("url"))
                    result.success(null)
                }
                "setNowPlayingArtworkData" -> {
                    // Embedded cover art BYTES (audio files carry their art in
                    // the file itself - no URL to fetch).
                    PlaybackManager.setArtworkData(activity, call.argument<ByteArray>("data"))
                    result.success(null)
                }
                "setNowPlayingTitle" -> {
                    // Replaces the raw file name used at open() with the
                    // resolved TMDB/provider title (plus episode identity).
                    PlaybackManager.setTitle(call.argument<String>("title"))
                    result.success(null)
                }
                "setSpeed" -> {
                    val speed = (call.argument<Number>("speed")?.toDouble() ?: 1.0)
                        .toFloat()
                        .coerceIn(0.25f, 4f)
                    player.setPlaybackSpeed(speed)
                    result.success(null)
                }
                "setRepeatMode" -> {
                    // 0 = off, 1 = repeat one, 2 = repeat all (single item:
                    // same as off; Dart drives folder loops).
                    when (call.argument<Number>("mode")?.toInt() ?: 0) {
                        1 -> player.repeatMode = Player.REPEAT_MODE_ONE
                        2 -> player.repeatMode = Player.REPEAT_MODE_ALL
                        else -> player.repeatMode = Player.REPEAT_MODE_OFF
                    }
                    result.success(null)
                }
                "setAudioOnlyPip" -> {
                    audioOnlyPip = call.argument<Boolean>("audioOnly") == true
                    result.success(null)
                }
                "enterPip" -> {
                    enterPip()
                    result.success(null)
                }
                "setAudioDelay" -> {
                    // Manual A/V sync: positive = audio later. Dynamic - the
                    // processor retunes without reconfiguring the sink.
                    DreamRenderersFactory.audioDelayProcessor.setDelayMs(
                        call.argument<Number>("ms")?.toLong() ?: 0L,
                    )
                    result.success(null)
                }
                "setBrightness" -> {
                    val brightness = call.argument<Number>("brightness")?.toFloat() ?: 0.5f
                    val params = activity.window.attributes
                    // -1 = restore system default (BRIGHTNESS_OVERRIDE_NONE).
                    params.screenBrightness = if (brightness < 0)
                        android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    else
                        brightness.coerceIn(0f, 1f)
                    activity.window.attributes = params
                    result.success(null)
                }
                "getBrightness" -> {
                    val b = activity.window.attributes.screenBrightness
                    result.success(if (b < 0) 0.5f else b)
                }
                "getSystemVolume" -> {
                    val am = activity.getSystemService(Context.AUDIO_SERVICE)
                            as android.media.AudioManager
                    val maxVol = am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
                        .toFloat()
                    val curVol = am.getStreamVolume(android.media.AudioManager.STREAM_MUSIC)
                        .toFloat()
                    result.success(if (maxVol > 0) curVol / maxVol else 1f)
                }
                "setSystemVolume" -> {
                    val volume = call.argument<Number>("volume")?.toFloat() ?: 1f
                    val am = activity.getSystemService(Context.AUDIO_SERVICE)
                            as android.media.AudioManager
                    val maxVol = am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
                    val target = Math.round(volume.coerceIn(0f, 1f) * maxVol).toInt()
                    am.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, target, 0)
                    result.success(null)
                }
                "setAudioBoost" -> {
                    val boost = call.argument<Number>("boost")?.toFloat() ?: 1.0f
                    audioBoost = boost.coerceIn(1.0f, 2.0f)
                    // Gesture-rate path: the volume gesture pushes a new value
                    // on every frame it changes. The gain is a parameter write
                    // on the sink processor, so nothing is rebuilt and the
                    // limiter's envelope keeps running across the drag (issue
                    // #41: rebuilding the chain per frame reset the envelope,
                    // which is why dialogue returned while dragging and
                    // vanished after release).
                    applyBoostGain()
                    emit()
                    result.success(null)
                }
                "setNightMode" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    nightModeEnabled = enabled
                    activity.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                        .edit().putBoolean("flutter.dreamplayer.nightMode", enabled).apply()
                    applyAudioEffects()
                    emit()
                    result.success(null)
                }
                "setBassBoost" -> {
                    val level = (call.argument<Number>("level")?.toInt() ?: 0).coerceIn(0, 3)
                    bassBoostLevel = level
                    activity.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                        .edit().putInt("flutter.dreamplayer.bassBoost", level).apply()
                    applyAudioEffects()
                    emit()
                    result.success(null)
                }
                "setAudioDownmix" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    audioDownmixEnabled = enabled
                    activity.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                        .edit().putBoolean("flutter.dreamplayer.audioDownmix", enabled).apply()
                    // The output channel count is fixed when the sink
                    // configures the chain, so this applies on the next track
                    // change / open; the processor reads it in configure().
                    DreamRenderersFactory.audioDownmixProcessor.setEnabled(enabled)
                    emit()
                    result.success(null)
                }
                "captureFrame" -> captureFrame(result)
                "saveFrame" -> saveFrame(call, result)
                "setAc3VolumeConfig" -> {
                    Ac3Encoder.setVolumeConfig(
                        allDb = call.argument<Number>("allDb")?.toFloat() ?: 0f,
                        allMuted = call.argument<Boolean>("allMuted") == true,
                        frontDb = call.argument<Number>("frontDb")?.toFloat() ?: 0f,
                        frontMuted = call.argument<Boolean>("frontMuted") == true,
                        centerDb = call.argument<Number>("centerDb")?.toFloat() ?: 0f,
                        centerMuted = call.argument<Boolean>("centerMuted") == true,
                        surroundDb = call.argument<Number>("surroundDb")?.toFloat() ?: 0f,
                        surroundMuted = call.argument<Boolean>("surroundMuted") == true,
                    )
                    result.success(null)
                }
                "setUpscale" -> {
                    // MetalFX upscaling is iOS-only (AetherEngine stage #846);
                    // Media3 renders at native resolution. Answer so the queued
                    // call can never surface as MissingPluginException.
                    Log.d("ExoPlayerView", "setUpscale: ignored on Android (iOS-only)")
                    result.success(null)
                }
                "setZoom" -> {
                    val scale = (call.argument<Number>("scale")?.toDouble() ?: 1.0)
                        .toFloat()
                        .coerceIn(1.0f, 3.0f)
                    playerView.zoomScale = scale
                    playerView.applyForced()
                    result.success(null)
                }
                "dispose" -> {
                    stopPositionTicker()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                sink = events
                emit()
                updatePositionTicker()
            }

            override fun onCancel(arguments: Any?) {
                sink = null
                stopPositionTicker()
            }
        })
    }

    private fun updatePositionTicker() {
        if (sink == null) return
        if (player.isPlaying && positionTicker == null) {
            positionTicker = object : Runnable {
                override fun run() {
                    emit()
                    if (player.isPlaying) {
                        handler.postDelayed(this, 250)
                    }
                }
            }
            handler.postDelayed(positionTicker!!, 250)
        } else if (!player.isPlaying) {
            stopPositionTicker()
        }
    }

    private fun stopPositionTicker() {
        positionTicker?.let { handler.removeCallbacks(it) }
        positionTicker = null
    }

    /// Flat list of the current audio tracks (one entry per format), for the
    /// audio-track picker. `index` is the flat index used by `setAudioTrack`.
    private fun buildAudioTracks(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        var flat = 0
        val playingAudio = player.audioFormat
        for (group in player.currentTracks.groups) {
            if (group.type != C.TRACK_TYPE_AUDIO || !group.isSupported) continue
            val trackGroup = group.mediaTrackGroup
            for (i in 0 until trackGroup.length) {
                val f = trackGroup.getFormat(i)
                val map = HashMap<String, Any?>()
                map["index"] = flat
                map["language"] = f.language
                map["codecs"] = f.codecs
                map["mime"] = f.sampleMimeType
                map["channels"] = f.channelCount
                map["bitrate"] = f.bitrate
                map["label"] = f.label
                map["selected"] = group.isSelected &&
                    (trackGroup.length == 1 || playingAudio === f)
                out.add(map)
                flat++
            }
        }
        return out
    }

    private fun selectAudioTrack(flatIndex: Int) {
        var flat = 0
        var override: TrackSelectionOverride? = null
        for (group in player.currentTracks.groups) {
            if (group.type != C.TRACK_TYPE_AUDIO || !group.isSupported) continue
            val trackGroup = group.mediaTrackGroup
            for (i in 0 until trackGroup.length) {
                if (flat == flatIndex) {
                    override = TrackSelectionOverride(trackGroup, i)
                }
                flat++
            }
        }
        if (override == null) return
        val params = player.trackSelectionParameters
            .buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            .setOverrideForType(override)
            .build()
        player.setTrackSelectionParameters(params)
    }

    /// Turns text (subtitle) rendering on/off. Works for both embedded
    /// container tracks (PGS/DVB/CEA/SRT in MKV/MP4) and sideloaded sidecar
    /// subtitles - Media3 surfaces both as text track groups.
    /// Builds a configuration for a sideloaded subtitle.
    ///
    /// VobSub is a two-file format: `Name.idx` is the descriptor (timings,
    /// palette, canvas size) and `Name.sub` is the raw MPEG-PS bitmap payload.
    /// Media3 wants the payload as the sample URI, `application/vobsub` as the
    /// MIME, and the `.idx` out-of-band - it cannot ride in
    /// `SubtitleConfiguration` in 1.10.x, so it goes via
    /// [VobSubInitializationData] for [DreamSubtitleParserFactory] to pick up.
    ///
    /// Everything else is normalised to UTF-8 first. [SubtitleFormats.toUtf8]
    /// now refuses binary and oversized input, which is what OOM-killed the app
    /// when a 19 MB VobSub `.sub` was decoded as CP1252 (issue #44).
    /// Builds a configuration for a sideloaded subtitle, or null when the file
    /// is one this engine cannot play.
    ///
    /// **VobSub is declined on the Media3 engine on purpose.** A `.idx`/`.sub`
    /// pair is a valid subtitle, but Media3's `VobsubParser` only accepts
    /// Matroska `S_VOBSUB` framing (a bare run of DVD subtitle packets). A
    /// sidecar `.sub` is a whole MPEG-Program-Stream with each cue fragmented
    /// across several PES frames, and the parser contract has no way to feed
    /// those packets in. Emitting the track anyway produced a track that is
    /// selectable but permanently blank, which is worse than not offering it.
    ///
    /// The libmpv engine renders these correctly (see the reporter's own report
    /// on issue #44), so declining here sends those users where it works. No
    /// other engine-level player handles them either: nextplayer whitelists
    /// srt/ssa/ass/vtt/ttml, Nova uses its own FFmpeg core, and Just Player
    /// types `.idx` as SubRip and shows nothing.
    ///
    /// Everything else is normalised to UTF-8 first. [SubtitleFormats.toUtf8]
    /// refuses binary and oversized input, which is what OOM-killed the app when
    /// a 19 MB VobSub `.sub` was charset-decoded as CP1252.
    private fun buildSideloadSubtitleConfig(
        context: Context,
        uri: Uri,
        name: String,
    ): MediaItem.SubtitleConfiguration.Builder? {
        if (SubtitleFormats.isVobSubIndex(name)) {
            android.util.Log.i(
                "DreamSub",
                "declining VobSub sidecar on Media3 (idx=$name); play on the MPV engine",
            )
            return null
        }

        val mime = SubtitleFormats.mimeTypeFor(name)
        val normalised = SubtitleFormats.toUtf8(context, uri)
        return MediaItem.SubtitleConfiguration.Builder(normalised)
            .setMimeType(mime)
            .setLanguage(SubtitleFormats.languageFromFileName(name))
            .setRoleFlags(C.ROLE_FLAG_SUBTITLE)
            .setLabel(SubtitleFormats.labelFromFileName(name))
    }

    private fun setSubtitles(on: Boolean) {
        subtitleOn = on
        val builder = player.trackSelectionParameters.buildUpon()
        if (on) {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
            val textGroup = player.currentTracks.groups
                .firstOrNull { it.type == C.TRACK_TYPE_TEXT && it.isSupported }
            if (textGroup != null) {
                builder
                    .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                    .setOverrideForType(TrackSelectionOverride(textGroup.mediaTrackGroup, 0))
            }
        } else {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
        }
        player.setTrackSelectionParameters(builder.build())
    }

    /// Nova-style reading-language auto-select: sets Media3's preferred text
    /// language so the engine auto-selects a matching subtitle track (embedded
    /// or sideloaded) on prepare. `null`/empty clears the preference (Media3
    /// then keeps its default of not auto-selecting non-forced subtitles).
    private fun applyReadingLanguage(language: String?) {
        val builder = player.trackSelectionParameters.buildUpon()
        builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
        if (language.isNullOrEmpty()) {
            builder.setPreferredTextLanguage(null)
        } else {
            builder.setPreferredTextLanguage(language)
        }
        player.setTrackSelectionParameters(builder.build())
    }

    /// Flat list of the current subtitle tracks (embedded + sideloaded), one
    /// entry per format, for the subtitle picker. `index` is the flat index
    /// used by [selectSubtitleTrack].
    private fun buildSubtitleTracks(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        var flat = 0
        for (group in player.currentTracks.groups) {
            if (group.type != C.TRACK_TYPE_TEXT || !group.isSupported) continue
            val trackGroup = group.mediaTrackGroup
            for (i in 0 until trackGroup.length) {
                val f = trackGroup.getFormat(i)
                val map = HashMap<String, Any?>()
                map["index"] = flat
                map["language"] = f.language
                map["label"] = f.label
                map["codecs"] = f.codecs
                map["mime"] = f.sampleMimeType
                map["sideloaded"] = MimeTypes.APPLICATION_MEDIA3_CUES == f.sampleMimeType
                map["selected"] = group.isSelected
                out.add(map)
                flat++
            }
        }
        return out
    }

    /// Selects the subtitle track at [flatIndex]; -1 turns subtitles off.
    private fun selectSubtitleTrack(flatIndex: Int) {
        val builder = player.trackSelectionParameters.buildUpon()
        if (flatIndex < 0) {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            subtitleOn = false
            player.setTrackSelectionParameters(builder.build())
            return
        }
        var flat = 0
        var override: TrackSelectionOverride? = null
        for (group in player.currentTracks.groups) {
            if (group.type != C.TRACK_TYPE_TEXT || !group.isSupported) continue
            val trackGroup = group.mediaTrackGroup
            for (i in 0 until trackGroup.length) {
                if (flat == flatIndex) {
                    override = TrackSelectionOverride(trackGroup, i)
                }
                flat++
            }
        }
        if (override == null) return
        builder
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
            .setOverrideForType(override)
        subtitleOn = true
        player.setTrackSelectionParameters(builder.build())
    }

    /// Display name of the sideloaded subtitle format, for the chip / sheet.
    private fun subtitleFormat(uri: String): String {
        return when (SubtitleFormats.mimeTypeFor(uri)) {
            MimeTypes.TEXT_SSA -> "SSA/ASS"
            MimeTypes.TEXT_VTT -> "WebVTT"
            MimeTypes.APPLICATION_TTML -> "TTML"
            SubtitleFormats.MIME_SAMI -> "SAMI"
            SubtitleFormats.MIME_MICRODVD -> "MicroDVD"
            SubtitleFormats.MIME_MPL2 -> "MPL2"
            else -> "SRT"
        }
    }

    /// Requests HDR headroom from the display pipeline (Android 13+). On
    /// OnePlus/OxygenOS the display's HDR mode only engages when the WINDOW
    /// asks for headroom: with the default the panel keeps the SDR UI undimmed
    /// and squeezes PQ highlights, so bright HDR skies clip flat to white.
    /// `Window.setDesiredHdrHeadroom` puts the request on the activity's window
    /// layer - Nova does exactly this (its dump shows `desired hdr/sdr
    /// ratio=5.0` on the PlayerActivity window layer with the SDR UI dimmed to
    /// ~0.68, while the SurfaceView API puts the ratio on the video layer where
    /// OPLUS ignores it for the EDR ramp; verified on-device with the HDR10+
    /// "lake" test clip).
    ///
    /// The window must ALSO be switched to `COLOR_MODE_HDR`. Nova calls
    /// `window.setColorMode(COLOR_MODE_HDR)` the moment HDR capabilities are
    /// detected, and OPLUS gates the headroom/EDR ramp on the window layer
    /// actually being in HDR color mode - Nova's window layer is DISPLAY_P3
    /// (0x188a0000) with the ratio; ours stayed at the default V0_SRGB until
    /// this was added, which is why the headroom call alone had no visible
    /// effect on the "lake" clip.
    ///
    /// Finally the video surface's dataspace is set CONSUMER-side via
    /// `SurfaceControl.Transaction.setDataSpace` (Nova's `setSurfaceDataSpace`).
    /// Without it, OPLUS HWC reports `UNSUPPORTDATASPACE` for the BT2020_PQ
    /// layer and SF falls back to client composition, which never engages the
    /// EDR boost - the `current hdr/sdr ratio` stays 1.0 (verified in dumpsys:
    /// Nova's video layer is device-composited with the ratio ramping at 1.468;
    /// ours was `forceClientComposition=true clientType=UNSUPPORTDATASPACE` and
    /// stuck at 1.0 until this call).
    /// `Window.getDesiredHdrHeadroom`/`setDesiredHdrHeadroom` are API 31+. The
    /// guards keep the call off pre-S devices even if the outer TIRAMISU gate
    /// is ever relaxed, and the NoSuchMethodError catch covers vendor ROMs that
    /// report a high SDK_INT but ship a stripped Window class (2026-11-06 crash
    /// report).
    private fun windowHeadroom(window: android.view.Window): Float =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                window.desiredHdrHeadroom
            } catch (_: NoSuchMethodError) {
                1.0f
            }
        } else {
            1.0f
        }

    private fun setWindowHeadroom(window: android.view.Window, value: Float) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        try {
            window.setDesiredHdrHeadroom(value)
        } catch (_: NoSuchMethodError) {
            // ROM without the method - the headroom request is simply dropped.
        }
    }

    private fun applyHdrHeadroom(
        desired: Float,
        colorTransfer: Int,
        skipWindowHdr: Boolean = false,
    ) {
        // The whole HDR window pipeline needs the API 33+ surface APIs: the
        // window color mode alone (API 26) does NOT tag the video layer as HDR
        // - without the TIRAMISU `setDataSpace(SurfaceControl, Int)` call the
        // SurfaceFlinger layer still reports `dataspace=UNKNOWN (0) hdr
        // metadata types=0` (verified on a Redmi Note 10, API 31 / MIUI), so
        // the PQ video is composited as SDR inside an HDR-mode window →
        // washed-out colors + a client-composed path that stutters 4K60.
        // Where the tag cannot be set, stay in the default color mode and let
        // SurfaceFlinger auto-tone-map HDR→SDR (correct, if not boosted).
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        // 2026-11-06 user report: `NoSuchMethodError: No virtual method
        // setDesiredHdrHeadroom(F)V in class Landroid/view/Window;` crashed the
        // app on HDR/DV open (a Handler-posted runnable, so a hard main-thread
        // crash - the Dart software-decode fallback never gets a chance because
        // this is not a PlaybackException). Every release since 0.1.4 gates this
        // function at TIRAMISU, so the crashing device is a vendor ROM that
        // reports SDK_INT >= 33 while missing the API-31 Window method (or a
        // stale build). Either way the forcing must NEVER be fatal: without it
        // SurfaceFlinger auto-tone-maps HDR→SDR, which is exactly what Just
        // Player does on the same device. Catch NoSuchMethodError explicitly -
        // R8 keeps the guarded calls in the dex, so a ROM that lies about
        // SDK_INT would still throw at the call site.
        try {
            applyHdrHeadroomUnsafe(desired, colorTransfer, skipWindowHdr)
        } catch (e: NoSuchMethodError) {
            Log.w("ExoPlayerView", "HDR window API missing on this ROM (SDK=${Build.VERSION.SDK_INT}); skipping headroom forcing", e)
            hdrHeadroomSet = 1.0f
        } catch (e: Throwable) {
            // 2026-11-06 follow-up (Mi 11X / Android 13, Moto Edge 20 Fusion /
            // Android 15, both HDR10+ OLEDs): the API-31 method EXISTS on
            // API 33+, so a crash there is some other vendor throwable in the
            // window/surface forcing - still must never kill playback.
            // Throwable (not just Exception) so no vendor Error escapes;
            // logged so the "App crashed?" logcat_dump can name it.
            Log.w("ExoPlayerView", "applyHdrHeadroom failed on this ROM (SDK=${Build.VERSION.SDK_INT}); skipping headroom forcing", e)
            hdrHeadroomSet = 1.0f
        }
    }

    private fun applyHdrHeadroomUnsafe(
        desired: Float,
        colorTransfer: Int,
        skipWindowHdr: Boolean = false,
    ) {
        // Dolby Vision content skips the forced window HDR machinery entirely:
        // with the hybrid-composition platform view (see exo_player.dart) the
        // video's `SurfaceView` is now a real layer on the physical HDR panel,
        // and the decoder's own output carries the correct BT.2020 PQ dataspace
        // + TP10 buffer - device-composited exactly like Just Player (verified
        // on-device: `composition type=DEVICE`, `dataspace=BT2020_ITU_PQ`,
        // `whitePointNits=1249.99`, display in DISPLAY_P3). Forcing COLOR_MODE_HDR
        // / headroom / setDataSpace on top was the old virtual-display workaround
        // and we have never needed it once the surface reaches the panel natively.
        // Non-DV HDR10/HDR10+/HLG still uses the full headroom path below (the
        // OPLUS EDR brightness ramp, verified on the HDR10+ lake clip).
        if (skipWindowHdr) {
            // GitHub issue #28: the background HDR10 SEI bitstream probe
            // (fireDeferredProbes) can win the race against
            // `videoFormat.codecs` becoming available and call this function
            // with skipWindowHdr=false BEFORE Dolby Vision is detected -
            // forcing window.colorMode to COLOR_MODE_HDR and the surface
            // dataspace to BT2020_PQ (some DV P7/P8 base layers legitimately
            // also carry HDR10-compatible static SEI, so the probe isn't
            // wrong to fire, just early). Once `isDolbyVision` flips true a
            // moment later, a bare `return` here used to leave the window
            // stuck in forced HDR mode for the rest of playback - verified
            // on-device that Android's own DisplayPowerController reacts to a
            // COLOR_MODE_HDR window by switching to a dual SDR/HDR brightness
            // curve (a separate hdrBrightness/hdrNits target and an hbmMax
            // ceiling clamping the SDR override), which is what produced
            // reports of brightness drifting away from the requested value on
            // Dolby Vision content specifically. Actively undo any earlier
            // non-DV forcing here instead of a no-op return, so DV playback
            // can never be left in that state regardless of which detection
            // path wins the race.
            val window = activity.window
            if (window != null) {
                val hadForcedHdr = window.colorMode != ActivityInfo.COLOR_MODE_DEFAULT ||
                    windowHeadroom(window) > 1.0f || hdrHeadroomSet > 1.0f
                if (window.colorMode != ActivityInfo.COLOR_MODE_DEFAULT) {
                    window.colorMode = ActivityInfo.COLOR_MODE_DEFAULT
                }
                if (windowHeadroom(window) > 1.0f) {
                    setWindowHeadroom(window, 1.0f)
                }
                hdrHeadroomSet = 1.0f
                if (hadForcedHdr) {
                    val sv = playerView.videoSurfaceView as? android.view.SurfaceView
                    val sc = sv?.surfaceControl
                    if (sc != null && sc.isValid) {
                        SurfaceControl.Transaction().setDataSpace(sc, 0).apply()
                    }
                }
            }
            return
        }
        // SDR-only panels must NOT be pushed into COLOR_MODE_HDR or given a PQ
        // dataspace: on non-HDR displays Android's SurfaceFlinger tone-maps
        // HDR→SDR itself, and forcing the HDR window color mode / surface
        // dataspace on such a panel would break that conversion (washed-out or
        // wrong colors). Only engage the headroom path when the panel actually
        // reports an HDR capability.
        val display = activity.display ?: return
        if (display.hdrCapabilities?.supportedHdrTypes?.isNotEmpty() != true) return
        val window = activity.window ?: return
        val mode =
            if (desired > 1.0f) ActivityInfo.COLOR_MODE_HDR else ActivityInfo.COLOR_MODE_DEFAULT
        if (window.colorMode != mode) {
            window.colorMode = mode
        }
        if (desired != hdrHeadroomSet) {
            setWindowHeadroom(window, desired)
            hdrHeadroomSet = desired
        }
        // The two-arg `SurfaceControl.Transaction.setDataSpace(SurfaceControl, Int)`
        // overload is API 33+ (Tiramisu) - the single-arg `setDataSpace(Int)` is API 29.
        // On API 29-32 (e.g. Android 12 devices) the two-arg overload does not exist and
        // would throw NoSuchMethodError (verified on a Redmi Note 10, API 31 / MIUI).
        val sv = playerView.videoSurfaceView as? android.view.SurfaceView
        val sc = sv?.surfaceControl
        if (sc != null && sc.isValid) {
            val dataSpace =
                when {
                    desired > 1.0f && colorTransfer == C.COLOR_TRANSFER_HLG ->
                        0x12060000 // HAL_DATASPACE_BT2020_HLG
                    desired > 1.0f -> 0x10C00000 // HAL_DATASPACE_BT2020_PQ
                    else -> 0
                }
            SurfaceControl.Transaction().setDataSpace(sc, dataSpace).apply()
        }
    }

    private fun stateMap(
        errorCodeName: String? = null,
        errorMessage: String? = null,
        errorCause: String? = null,
    ): Map<String, Any?> {
        val videoFormat = player.videoFormat
        val audioFormat = player.audioFormat
        val videoSize = player.videoSize
        val state = player.playbackState

        // Engage the display's HDR tone map (see [applyHdrHeadroom]) whenever
        // the current video is HDR (PQ or HLG transfer - includes the DV base
        // layer); fall back to 1.0 (no boost) for SDR content.
        //
        // Some DV profile-7/8 MKVs omit the MKV `Colour` element entirely - the
        // PQ/BT.2020 color info lives only in the HEVC SPS VUI, which Media3's
        // MatroskaExtractor never parses, so `colorInfo` comes back null even
        // though the content is HDR (verified on-device: `dvhe.08.06` track,
        // colorInfo=null, while the SurfaceFlinger video layer composites as
        // BT2020_ITU_PQ). Dolby Vision is always HDR (every profile - the base
        // layer is PQ BT.2020 for profiles 4/7/8 and IPTPQc2 for 5), so treat
        // a `dvhe`/`dvh1`/`dvav` codec as HDR regardless of the reported color
        // info. This is exactly the heuristic `detectMedia3HdrFormat` on the
        // Dart side already uses for the chip label.
        //
        // Similarly, plain HDR10 MKVs may omit the MKV `Colour` element - the
        // PQ/BT.2020 info lives only in the HEVC SPS VUI. We probe the bitstream
        // for static HDR10 SEI (payload types 137/144) and treat it as HDR10
        // when Media3's colorInfo is missing.
        val colorTransfer = videoFormat?.colorInfo?.colorTransfer
        val codecs = videoFormat?.codecs
        val isDolbyVision = codecs?.let { Regex("dv(?:he|h1|av)\\.").containsMatchIn(it) } == true
        // Hardware SDR tone-mapping (issue #55/#64): when the SETTING is on,
        // the video layer is not an HDR layer - pushing the window into
        // COLOR_MODE_HDR, asking for headroom or tagging the surface as
        // BT2020_PQ would be wrong. Skip the whole HDR-window machinery and
        // let the system colour modes apply to a normal SDR picture. This is
        // gated on the setting alone (not on `requested`): `requested` is
        // only set once the codec exists, and with the TextureView sink
        // (issue #64) the window HDR path must be off from the very first
        // frame - plus a track that never got the request (e.g. 8-bit AVC,
        // which must never receive it) must not push the window into HDR
        // either.
        val hwSdrToneMapSetting = HwSdrToneMap.isEnabled(activity)
        val hwSdrToneMap = hwSdrToneMapSetting && HwSdrToneMap.requested
        applyHdrHeadroom(
            when {
                hwSdrToneMapSetting -> 1.0f
                colorTransfer == C.COLOR_TRANSFER_ST2084 ||
                    colorTransfer == C.COLOR_TRANSFER_HLG -> 5.0f
                isDolbyVision -> 5.0f
                hdr10Content -> 5.0f
                else -> 1.0f
            },
            colorTransfer ?: -1,
            skipWindowHdr = isDolbyVision || hwSdrToneMapSetting,
        )

        // Override colorTransfer for the Dart chip when we detected HDR10 via
        // bitstream probe but Media3's colorInfo was null.
        val emittedColorTransfer = if (hdr10Content && colorTransfer == null)
            C.COLOR_TRANSFER_ST2084
        else
            colorTransfer

        val map = HashMap<String, Any?>()
        map["state"] = state
        map["playing"] = player.isPlaying
        map["positionMs"] = player.currentPosition
        map["durationMs"] = if (player.duration == C.TIME_UNSET) 0L else player.duration
        // Fragmented MP4 (no sidx) and some live streams report unseekable;
        // Dart then falls back to reopen-at-position instead of seekTo.
        map["seekable"] = player.isCurrentMediaItemSeekable
        map["bufferedMs"] = player.bufferedPosition
        map["buffering"] = state == Player.STATE_BUFFERING
        map["ended"] = state == Player.STATE_ENDED
        map["videoCodecs"] = videoFormat?.codecs
        map["videoMime"] = videoFormat?.sampleMimeType
        map["videoWidth"] = videoSize.width
        map["videoHeight"] = videoSize.height
        map["colorTransfer"] = emittedColorTransfer
        // The transfer the codec ACTUALLY output (issue #55). Differs from
        // `colorTransfer` (the container's declared value) when the decoder
        // tone-mapped an HDR stream down to SDR. Null = the codec did not
        // report one.
        map["videoOutputTransfer"] = HwSdrToneMap.outputTransfer
        map["hwSdrToneMap"] = hwSdrToneMap
        map["isHdr10Plus"] = hdr10PlusContent
        map["isHdr10"] = hdr10Content
        map["audioCodecs"] = audioFormat?.codecs
        map["audioMime"] = audioFormat?.sampleMimeType
        map["audioChannels"] = audioFormat?.channelCount
        val audioTracks = buildAudioTracks()
        map["audioTracks"] = audioTracks
        map["selectedAudioTrack"] =
            audioTracks.indexOfFirst { it["selected"] == true }
        map["subtitleLabel"] = currentSubtitle?.second
        map["subtitleFormat"] = currentSubtitle?.let { subtitleFormat(it.first) }
        val subtitleTracks = buildSubtitleTracks()
        val selectedSubtitle = subtitleTracks.indexOfFirst { it["selected"] == true }
        // Keep the manual toggle and the real selection in sync: the CC button
        // reflects whether a text track is actually selected.
        subtitleOn = selectedSubtitle >= 0
        map["subtitleOn"] = subtitleOn
        map["subtitleTracks"] = subtitleTracks
        map["selectedSubtitleTrack"] = selectedSubtitle
        map["videoDecoderName"] = currentVideoDecoderName
        map["isHwDecoder"] = currentVideoDecoderName?.let { !isSoftwareDecoder(it) }
        map["audioDecoderName"] = currentAudioDecoderName
        map["isHwAudioDecoder"] = currentAudioDecoderName?.let { !isSoftwareDecoder(it) }
        map["error"] = errorCodeName
        map["errorMessage"] = errorMessage
        map["errorCause"] = errorCause
        map["audioPassthrough"] = PlayerCodecs.isLivePassthroughFormat(
            activity,
            audioFormat?.sampleMimeType,
        )
        map["audioBoost"] = audioBoost
        map["nightMode"] = nightModeEnabled
        map["audioDownmix"] = audioDownmixEnabled
        map["bassBoost"] = bassBoostLevel
        map["spatialAudio"] = spatialStatus()
        map["inPip"] = inPip
        map["sourceScheme"] = currentUriScheme
        if (chapters.isNotEmpty()) {
            map["chapters"] = chapters.map {
                mapOf(
                    "title" to it.title,
                    "startMs" to it.startMs,
                    "endMs" to (it.endMs ?: -1L),
                )
            }
        }
        return map
    }

    private fun isSoftwareDecoder(name: String): Boolean {
        val n = name.lowercase()
        return n.contains("google") || n.contains("ffmpeg") || n.startsWith("c2.android.")
    }

    private fun emit(
        errorCodeName: String? = null,
        errorMessage: String? = null,
        errorCause: String? = null,
    ) {
        var name = errorCodeName
        var message = errorMessage
        if (name == null) {
            val dv = dvP5Rejection()
            if (dv != null) {
                name = dv.first
                message = dv.second
            }
        }
        sink?.success(stateMap(name, message, errorCause))
        // Mirror the state into the MediaSession + notification so background
        // playback controls (lock screen / headset / notification) stay live.
        try { PlaybackManager.sync(activity) } catch (_: Exception) {}
    }

    /// Screenshot capture (quick win #16): PixelCopy of the video SurfaceView,
    /// i.e. the frame as it is actually composited on screen. Answers PNG
    /// bytes, or null when there is nothing to copy (the TextureView sink used
    /// by the Hardware SDR tone-mapping setting has no SurfaceView) or the
    /// copy failed - the Dart side turns null into an honest message.
    /// MediaMetadataRetriever.getFrameAtTime is deliberately NOT used: for
    /// DV/HDR content it returns black frames (the documented trap).
    private fun captureFrame(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            result.success(null)
            return
        }
        val sv = playerView.videoSurfaceView as? android.view.SurfaceView
        if (sv == null || sv.width <= 0 || sv.height <= 0) {
            result.success(null)
            return
        }
        var bitmap: Bitmap? = null
        try {
            bitmap = Bitmap.createBitmap(sv.width, sv.height, Bitmap.Config.ARGB_8888)
            PixelCopy.request(sv, bitmap!!, { copyResult: Int ->
                if (copyResult == PixelCopy.SUCCESS) {
                    val out = java.io.ByteArrayOutputStream()
                    bitmap?.compress(Bitmap.CompressFormat.PNG, 100, out)
                    bitmap?.recycle()
                    bitmap = null
                    result.success(out.toByteArray())
                } else {
                    bitmap?.recycle()
                    bitmap = null
                    result.success(null)
                }
            }, Handler(Looper.getMainLooper()))
        } catch (e: Throwable) {
            bitmap?.recycle()
            bitmap = null
            result.success(null)
        }
    }

    /// Saves a captured PNG (written by Dart into the cache dir) to the photo
    /// library: Pictures/DreamPlayer via MediaStore (quick win #16). False on
    /// a failure so the player sheet can say so.
    private fun saveFrame(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        if (path.isNullOrEmpty()) {
            result.error("bad_args", "Missing path", null)
            return
        }
        val file = java.io.File(path)
        if (!file.exists()) {
            result.success(false)
            return
        }
        val resolver = activity.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, file.name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
        }
        val uri = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                values.put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/DreamPlayer")
                values.put(MediaStore.Images.Media.IS_PENDING, 1)
                resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            } else {
                val dir = java.io.File(
                    Environment.getExternalStoragePublicDirectory(
                        Environment.DIRECTORY_PICTURES
                    ),
                    "DreamPlayer",
                )
                if (!dir.exists() && !dir.mkdirs()) {
                    result.success(false)
                    return
                }
                values.put(
                    MediaStore.Images.Media.DATA,
                    java.io.File(dir, file.name).absolutePath,
                )
                resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            }
        } catch (e: Exception) {
            Log.w("ExoPlayerView", "saveFrame insert failed: ${e.message}")
            result.success(false)
            return
        }
        if (uri == null) {
            result.success(false)
            return
        }
        var ok = false
        val stream = resolver.openOutputStream(uri)
        if (stream != null) {
            try {
                stream.use { out -> file.inputStream().use { it.copyTo(out) } }
                ok = true
            } catch (e: Exception) {
                Log.w("ExoPlayerView", "saveFrame write failed: ${e.message}")
                ok = false
            }
        }
        if (ok) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try {
                    values.clear()
                    values.put(MediaStore.Images.Media.IS_PENDING, 0)
                    resolver.update(uri, values, null, null)
                } catch (_: Exception) {}
            }
        } else {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Exception) {}
        }
        result.success(ok)
    }

    override fun getView(): View = playerView

    init {
        activeView = this
    }

    /// Applies the Dart-side [VideoFitMode] to the surface. Fixed ratios
    /// (16:9 / 4:3) force the content frame's aspect ratio and zoom-crop into
    /// it; the others map 1:1 to Media3 resize modes.
    /// Applies the user's subtitle appearance to Media3's SubtitleView.
    /// Size is a multiplier around Media3's default fractional text size.
    /// `delayMs` is stored globally so the next `open()`'s parsers shift every
    /// cue (positive = later; requires re-open to take effect mid-playback).
    /// `vPos` is the vertical position (0-255, 0 = bottom, 255 = top).
    /// `bgOpacity` (0-255) overrides the alpha channel of `bg`.
    private fun applySubtitleStyle(
        sizeMult: Double,
        color: Int,
        bg: Int,
        edge: String,
        font: String = "system",
        delayMs: Long = 0L,
        vPos: Int = 20,
        bgOpacity: Int = 128,
        fontPath: String? = null,
    ) {
        SubtitleTiming.delayUs = delayMs * 1000L
        // Remembered even if the view is not up yet, so the first open() still
        // scales bitmap subtitles; and re-applied below to any cue on screen.
        subtitleSizeMult = sizeMult.coerceIn(0.6, 2.0)
        subtitleVPos = vPos.coerceIn(0, 255)
        val view = playerView.subtitleView ?: return
        view.setFractionalTextSize(
            SubtitleView.DEFAULT_TEXT_SIZE_FRACTION * sizeMult.coerceIn(0.6, 2.0).toFloat()
        )
        // Move subtitle up the screen by setting bottom padding fraction.
        // vPos=0 → no padding (bottom), vPos=255 → max padding (top).
        view.setBottomPaddingFraction((vPos.coerceIn(0, 255) / 255.0f))

        val hasBg = (bg ushr 24) != 0
        // The five YouTube-style edge options map 1:1 onto Media3's constants.
        val edgeType = when (edge) {
            "outline" -> CaptionStyleCompat.EDGE_TYPE_OUTLINE
            "shadow" -> CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW
            "raised" -> CaptionStyleCompat.EDGE_TYPE_RAISED
            "depressed" -> CaptionStyleCompat.EDGE_TYPE_DEPRESSED
            else -> CaptionStyleCompat.EDGE_TYPE_NONE
        }
        // Override the alpha channel of `bg` with the user-controlled opacity.
        val effectiveBg = if (hasBg) {
            (bg and 0x00FFFFFF) or ((bgOpacity.coerceIn(0, 255) shl 24) and 0xFF000000.toInt())
        } else {
            Color.TRANSPARENT
        }
        // Caption font family. A Google Fonts choice arrives as a TTF file
        // (Dart copies bundled assets out of the APK); `null` keeps Media3's
        // default typeface. A bad path must never break playback, so it falls
        // back to the built-in family map.
        val fromFile = fontPath?.takeIf { it.isNotEmpty() }?.let { path ->
            try {
                val file = java.io.File(path)
                if (file.exists()) Typeface.createFromFile(file) else null
            } catch (e: Exception) {
                Log.w("ExoPlayerView", "subtitle font file failed: $path", e)
                null
            }
        }
        val typeface = fromFile ?: when (font) {
            "sans" -> Typeface.create("sans-serif", Typeface.NORMAL)
            "serif" -> Typeface.create("serif", Typeface.NORMAL)
            "mono" -> Typeface.create("monospace", Typeface.NORMAL)
            "casual" -> Typeface.create("casual", Typeface.NORMAL)
            "cursive" -> Typeface.create("cursive", Typeface.NORMAL)
            else -> null
        }
        val style = CaptionStyleCompat(
            color,
            if (hasBg) effectiveBg else Color.TRANSPARENT,
            Color.TRANSPARENT,
            edgeType,
            if (edgeType == CaptionStyleCompat.EDGE_TYPE_NONE) Color.TRANSPARENT else Color.BLACK,
            typeface,
        )
        view.setStyle(style)

        // A bitmap cue may already be showing; re-scale it to the new size.
        applyBitmapCueScaling(lastCueGroup)
    }

    /// Applies the user's subtitle **size and vertical position** to bitmap
    /// subtitles (PGS, DVB).
    ///
    /// Neither reaches them through SubtitleView, because the bitmap path
    /// (SubtitlePainter.setupBitmapLayout) ignores the styling API entirely:
    ///
    ///   width  = parentWidth  * cue.size
    ///   height = parentHeight * cue.bitmapHeight
    ///   x      = parentLeft   + parentWidth  * cue.position
    ///   y      = parentTop    + parentHeight * cue.line
    ///
    /// PgsParser sets `size` to the bitmap's WIDTH fraction and
    /// `bitmapHeight` to its HEIGHT fraction, with start anchors - so scaling
    /// only `size` stretches the subtitles sideways, and the start anchor pins
    /// the top-left corner so a growing box drifts off centre. Scaling both
    /// dimensions and moving the anchor back by half the growth keeps the
    /// subtitle centred and its aspect intact.
    ///
    /// Vertical position is folded into `line` the same way Media3's
    /// bottomPaddingFraction does for text (drawTextLayout: parentHeight *
    /// fraction), because that value is never read for bitmap cues.
    ///
    /// PlayerView's internal ComponentListener is registered at the
    /// `playerView.player =` assignment, before ours, and ExoPlayer dispatches
    /// `onCues(CueGroup)` through a ListenerSet that iterates in insertion
    /// order - so the SubtitleView already holds the original cues here and we
    /// re-push them (setCues is a plain assign, so the last call wins).
    /// Positioning stays Media3's own and text cues pass through untouched.
    private fun applyBitmapCueScaling(cueGroup: CueGroup?) {
        val cues = cueGroup?.cues ?: return
        val view = playerView.subtitleView ?: return
        val mult = subtitleSizeMult
        val bottomFrac = bitmapBottomFraction(subtitleVPos)
        view.setCues(cues.map { cue ->
            val bitmap = cue.bitmap
            if (bitmap == null) {
                cue
            } else {
                val w = cue.size
                // Height as a fraction of the view; when the cue carries no
                // bitmapHeight the painter derives it from the bitmap's aspect.
                val h = if (cue.bitmapHeight != Cue.DIMEN_UNSET) {
                    cue.bitmapHeight
                } else {
                    w * (bitmap.height.toFloat() / bitmap.width.toFloat())
                }
                val grow = ((1.0 - mult) / 2.0).toFloat()
                val hScaled = (h * mult).toFloat()
                // Vertical: text cues are drawn flush above the bottom edge and
                // lifted from there (drawTextLayout: parentBottom - textHeight -
                // parentHeight * fraction), so measure vPos from the bottom for
                // bottom-anchored bitmaps too - the cue's bottom sits at
                // (1 - vFrac) and growing extends upward. Lifting the disc's
                // authored line instead floated normal subtitles into the middle
                // of the frame, because a lift sized for text is huge relative
                // to a bitmap cue's own height. Cues that are not
                // bottom-anchored (mid-frame signs, karaoke) keep the disc's
                // authored line and scale about their centre.
                val bottomAnchored = cue.line + h > 0.5f
                val newLine =
                    if (bottomAnchored) bottomFrac - hScaled
                    else cue.line + h * grow - (1f - bottomFrac)
                Cue.Builder()
                    .setBitmap(bitmap)
                    .setSize((w * mult).toFloat())
                    .apply {
                        if (cue.bitmapHeight != Cue.DIMEN_UNSET) {
                            setBitmapHeight(hScaled)
                        }
                    }
                    .setPosition((cue.position + w * grow).coerceIn(0f, 1f))
                    .setPositionAnchor(cue.positionAnchor)
                    .setLine(newLine.coerceIn(0f, 1f), cue.lineType)
                    .setLineAnchor(cue.lineAnchor)
                    .setVerticalType(cue.verticalType)
                    .setShearDegrees(cue.shearDegrees)
                    .setZIndex(cue.zIndex)
                    .apply { if (cue.windowColorSet) setWindowColor(cue.windowColor) }
                    .build()
            }
        })
    }

    private fun applyFitMode(mode: Int) {
        // Matches the VideoFitMode enum in lib/services/exo_player.dart.
        when (mode) {
            0 -> { // Fit (letterbox)
                playerView.forcedAspect = null
                playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            }
            1 -> { // Fullscreen (keep display dims, ignore AR - remove black bars)
                playerView.forcedAspect = null
                playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FILL
            }
            2 -> { // Crop to screen (keeps aspect, fills view, cuts off overflow)
                playerView.forcedAspect = null
                playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            }
            3 -> { // Stretch to screen (distorts the frame)
                playerView.forcedAspect = null
                playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FILL
            }
            4 -> { // 4:3
                playerView.forcedAspect = 4f / 3f
                playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            }
            5 -> { // 16:9
                playerView.forcedAspect = 16f / 9f
                playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            }
            6 -> { // 1.85:1 (cinema)
                playerView.forcedAspect = 1.85f
                playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            }
            7 -> { // 2.39:1 (CinemaScope)
                playerView.forcedAspect = 2.39f
                playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            }
            else -> { // Unknown - default to Fit
                playerView.forcedAspect = null
                playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            }
        }
        playerView.applyForced()
    }

    private fun currentDisplay(): android.view.Display? =
        (activity.getSystemService(Context.DISPLAY_SERVICE) as?
            android.hardware.display.DisplayManager)
            ?.getDisplay(android.view.Display.DEFAULT_DISPLAY)

    /// Switches the panel to the supported refresh mode closest to the video's
    /// frame rate (23.976 → a 24/60 Hz mode instead of staying at the
    /// startup-selected max), matching motion cadence to content like Just
    /// Player / mpv do. Only fires when a candidate is meaningfully closer to
    /// the content fps than the current mode; [restoreRefreshRate] undoes it
    /// when the view is disposed. Resolution modes are filtered so only the
    /// refresh rate changes.
    private fun matchRefreshRate() {
        val fps = player.videoFormat?.frameRate ?: return
        if (fps <= 0f || fps.isNaN()) return
        val display = currentDisplay() ?: return
        val current = display.mode
        val candidates = display.supportedModes.filter {
            it.physicalWidth == current.physicalWidth &&
                it.physicalHeight == current.physicalHeight
        }
        val best = candidates.minByOrNull { kotlin.math.abs(it.refreshRate - fps) } ?: return
        val curErr = kotlin.math.abs(current.refreshRate - fps)
        val bestErr = kotlin.math.abs(best.refreshRate - fps)
        // Stay put when already within rounding distance of the content
        // (59.94-vs-60 style) or when no candidate beats the current mode.
        if (best.modeId == current.modeId || curErr < 0.5f || bestErr >= curErr) return
        runCatching {
            val params = activity.window.attributes
            params.preferredDisplayModeId = best.modeId
            activity.window.attributes = params
        }
    }

    private fun restoreRefreshRate() {
        val id = initialModeId ?: return
        runCatching {
            val params = activity.window.attributes
            if (params.preferredDisplayModeId != id) {
                params.preferredDisplayModeId = id
                activity.window.attributes = params
            }
        }
    }

    // MARK: - Picture-in-picture

    /// Auto-enter PiP when the user leaves the app (HOME / recents) while
    /// playing - called from MainActivity.onUserLeaveHint. No-op when paused,
    /// on TV (no pip on leanback), below API 26, or when the Settings
    /// "Picture-in-picture" toggle is off.
    fun enterPipIfPlaying() = enterPipInternal(auto = true)

    /// Dart-triggered entry (⋮ sheet row) - explicit user action, so the
    /// Settings toggle does not block it; the other rules still apply.
    fun enterPip() = enterPipInternal(auto = false)

    private fun enterPipInternal(auto: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (MainActivity.isTvBox(activity)) return
        if (audioOnlyPip) return // audio-only playback never goes to pip
        if (auto && !pipSettingEnabled()) return
        if (!player.isPlaying) return
        try {
            val vs = player.videoSize
            val raw = if (vs.width > 0 && vs.height > 0)
                vs.width.toFloat() / vs.height.toFloat()
            else 16f / 9f
            // System requires roughly 0.418–2.39; clamp + scale into a Rational.
            val clamped = raw.coerceIn(0.42f, 2.39f)
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(android.util.Rational(Math.round(clamped * 1000), 1000))
                .build()
            activity.enterPictureInPictureMode(params)
        } catch (_: Exception) {
        }
    }

    /// The `flutter.dreamplayer.pipEnabled` pref (Settings toggle, default
    /// true) read natively - the auto-entry decision happens in
    /// onUserLeaveHint, before Dart could weigh in.
    private fun pipSettingEnabled(): Boolean = try {
        activity.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getBoolean("flutter.dreamplayer.pipEnabled", true)
    } catch (_: Exception) {
        true
    }

    /// Sibling subtitles for a SAF bookmarked folder (`tree:<id>/...`).
    /// Mirrors `SubtitleFormats.findSiblingSubtitles` but via `DocumentFile`
    /// because the synthetic `tree:` path is not a real `File`. Returns
    /// `Uri` + file-name pairs (content:// URIs) ordered best-match first.
    private fun findTreeSiblingSubtitleEntries(treePath: String): List<Pair<Uri, String>> {
        val rest = treePath.removePrefix("tree:")
        val slash = rest.indexOf('/')
        val id = if (slash < 0) rest else rest.substring(0, slash)
        val relative = if (slash < 0) "" else rest.substring(slash + 1)
        val lastSlash = relative.lastIndexOf('/')
        val parentRelative = if (lastSlash < 0) "" else relative.substring(0, lastSlash)
        val videoName = if (lastSlash < 0) relative else relative.substring(lastSlash + 1)
        if (videoName.isEmpty()) return emptyList()
        val videoBase = videoName.substringBeforeLast('.')
        val prefs = activity.getSharedPreferences("dreamplayer.folderBookmarks", Context.MODE_PRIVATE)
        val stored = prefs.getString("bm.$id", null)
            ?: prefs.getString("libfolder.$id", null)
            ?: return emptyList()
        val treeUri = try { Uri.parse(stored) } catch (_: Exception) { return emptyList() }
        var doc = DocumentFile.fromTreeUri(activity, treeUri) ?: return emptyList()
        if (parentRelative.isNotEmpty()) {
            for (segment in parentRelative.split('/')) {
                if (segment.isEmpty()) continue
                doc = doc.findFile(segment) ?: return emptyList()
            }
        }
        if (!doc.isDirectory) return emptyList()
        val children = doc.listFiles()
        val videoCount = children.count { it.isFile && it.name != null && SubtitleFormats.isVideoFile(it.name!!) }
        val subtitles = children.filter { it.isFile && it.name != null && SubtitleFormats.isSubtitleFile(it.name!!) }
        if (subtitles.isEmpty()) return emptyList()
        if (videoCount == 1 && subtitles.size == 1) {
            val f = subtitles.first()
            return listOf((f.uri to (f.name ?: "")))
        }
        val lowerBase = videoBase.lowercase()
        val prefixed = subtitles.filter { it.name!!.lowercase().startsWith("$lowerBase.") }
        val ordered = (if (prefixed.isNotEmpty()) prefixed else subtitles).sortedBy { it.name!!.lowercase() }
        return ordered.map { it.uri to (it.name ?: "") }
    }

    /// Sibling subtitles for a `content://com.android.externalstorage.documents`
    /// tree document (the `content://` URIs returned by `FileBrowser.listTreeDirectory`
    /// for bookmarked folders). The synthetic `tree:` helper above covers the
    /// `tree:<id>/…` path carried in `VideoItem.path`, this one covers the
    /// `content://` URI carried in `VideoItem.uri` for the same bookmarked files.
    private fun findContentTreeSiblingEntries(contentUriString: String): List<Pair<Uri, String>> {
        val uri = try { Uri.parse(contentUriString) } catch (_: Exception) { return emptyList() }
        if (uri.scheme != "content") return emptyList()
        val docId = try { DocumentsContract.getDocumentId(uri) } catch (_: Exception) { return emptyList() }
        val treeDocId = try { DocumentsContract.getTreeDocumentId(uri) } catch (_: Exception) { null }
        // Fallback: parse treeId from the Uri path when getTreeDocumentId is unavailable
        // (e.g. single-document URIs). Path is like /tree/<treeId>/document/<docId>.
        val effectiveTreeId = treeDocId ?: run {
            val p = uri.path ?: return emptyList()
            val ti = p.indexOf("/tree/")
            if (ti < 0) return emptyList()
            val after = p.substring(ti + "/tree/".length)
            val end = after.indexOf('/')
            val raw = if (end < 0) after else after.substring(0, end)
            try { Uri.decode(raw) } catch (_: Exception) { raw }
        }
        val videoName = docId.substringAfterLast('/', docId).substringAfterLast(':', docId.substringAfterLast('/'))
        // docId is like primary:Folder/video.mkv or primary:Folder/Sub/video.mkv
        // We need the file name with extension for base extraction.
        val rawVideoName = docId.substringAfterLast('/')
        val videoBase = rawVideoName.substringBeforeLast('.')
        if (videoBase.isEmpty()) return emptyList()
        // Build tree Uri and navigate to parent DocumentFile.
        val authority = uri.authority ?: return emptyList()
        val treeUri = try { DocumentsContract.buildTreeDocumentUri(authority, effectiveTreeId) } catch (_: Exception) { return emptyList() }
        var doc = DocumentFile.fromTreeUri(activity, treeUri) ?: return emptyList()
        // Parent relative to tree: parentDocId without the tree prefix.
        val parentDocId = docId.substringBeforeLast('/', "")
        if (parentDocId.isNotEmpty() && parentDocId != docId) {
            // Parent is not the tree root itself - walk down from tree root.
            // parentDocId is like primary:Folder/Sub ; treeDocId is primary:Folder
            // Relative = Sub (or Sub/Nested).
            val relative = if (parentDocId.startsWith("$effectiveTreeId/")) {
                parentDocId.removePrefix("$effectiveTreeId/")
            } else if (parentDocId == effectiveTreeId) {
                ""
            } else {
                // Fallback: treat parentDocId as relative if it doesn't share prefix
                // (happens with some providers).
                parentDocId.substringAfter('/', "")
            }
            if (relative.isNotEmpty()) {
                for (segment in relative.split('/')) {
                    if (segment.isEmpty()) continue
                    // Segment here is still encoded as "Sub" or "My Folder" - need to
                    // match DocumentFile names (decoded). Use findFile which handles it.
                    doc = doc.findFile(segment) ?: return emptyList()
                }
            }
        }
        if (!doc.isDirectory) return emptyList()
        val children = doc.listFiles()
        val subtitles = children.filter { it.isFile && it.name != null && SubtitleFormats.isSubtitleFile(it.name!!) }
        if (subtitles.isEmpty()) return emptyList()
        val videoCount = children.count { it.isFile && it.name != null && SubtitleFormats.isVideoFile(it.name!!) }
        if (videoCount == 1 && subtitles.size == 1) {
            val f = subtitles.first()
            return listOf(f.uri to (f.name ?: ""))
        }
        val lowerBase = videoBase.lowercase()
        val prefixed = subtitles.filter { it.name!!.lowercase().startsWith("$lowerBase.") }
        val ordered = (if (prefixed.isNotEmpty()) prefixed else subtitles).sortedBy { it.name!!.lowercase() }
        return ordered.map { it.uri to (it.name ?: "") }
    }

    /// MainActivity.onPictureInPictureModeChanged forwarded here: re-emit so
    /// Dart flips its controls off/on.
    fun onPipModeChanged(v: Boolean) {
        inPip = v
        if (v) pipSeen = true
        handler.post { emit() }
    }

    /// Expanded back to fullscreen from pip - clear the dismissal latch.
    fun onResumed() {
        pipSeen = false
    }

    /// Activity stopped: if we had shown pip, the user dismissed the pip
    /// window - pause so audio doesn't continue invisibly. NOTE: the
    /// dismissal delivers onStop while the system may STILL report pip mode
    /// (window-teardown order varies by OEM), so don't gate on
    /// isInPictureInPictureMode here - pipSeen is the source of truth
    /// (cleared in onResumed when the user expands back to fullscreen).
    fun onActivityStopped() {
        if (pipSeen) {
            pipSeen = false
            player.pause()
        }
    }

    override fun dispose() {
        // Set before anything else releases: guards a background probe
        // thread's completion callback (posted to the main handler, possibly
        // arriving after this returns) from calling emit()/stateMap() against
        // the player/event channel this function is about to tear down.
        disposed = true
        if (activeView === this) activeView = null
        restoreRefreshRate()
        stopPositionTicker()
        unregisterSpatialListener()
        PlaybackManager.release(activity)
        DreamRenderersFactory.audioBoostProcessor.setBoostDb(0f)
        boostLoggedDb = 0f
        try { bassBoostFx?.release() } catch (_: Exception) {}
        bassBoostFx = null
        player.removeListener(listener)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        player.release()
        playerView.player = null
    }

    companion object {
        private const val BUFFER_FOR_PLAYBACK_MS = 1_500
        private const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 2_000

        /// The live platform view, if any - MainActivity forwards HOME /
        /// picture-in-picture mode changes to it (auto-pip + dismissal pause).
        /// Set at construction, cleared in dispose().
        @Volatile internal var activeView: ExoPlayerView? = null

        /// When the current playback is audio-only, Dart sets this - PiP is
        /// then refused (auto AND manual): a pip window has no video surface
        /// to show (user request 2026-11-29).
        @Volatile var audioOnlyPip = false
    }
}

/// `PlayerView` whose content frame can be pinned to a fixed aspect ratio
/// (16:9 / 4:3). Media3 doesn't expose an aspect override on `PlayerView`, but
/// `onContentAspectRatioChanged` hands us the internal `AspectRatioFrameLayout`
/// on every video-size change, so we can force its ratio after the fact.
///
/// Public with all three constructors because it is also inflated from
/// `res/layout/dream_texture_player_view.xml` (TextureView surface for the
/// hardware SDR tone-map setting, issue #64).
@UnstableApi
class ForcedAspectPlayerView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0,
) : PlayerView(context, attrs, defStyleAttr) {

    /// When non-null, the content frame is forced to this ratio (and the caller
    /// typically pairs it with `RESIZE_MODE_ZOOM` so overflow is cropped).
    var forcedAspect: Float? = null

    /// Pinch-to-zoom crop scale (1.0 = fit, up to 3.0). Applied as a scale
    /// transform on the content frame so the video zooms around its center.
    var zoomScale: Float = 1f

    private var contentFrame: AspectRatioFrameLayout? = null
    private var contentAspect: Float = 1f

    override fun onContentAspectRatioChanged(
        contentFrame: AspectRatioFrameLayout?,
        contentAspectRatio: Float,
    ) {
        super.onContentAspectRatioChanged(contentFrame, contentAspectRatio)
        this.contentFrame = contentFrame
        this.contentAspect = contentAspectRatio
        applyForced()
    }

    /// Re-applies the forced ratio (or restores the natural one) immediately,
    /// so switching modes mid-playback relayouts the frame without waiting for
    /// the next video-size change.
    fun applyForced() {
        val frame = contentFrame ?: return
        frame.setAspectRatio(forcedAspect ?: contentAspect)
        frame.scaleX = zoomScale
        frame.scaleY = zoomScale
    }
}

/// Feeds a remote SMB file to Android's [MediaExtractor] via its
/// [android.media.MediaDataSource] adapter (API 23+). Reuses the saved
/// share credentials exactly like [MkvChapters.parseSmb]: `SmbStore.resolve`
/// for the login, `SmbRandomAccessFile` for seekable reads. Without this,
/// the HDR probes silently failed on every `smb://` source because
/// MediaExtractor cannot open the jcifs scheme (exception swallowed →
/// `hdr10Content=false` → HDR10 rips with no MKV `Colour` element played
/// as SDR - verified with the Spider-Verse REMUX whose HDR metadata lives
/// only in the HEVC SEI).
private class SmbMediaDataSource private constructor(
    private val raf: jcifs.smb.SmbRandomAccessFile,
    private val length: Long,
) : android.media.MediaDataSource() {

    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (position >= length || size <= 0) return -1
        raf.seek(position)
        var total = 0
        while (total < size) {
            val n = raf.read(buffer, offset + total, size - total)
            if (n < 0) break
            total += n
        }
        return if (total == 0) -1 else total
    }

    override fun getSize(): Long = length

    override fun close() {
        try { raf.close() } catch (_: Exception) {}
    }

    companion object {
        fun create(uri: String, context: Context): SmbMediaDataSource? {
            return try {
                val parsed = Uri.parse(uri)
                val serverId = parsed.host ?: return null
                val segments = parsed.pathSegments
                if (segments.isEmpty()) return null
                val share = segments[0]
                val remotePath = if (segments.size > 1) {
                    segments.subList(1, segments.size).joinToString("/")
                } else ""
                val creds = SmbStore.resolve(context, serverId) ?: return null
                val base = "smb://${creds.host}:${creds.port}/$share"
                val url = if (remotePath.isEmpty()) base else "$base/$remotePath"
                val f = jcifs.smb.SmbFile(url, creds.context())
                val raf = jcifs.smb.SmbRandomAccessFile(f, "r")
                SmbMediaDataSource(raf, f.length())
            } catch (_: Exception) {
                null
            }
        }
    }
}

/// Parses a `path` argument from the Dart `open()` channel call into the
/// android.net.Uri the player should play.
///
/// A plain filesystem path (`/storage/emulated/0/...`) becomes a `file://`
/// Uri. A string that already carries an explicit network/content scheme
/// (`smb://`, `http(s)://`, `ftp://`, `content://`) is parsed AS that Uri and
/// routed to the matching DataSource (SmbDataSource / FtpDataSource / OkHttp /
/// content resolver). Wrapping such a string in `File(...)` (the old behavior)
/// produced a `file:///smb:/serverId/...` Uri - a nonexistent local file - so
/// any source whose playable URI lives in `path` instead of `uri` (e.g. a
/// bookmarked SMB folder's movie file) silently failed to open and the app
/// fell back to the mpv engine.
private fun schemeOrFileUri(path: String): android.net.Uri {
    val parsed = runCatching { android.net.Uri.parse(path) }.getOrNull()
    val scheme = parsed?.scheme?.lowercase()
    if (scheme in setOf("smb", "ftp", "sftp", "http", "https", "content")) return parsed!!
    return android.net.Uri.fromFile(java.io.File(path))
}
