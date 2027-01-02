package com.dreamplayer.app

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.app.UiModeManager
import android.content.res.Configuration
import android.graphics.drawable.ColorDrawable
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.widget.FrameLayout
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/// A browser User-Agent for the mpv engine's http requests, built WITHOUT
/// loading WebView (see the `browserUserAgent` channel note in MainActivity:
/// WebSettings.getDefaultUserAgent loads libwebviewchromium.so, which on some
/// devices aborts the process). The Chrome version comes from the installed
/// WebView (or Chrome) package, so the UA stays as current as the device's
/// browser is - that version number is what CDNs check.
fun browserUserAgent(context: Context): String {
    val chromeMajor = browserMajorVersion(context) ?: 0
    val model = android.os.Build.MODEL ?: "Android"
    val release = android.os.Build.VERSION.RELEASE ?: "15"
    val chrome = if (chromeMajor > 0) "$chromeMajor.0.0.0" else FALLBACK_CHROME
    return "Mozilla/5.0 (Linux; Android $release; $model) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) Chrome/$chrome Mobile Safari/537.36"
}

/// The installed browser's major version: the WebView provider package first
/// (com.google.android.webview / com.android.webview), then Chrome. Null when
/// neither is installed or the version cannot be parsed.
private fun browserMajorVersion(context: Context): Int? {
    val pm = context.packageManager
    val candidates = listOf(
        "com.google.android.webview",
        "com.android.webview",
        "com.android.chrome",
        "com.chrome.beta",
    )
    for (pkg in candidates) {
        try {
            val versionName = pm.getPackageInfo(pkg, 0).versionName
            val major = versionName?.substringBefore('.')?.toIntOrNull()
            if (major != null && major > 0) return major
        } catch (_: Exception) {
            // Not installed / not readable - try the next candidate.
        }
    }
    return null
}

private const val FALLBACK_CHROME = "131.0.0.0"

class MainActivity : FlutterActivity() {

    private var intentChannel: MethodChannel? = null
    private var systemChannel: MethodChannel? = null
    private var spatialMonitor: SpatialAudioMonitor? = null
    private var fileBrowser: FileBrowser? = null

    companion object {
        /// Robust TV-box detection (ui mode + feature flags, the usual way):
        /// Android TV ui mode, leanback/Fire TV feature flags, or the Fire TV
        /// package. More reliable than a screen-width heuristic (a 720p TV
        /// reports 640dp).
        fun isTvBox(context: Context): Boolean {
            val uiModeManager =
                context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
            if (uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION) {
                return true
            }
            val pm = context.packageManager
            if (pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
                pm.hasSystemFeature("com.amazon.hardware.fire_tv") ||
                pm.hasSystemFeature("amazon.hardware.fire_tv")
            ) {
                return true
            }
            return try {
                pm.getPackageInfo("com.amazon.tv.launcher", 0)
                true
            } catch (_: PackageManager.NameNotFoundException) {
                false
            }
        }
    }

    /// Fire TV markers - the same set [isTvBox] consults. Fire TV's IME does
    /// NOT gate IME startup on the served view's text-editor status, so the
    /// verified-working Fire TV path keeps the plain FlutterView and is left
    /// untouched (issue #81).
    private fun isFireTv(context: Context): Boolean {
        val pm = context.packageManager
        if (pm.hasSystemFeature("com.amazon.hardware.fire_tv") ||
            pm.hasSystemFeature("amazon.hardware.fire_tv")
        ) {
            return true
        }
        return try {
            pm.getPackageInfo("com.amazon.tv.launcher", 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    /// Issue #81 (flutter/flutter#177360): on Google TV devices the system
    /// software keyboard only binds its key session to the served view when
    /// that view reports itself as a text editor - InputMethodManagerService
    /// answers every startInput whose focused view reports
    /// `onCheckIsTextEditor() == false` with NO_EDITOR (the
    /// `config_preventImeStartupUnlessTextEditor` overlay on Chromecast-class
    /// boxes; Sony/Google TV keyboards behave the same). FlutterView never
    /// overrides `onCheckIsTextEditor()`, so it always reports false: the
    /// keyboard is drawn but its keys do nothing - "impossible to enter a
    /// TMDB API key" (#81). The upstream fix (flutter/flutter#193074) ships
    /// in Flutter 3.52 pre-releases only, so this is the app-side proxy the
    /// other Flutter TV apps (plezy, md3Music) converged on.
    ///
    /// The proxy is a 1x1 focusable child of FlutterView that holds Android
    /// focus in its place (`FOCUS_AFTER_DESCENDANTS` routes the engine's
    /// requestFocus here too). It reports text-editor status, hands the IMM
    /// Flutter's own InputConnection, and vouches for FlutterView so the
    /// engine's showSoftInput/restartInput(flutterView) still pass the IMM's
    /// served-view check. Keys are unaffected: FlutterView.dispatchKeyEvent
    /// runs before descending to the focused child, so the D-pad keeps
    /// driving Flutter.
    private inner class TvImeProxyView(
        context: Context,
        private val flutterView: View,
    ) : View(context) {
        init {
            isFocusable = true
            isFocusableInTouchMode = true
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }

        override fun onCheckIsTextEditor(): Boolean = true

        override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? =
            flutterView.onCreateInputConnection(outAttrs)

        override fun checkInputConnectionProxy(view: View): Boolean = view === flutterView
    }

    /// Installs [TvImeProxyView] inside FlutterView. TV-class, non-Fire TV
    /// only; a no-op if the FlutterView is not up yet.
    private fun installTvImeProxy() {
        val fv = findViewById<View>(FLUTTER_VIEW_ID) as? ViewGroup
        if (fv == null) {
            android.util.Log.w("DreamPlayer", "TV IME proxy: FlutterView not found - skipped")
            return
        }
        fv.descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
        val proxy = TvImeProxyView(this, fv)
        fv.addView(proxy, FrameLayout.LayoutParams(1, 1))
        if (fv.isFocused) proxy.requestFocus()
        android.util.Log.i("DreamPlayer", "TV IME text-editor proxy installed")
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Transparent window on TV: the SurfaceView renders behind
        // the window; a transparent background lets it show through (avoids the
        // opaque LayerDim that Fire OS creates when the window has a solid
        // background + dual SurfaceViews).
        if (isTvBox(this)) {
            window.setBackgroundDrawable(ColorDrawable(android.graphics.Color.TRANSPARENT))
            // Issue #81: Google TV class only - Fire TV keeps its
            // verified-working direct-IME path.
            if (!isFireTv(this)) installTvImeProxy()
        }

        // Select the display's highest refresh rate so Flutter scrolls at the
        // panel's native Hz (e.g. 120 Hz). Must run after super.onCreate()
        // when the window is ready.
        selectHighestRefreshRate()
    }

    /** Pick the highest refresh-rate mode the display supports. */
    private fun selectHighestRefreshRate() {
        val display = display ?: return
        val modes = display.supportedModes
        if (modes.isEmpty()) return
        val best = modes.maxByOrNull { it.refreshRate } ?: return
        if (best.modeId == display.mode.modeId) return // already at the best
        val params = window.attributes
        params.preferredDisplayModeId = best.modeId
        window.attributes = params
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "dreamplayer/exo_player",
            ExoPlayerViewFactory(this, flutterEngine.dartExecutor.binaryMessenger),
        )
        // libmpv second engine - distinct viewType; never mounted with exo_player.
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "dreamplayer/mpv_player",
            MpvSurfaceViewFactory(this, flutterEngine.dartExecutor.binaryMessenger),
        )
        fileBrowser = FileBrowser(this)
        fileBrowser!!.configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FileBrowser.CHANNEL),
        )
        TheTvdbCredentialStore(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TheTvdbCredentialStore.CHANNEL),
        )
        WebDAVClient(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WebDAVClient.CHANNEL),
        )
        CacheCleaner(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dreamplayer/cache"),
        )
        MulticastLockManager(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dreamplayer/multicast"),
        )
        SMBClient(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SMBClient.CHANNEL),
        )
        UpnpClient(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UpnpClient.CHANNEL),
        )
        FtpClient(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FtpClient.CHANNEL),
        )
        IconSwitcher(this).also { switcher ->
            // Repair an interrupted toggle before the UI can even ask. Cheap,
            // idempotent, and the only thing standing between a bad state and
            // an app nobody can launch.
            switcher.ensureLaunchable()
            switcher.configure(
                MethodChannel(flutterEngine.dartExecutor.binaryMessenger, IconSwitcher.CHANNEL),
            )
        }
        PipManager(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PipManager.CHANNEL),
        )
        MediaScanner(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MediaScanner.CHANNEL),
        )
        MediaProbe(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MediaProbe.CHANNEL),
        )
        DownloadClient(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dreamplayer/download"),
        )
        AppUpdater(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AppUpdater.CHANNEL),
        )
        ThermalMonitor(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ThermalMonitor.CHANNEL),
        )
        // Loopback HTTP bridge for the libmpv engine: remote http(s) sources
        // are fetched with the SAME OkHttp stack the Media3 engine uses, so a
        // CDN that accepts one accepts the other.
        HttpStreamProxy.configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, HttpStreamProxy.CHANNEL),
        )
        // WiFi upload server: LAN HTTP server that receives videos from a PC
        // browser into the download directory (competitor-gap #1). The event
        // channel carries per-transfer progress for the transfer screen.
        UploadServer(this).configure(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UploadServer.CHANNEL),
            flutterEngine.dartExecutor.binaryMessenger,
        )
        intentChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dreamplayer/intent",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialIntent" -> {
                        result.success(intentPayload(intent))
                    }
                    "launchExternalPlayer" -> {
                        val uriStr = call.argument<String>("uri")
                        val title = call.argument<String>("title")
                        if (uriStr.isNullOrBlank()) {
                            result.error("NO_URI", "No URI provided", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val uri = Uri.parse(uriStr)
                            val launchIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "video/*")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                if (!title.isNullOrBlank()) {
                                    putExtra(Intent.EXTRA_TITLE, title)
                                }
                            }
                            startActivity(Intent.createChooser(launchIntent, title ?: "Open with"))
                            result.success(true)
                        } catch (_: android.content.ActivityNotFoundException) {
                            result.error("NO_PLAYER", "No video player app found", null)
                        } catch (e: Exception) {
                            result.error("LAUNCH_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dreamplayer/device",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isTv" -> result.success(isTvBox(this))
                "osMajorVersion" -> result.success(Build.VERSION.SDK_INT)
                // HDMI audio output present (TYPE_HDMI/ARC/EARC). The MPV
                // AC3-transcode path (af=lavcac3enc + audio-spdif=ac3) is only
                // safe when the AO can take IEC61937, i.e. on HDMI - gated from
                // Dart on this, same as PlayerCodecs.transcodeAc3Active.
                "hasHdmiAudioOutput" -> result.success(PlayerCodecs.hasHdmiOutput(this))
                // A browser User-Agent for the mpv engine's http requests (ffmpeg's own
                // "Lavf/…" UA is blocklisted by many CDNs). Deliberately does
                // NOT load WebView: `WebSettings.getDefaultUserAgent` loads
                // libwebviewchromium.so, and WebView 158 (multiprocess) then
                // aborted the whole app process in fdopendir with an fdsan
                // ownership error on this device (tombstone 2026-12-09). The
                // version is read from the installed WebView package instead,
                // and a Chrome UA string is composed from it - the version
                // number is what CDNs check, and no native code is loaded.
                "browserUserAgent" -> {
                    Thread {
                        result.success(browserUserAgent(this))
                    }.start()
                }
                                // Settings "App crashed?" on Android: dump this app's own
                // logcat (no READ_LOGS needed since API 16 - logcat run from
                // the app uid only sees the app's lines) into the Documents
                // dir the Dart side passed, so the report form can attach it.
                // This is what catches NATIVE/Java crashes (SIGSEGV in a
                // decoder, NoSuchMethodError) that CrashLog's Dart handlers
                // cannot reach - the OS-side crash dialogs are exactly those.
                "dumpLogcat" -> {
                    val dir = call.argument<String>("dir")
                    if (dir == null) {
                        result.error("bad_args", "dir required", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val proc = Runtime.getRuntime().exec(
                                arrayOf("logcat", "-d", "-v", "threadtime", "-t", "4000")
                            )
                            val text = proc.inputStream.bufferedReader().readText()
                            proc.waitFor()
                            // Cap at 512 KiB, keeping the NEWEST lines (crashes
                            // are at the end of the dump).
                            val bytes = text.toByteArray(Charsets.UTF_8)
                            val tail = if (bytes.size > 512 * 1024)
                                bytes.copyOfRange(bytes.size - 512 * 1024, bytes.size)
                            else bytes
                            val file = java.io.File(dir, "logcat_dump.log")
                            file.writeBytes(tail)
                            result.success(file.absolutePath)
                        } catch (e: Exception) {
                            result.error("logcat_failed", e.message, null)
                        }
                    }.start()
                }
                "openAllFilesSettings" -> {
                    val pkgUri = Uri.fromParts("package", packageName, null)
                    val intents = buildList {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            add(Intent(android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, pkgUri))
                            add(Intent(android.provider.Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                        }
                        // Android TV (e.g. DroidTvSettings) omits the All Files Access screen,
                        // so fall back to the app's Settings page where Permissions live.
                        add(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri))
                    }
                    var launched = false
                    for (candidate in intents) {
                        if (candidate.resolveActivity(packageManager) != null) {
                            try {
                                startActivity(candidate)
                                launched = true
                                break
                            } catch (_: Exception) {
                                // Try the next fallback Settings screen.
                            }
                        }
                    }
                    result.success(launched)
                }
                else -> result.notImplemented()
            }
        }
        // Engine-agnostic OS controls - brightness (per-app window brightness)
        // and system media volume. Used by the MPV engine when ExoPlayerView
        // is not the active surface (mpv owns its own MpvSurfaceView).
        systemChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dreamplayer/system",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setBrightness" -> {
                        val brightness = call.argument<Number>("brightness")?.toFloat() ?: 0.5f
                        val params = window.attributes
                        params.screenBrightness = if (brightness < 0f)
                            WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        else
                            brightness.coerceIn(0f, 1f)
                        window.attributes = params
                        result.success(null)
                    }
                    "getBrightness" -> {
                        val b = window.attributes.screenBrightness
                        result.success(if (b < 0f) 0.5f else b)
                    }
                    "setSystemVolume" -> {
                        val volume = call.argument<Number>("volume")?.toFloat() ?: 1f
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val maxVol = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                        val target = (volume.coerceIn(0f, 1f) * maxVol).toInt()
                        am.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
                        result.success(null)
                    }
                    "getSystemVolume" -> {
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val maxVol = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).toFloat()
                        val curVol = am.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat()
                        result.success(if (maxVol > 0f) curVol / maxVol else 1f)
                    }
                    "setKeepScreenOn" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                    "getSpatialAudioStatus" -> {
                        val channels = call.argument<Number>("channels")?.toInt() ?: 0
                        val sampleRate = call.argument<Number>("sampleRate")?.toInt() ?: 0
                        val pcm = call.argument<Boolean>("pcm") ?: true
                        result.success(
                            spatialMonitor?.update(channels, sampleRate, pcm)
                                ?: "unavailable",
                        )
                    }
                    "clearSpatialAudioStatus" -> {
                        spatialMonitor?.clear()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        spatialMonitor = SpatialAudioMonitor(this) { status ->
            systemChannel?.invokeMethod("spatialAudioChanged", status)
        }
    }

    override fun onDestroy() {
        spatialMonitor?.close()
        spatialMonitor = null
        systemChannel?.setMethodCallHandler(null)
        systemChannel = null
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // Launcher taps after unlock deliver a MAIN intent (singleTop);
        // intentPayload is null for non-VIDEO intents, so don't tell Dart to
        // open anything - the home screen stays put.
        intentPayload(intent)?.let { payload ->
            intentChannel?.invokeMethod("open", payload)
        }
    }

    // MARK: - Picture-in-picture

    /// Leaving the app (HOME / recents / app-switch) while a video plays
    /// drops into picture-in-picture instead of plain background audio.
    ///
    /// Two engines can own playback: the native Media3 platform view
    /// ([ExoPlayerView]) or the libmpv SurfaceView (pip via [PipManager]).
    /// The fallback gets first refusal - when it is active the ExoPlayer
    /// instance is idle and its own pip path would bail.
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (PipManager.instance?.enterPipIfPlaying() == true) return
        ExoPlayerView.activeView?.enterPipIfPlaying()
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        val pip = PipManager.instance
        if (pip?.isMpvActive() == true) {
            pip.onPipModeChanged(isInPictureInPictureMode)
            return
        }
        ExoPlayerView.activeView?.onPipModeChanged(isInPictureInPictureMode)
    }

    override fun onResume() {
        super.onResume()
        PipManager.instance?.onResumed()
        ExoPlayerView.activeView?.onResumed()
    }

    override fun onStop() {
        super.onStop()
        // PiP dismissed from its window chrome: pause so audio doesn't keep
        // playing invisibly (plain background keeps playing - handled by the
        // foreground service; this only covers the pip-dismiss path).
        val pip = PipManager.instance
        if (pip?.isMpvActive() == true) {
            pip.onActivityStopped()
            return
        }
        ExoPlayerView.activeView?.onActivityStopped()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            FileBrowser.REQ_PICK_FOLDER -> fileBrowser?.onFolderPicked(resultCode, data)
            FileBrowser.REQ_PICK_SUBTITLE -> fileBrowser?.onSubtitlePicked(resultCode, data)
            FileBrowser.REQ_PICK_MPV_CONFIG -> fileBrowser?.onMpvConfigPicked(resultCode, data)
            FileBrowser.REQ_PICK_FONT -> fileBrowser?.onFontPicked(resultCode, data)
            FileBrowser.REQ_PICK_FILES -> fileBrowser?.onFilesPicked(resultCode, data)
            FileBrowser.REQ_PICK_FOLDER_CONTENTS -> fileBrowser?.onFolderContentsPicked(resultCode, data)
        }
    }

    /// Maps a VIEW intent to {uri, title, path?}. Returns null for non-VIDEO
    /// launches (launcher icon etc.).
    private fun intentPayload(intent: Intent?): Map<String, Any?>? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val data = intent.data ?: return null
        val payload = HashMap<String, Any?>()
        when (data.scheme) {
            "file" -> {
                payload["uri"] = data.toString()
                payload["path"] = data.path
                payload["title"] = data.lastPathSegment
            }
            "content" -> {
                payload["uri"] = data.toString()
                payload["title"] = queryDisplayName(data) ?: data.lastPathSegment
                val realPath = queryPath(data)
                if (realPath != null) payload["path"] = realPath
            }
            else -> {
                payload["uri"] = data.toString()
                // An external sender can pass a title that says more than
                // the URL path can (query params, tokens).
                payload["title"] =
                    intent.getStringExtra("dp_title") ?: data.lastPathSegment
            }
        }
        return payload
    }

    private fun queryDisplayName(uri: Uri): String? =
        queryString(uri, OpenableColumns.DISPLAY_NAME)

    /// The `_data` column is deprecated but still the only way to get a real
    /// file path for a content URI.
    private fun queryPath(uri: Uri): String? =
        queryString(uri, "_data")

    private fun queryString(uri: Uri, column: String): String? = try {
        contentResolver.query(uri, arrayOf(column), null, null, null)?.use { c ->
            val index = c.getColumnIndex(column)
            if (index >= 0 && c.moveToFirst()) c.getString(index) else null
        }
    } catch (_: Exception) {
        null
    }
}
