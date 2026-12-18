package com.dreamplayer.app

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.DownloadListener
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.ServiceWorkerClientCompat
import androidx.webkit.ServiceWorkerControllerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayInputStream
import java.util.concurrent.atomic.AtomicInteger

// ---- the media sniff, mirrored from browser_media_intent.dart ----------------

/** [mediaSniffDecision]: a media link the browser should offer. */
private const val SNIFF_OFFER = "offer"

/** [mediaSniffDecision]: nothing to offer - let the browser handle it. */
private const val SNIFF_NONE = "none"

/** [mediaSniffDecision]: an HLS/DASH manifest - streams, but not one file. */
private const val SNIFF_PLAYLIST = "playlist"

/**
 * Mirror of `lib/utils/media_extensions.dart`'s `videoExtensions`. Keep the two
 * in step; the source-reading test in `test/media_extensions_test.dart` pins the
 * native browsers, and `BrowserMediaSniffTest` pins this list's effect.
 */
private val BROWSER_VIDEO_EXTENSIONS = listOf(
    ".mkv", ".mp4", ".avi", ".webm", ".mov", ".ts", ".m2ts", ".mts", ".wmv",
    ".flv", ".ogv", ".ogm", ".rmvb", ".mpg", ".mpeg", ".m2v", ".vob", ".3gp",
    ".3g2", ".m4v", ".divx", ".xvid", ".strm", ".m3u", ".m3u8",
)

/** Mirror of `audioExtensions`. */
private val BROWSER_AUDIO_EXTENSIONS = listOf(
    ".m4a", ".flac", ".wav", ".mp3", ".aac", ".ogg", ".oga", ".opus", ".wma",
    ".aiff", ".aif", ".mka", ".ape", ".alac", ".caf",
)

/** Extensions that ARE the offer for a live stream. Also playable extensions. */
private val BROWSER_MANIFEST_EXTENSIONS = listOf(".m3u8", ".mpd", ".strm")

/** Extensions of the fragments a manifest pulls in - never a whole file. */
private val BROWSER_SEGMENT_EXTENSIONS = listOf(".ts", ".m4s", ".cmfv", ".cmfa", ".aac")

/** Media MIME types that do not start with `video/` or `audio/`. */
private val BROWSER_MEDIA_MIME_TYPES = listOf(
    "application/vnd.apple.mpegurl",
    "application/x-mpegurl",
    "application/mpegurl",
    "application/dash+xml",
    "application/mp4",
    "application/ogg",
    "application/x-matroska",
)

/**
 * Decides what a URL the browser captured is worth, mirroring Dart's
 * `classifyMediaUrl` in `lib/services/browser_media_intent.dart`.
 *
 * THE ORDER IS THE FEATURE, and it is the same order as the Dart module:
 * inert targets, the page's own document, manifest, segment, general extension.
 * `.m3u8`/`.mpd`/`.strm` and `.ts`/`.m4s`/`.aac` are ALL playable extensions, so
 * if the manifest and segment tests did not run before the general extension
 * test, one playing stream would offer every fragment as a separate video.
 *
 * WHAT IT DOES NOT DO: `alreadyOffered` is the view's per-page state, not a
 * parameter, so "one offer per page per URL" is enforced by the caller.
 * A response `Content-Type` is likewise not available to
 * `WebViewClient.shouldInterceptRequest` - it sees the REQUEST and returns its
 * own response, and relaying every subresource through the app to read response
 * headers was rejected in the design. So [contentType] here is normally null on
 * the subresource path and only the `DownloadListener` (which does receive the
 * disposition) fills it in.
 *
 * WHY IT IS MIRRORED AND NOT SHARED: the Dart side owns the classifier because
 * the sheet and the handoff are Dart, but Android decides on its own, off the UI
 * thread, for every request. Two implementations that DRIFT is the failure mode,
 * so `BrowserMediaSniffTest` pins this order against the Dart rules.
 *
 * @return [SNIFF_OFFER], [SNIFF_PLAYLIST] or [SNIFF_NONE].
 */
internal fun mediaSniffDecision(
    url: String,
    contentType: String?,
    disposition: String?,
    pageUrl: String,
): String {
    val target = url.trim()
    if (target.isEmpty()) return SNIFF_NONE

    // 1. Inert browser targets: a `data:` URL is inline bytes the page made and
    //    a `blob:` URL is a handle to them - neither is a link anyone can keep.
    if (target.startsWith("data:") || target.startsWith("blob:")) return SNIFF_NONE

    // 2. The page's own document is not something it loaded.
    if (sniffSameDocument(target, pageUrl)) return SNIFF_NONE

    val path = sniffMediaPathOf(target)
    val filename = sniffAttachmentFilename(disposition)

    // 3. A manifest is the offer for a live stream, before the general test.
    if (sniffPathEndsWithAny(path, BROWSER_MANIFEST_EXTENSIONS)) return SNIFF_PLAYLIST

    // 4. A segment is never an offer, however playable its extension is.
    if (sniffPathEndsWithAny(path, BROWSER_SEGMENT_EXTENSIONS)) return SNIFF_NONE

    // 5. Named by the URL, by an attachment's filename, or by a media type.
    val isMedia = sniffIsPlayableMedia(path) ||
        (filename != null && sniffIsPlayableMedia(filename)) ||
        (contentType != null && sniffIsMediaContentType(contentType))
    return if (isMedia) SNIFF_OFFER else SNIFF_NONE
}

/**
 * The [url]'s path with the query string and fragment removed and
 * percent-escapes decoded, so `a%2Emkv?token=1` still ends in `.mkv`.
 *
 * Hand-parsed rather than through `android.net.Uri`: the unit-test stub returns
 * default values for every framework call, so `Uri.parse` answers null in a
 * plain JUnit run and this helper has to be assertable.
 */
private fun sniffMediaPathOf(url: String): String {
    var rest = url
    val schemeEnd = rest.indexOf("://")
    if (schemeEnd >= 0) {
        rest = rest.substring(schemeEnd + 3)
        // The authority ends at the first path/query/fragment separator.
        var authorityEnd = -1
        for (i in rest.indices) {
            val c = rest[i]
            if (c == '/' || c == '?' || c == '#') {
                authorityEnd = i
                break
            }
        }
        rest = if (authorityEnd >= 0) rest.substring(authorityEnd) else ""
    }
    var path = rest
    for (i in path.indices) {
        val c = path[i]
        if (c == '?' || c == '#') {
            path = path.substring(0, i)
            break
        }
    }
    return sniffPercentDecode(path)
}

/**
 * Percent-decodes without turning `+` into a space (which is what a query
 * decoder does, and is wrong for a path). A broken escape is not a media
 * extension, so the raw text survives - the same outcome as Dart's catch.
 */
private fun sniffPercentDecode(value: String): String {
    if (value.indexOf('%') < 0) return value
    val bytes = java.io.ByteArrayOutputStream(value.length)
    var i = 0
    while (i < value.length) {
        val c = value[i]
        if (c == '%' && i + 2 < value.length) {
            val code = value.substring(i + 1, i + 3).toIntOrNull(16)
            if (code != null && code in 0..255) {
                bytes.write(code)
                i += 3
                continue
            }
        }
        // Kept as UTF-8 so a multi-byte sequence survives the round trip.
        bytes.write(c.toString().toByteArray(Charsets.UTF_8))
        i++
    }
    return try {
        String(bytes.toByteArray(), Charsets.UTF_8)
    } catch (_: Exception) {
        value
    }
}

private fun sniffPathEndsWithAny(path: String, extensions: List<String>): Boolean {
    val lower = path.lowercase()
    return extensions.any { lower.endsWith(it) }
}

private fun sniffIsPlayableMedia(name: String): Boolean =
    sniffPathEndsWithAny(name, BROWSER_VIDEO_EXTENSIONS) ||
        sniffPathEndsWithAny(name, BROWSER_AUDIO_EXTENSIONS)

private fun sniffIsMediaContentType(contentType: String): Boolean {
    val mime = sniffMimeOf(contentType)
    return mime.startsWith("video/") ||
        mime.startsWith("audio/") ||
        BROWSER_MEDIA_MIME_TYPES.contains(mime)
}

/** `video/mp4; codecs="avc1.4d401f"` -> `video/mp4`. */
private fun sniffMimeOf(contentType: String): String {
    val type = contentType.split(';').first().trim().lowercase()
    return if (type.startsWith("content-type:")) type.substring(15).trim() else type
}

/** The three parts of a URL compared by [sniffSameDocument]. */
private data class SniffUriParts(val host: String, val path: String, val query: String)

private fun sniffUriParts(url: String): SniffUriParts {
    var rest = url
    var host = ""
    val schemeEnd = rest.indexOf("://")
    if (schemeEnd >= 0) {
        rest = rest.substring(schemeEnd + 3)
        var authorityEnd = -1
        for (i in rest.indices) {
            val c = rest[i]
            if (c == '/' || c == '?' || c == '#') {
                authorityEnd = i
                break
            }
        }
        if (authorityEnd >= 0) {
            host = rest.substring(0, authorityEnd)
            rest = rest.substring(authorityEnd)
        } else {
            host = rest
            rest = ""
        }
    } else if (rest.startsWith("//")) {
        rest = rest.substring(2)
        var authorityEnd = -1
        for (i in rest.indices) {
            val c = rest[i]
            if (c == '/' || c == '?' || c == '#') {
                authorityEnd = i
                break
            }
        }
        if (authorityEnd >= 0) {
            host = rest.substring(0, authorityEnd)
            rest = rest.substring(authorityEnd)
        } else {
            host = rest
            rest = ""
        }
    }
    // Strip userinfo and port from the authority.
    val at = host.lastIndexOf('@')
    if (at >= 0) host = host.substring(at + 1)
    val colon = host.indexOf(':')
    if (colon >= 0) host = host.substring(0, colon)
    host = host.lowercase()

    var path = rest
    var query = ""
    val q = path.indexOf('?')
    if (q >= 0) {
        query = path.substring(q + 1)
        val h = query.indexOf('#')
        if (h >= 0) query = query.substring(0, h)
        path = path.substring(0, q)
    } else {
        val h = path.indexOf('#')
        if (h >= 0) path = path.substring(0, h)
    }
    return SniffUriParts(host, path, query)
}

/**
 * True when [url] is the document the browser is currently showing. The
 * comparison ignores the fragment, because a page's own URL is reported the same
 * way by both native sides.
 */
private fun sniffSameDocument(url: String, pageUrl: String): Boolean {
    if (url.isEmpty() || pageUrl.isEmpty()) return false
    val a = sniffWithoutFragment(url)
    val b = sniffWithoutFragment(pageUrl)
    if (a == b) return true
    return sniffUriParts(a) == sniffUriParts(b)
}

private fun sniffWithoutFragment(url: String): String {
    val cut = url.indexOf('#')
    return if (cut < 0) url else url.substring(0, cut)
}

/**
 * The filename an `attachment` disposition carries, unquoted. An `inline`
 * disposition is not a download, so it never names a file to keep.
 */
private fun sniffAttachmentFilename(contentDisposition: String?): String? {
    if (contentDisposition == null) return null
    if (!contentDisposition.lowercase().startsWith("attachment")) return null

    val quoted = Regex("filename\\s*=\\s*\"([^\"]*)\"").find(contentDisposition)
    if (quoted != null) {
        val name = quoted.groupValues[1]
        return name.ifEmpty { null }
    }
    // RFC 5987: `filename*=UTF-8''Avengers.2026.mkv`
    val extended =
        Regex("filename\\*\\s*=\\s*[^']*'[^']*'([^;]+)").find(contentDisposition)
    if (extended != null) {
        val raw = extended.groupValues[1].trim()
        if (raw.isEmpty()) return null
        return try {
            sniffPercentDecode(raw)
        } catch (_: Exception) {
            raw
        }
    }
    val bare = Regex("filename\\s*=\\s*([^;]+)").find(contentDisposition)
    val name = bare?.groupValues?.get(1)?.trim()
    return if (name.isNullOrEmpty()) null else name
}

/**
 * The URL's host, for the matcher's `third-party` comparison and for reading the
 * cookie jar. Mirrors the host rule inside [AdBlockEngine], which keeps its own
 * copy so the matcher stays self-contained.
 */
private fun sniffHostOf(url: String): String = sniffUriParts(url).host

/**
 * Maps a request to a [RequestType]. The interceptor is not told what a resource
 * IS, so this reads `Sec-Fetch-Dest` first (Chromium sends it) and falls back to
 * the `Accept` header, ending at [RequestType.OTHER] rather than guessing.
 *
 * Guessing wrong in the specific direction is the safe one: a mistyped request
 * misses a `$script`-style rule (the ad survives), while a document typed as
 * anything else would let a `$~document` rule block the page the user asked for.
 */
private fun sniffRequestType(request: WebResourceRequest): RequestType {
    if (request.isForMainFrame) return RequestType.DOCUMENT
    val headers = request.requestHeaders
    if (headers != null) {
        for ((key, value) in headers) {
            if (key.equals("Sec-Fetch-Dest", ignoreCase = true)) {
                when (value.lowercase()) {
                    "document" -> return RequestType.DOCUMENT
                    "iframe", "frame" -> return RequestType.SUBDOCUMENT
                    "script", "worker", "sharedworker", "serviceworker" ->
                        return RequestType.SCRIPT
                    "style" -> return RequestType.STYLESHEET
                    "image" -> return RequestType.IMAGE
                    "font" -> return RequestType.FONT
                    "audio", "video", "track" -> return RequestType.MEDIA
                    "empty" -> return RequestType.XHR
                    "websocket" -> return RequestType.WEBSOCKET
                }
            }
        }
        for ((key, value) in headers) {
            if (key.equals("Accept", ignoreCase = true)) {
                val accept = value.lowercase()
                when {
                    accept.contains("text/css") -> return RequestType.STYLESHEET
                    accept.startsWith("image/") -> return RequestType.IMAGE
                    accept.startsWith("audio/") || accept.startsWith("video/") ->
                        return RequestType.MEDIA
                    accept.contains("font") -> return RequestType.FONT
                    accept.contains("text/html") ||
                        accept.contains("application/xhtml") -> return RequestType.DOCUMENT
                }
            }
        }
    }
    return RequestType.OTHER
}

// ---- the platform view ------------------------------------------------------

/**
 * Hybrid-composition platform view that owns one [WebView] for the in-app
 * browser. Distinct from `dreamplayer/exo_player` and `dreamplayer/mpv_player`
 * and never mounted with them: only the browser route mounts this view, and only
 * the selected tab (see `lib/models/browser_tab.dart`).
 *
 * Hybrid composition is the same choice the player makes, for a different
 * reason: a web view needs real touch, real keyboard input and real focus
 * traversal into its content, which the default `AndroidView`'s virtual-display
 * + texture pipeline cannot provide.
 *
 * THE CHANNEL IS NAMED BY THE TAB, NOT BY THIS VIEW'S id. Dart creates the
 * controller with the tab's `viewId`, so `dreamplayer/browser_<tabId>` and
 * `dreamplayer/browser_events_<tabId>` are named by that id, which arrives here
 * in the creation params. Flutter's own platform-view id is a different number
 * that names nothing across the two sides - reading it instead would silently
 * break every command and event. It is only the last-resort fallback.
 *
 * A WebView fault must not take playback or the app down: every hook here wraps
 * its work in a try/catch and logs, and a blocked request is answered with a
 * locally built response rather than an exception.
 */
class BrowserView(
    private val activity: Activity,
    platformViewId: Int,
    messenger: BinaryMessenger,
    creationParams: Any?,
) : PlatformView {

    /** The tab's id: it names this view's two channels. */
    private val tabId: Int = readTabId(creationParams, platformViewId)

    private val methodChannel = MethodChannel(messenger, "dreamplayer/browser_$tabId")
    private val eventChannel = EventChannel(messenger, "dreamplayer/browser_events_$tabId")

    /** Commands and events are only legal on the main thread. */
    private val mainHandler = Handler(Looper.getMainLooper())

    /** The document currently shown, for the "same document" sniff rule. */
    @Volatile private var pageUrl: String = ""

    /**
     * The compiled filter list. EMPTY until the list download lands lines in it;
     * every request already runs through the matcher, so that work adds a list
     * and nothing else.
     */
    private var rules: RuleSet = AdBlockEngine.compile(emptyList())

    /**
     * The ad-block default is ON, matching the Dart store's default. The user's
     * real choice arrives as `setAdBlockEnabled` on the first frame.
     */
    private var adBlockEnabled: Boolean = true

    private val blockedRequests = AtomicInteger(0)

    /**
     * URLs already offered on this page, so one manifest cannot become hundreds
     * of offers and a replay of the same request cannot raise the sheet twice.
     * Touched from the interceptor threads and cleared from the main thread.
     */
    private val offeredUrls: MutableSet<String> =
        java.util.concurrent.ConcurrentHashMap.newKeySet()

    private var eventSink: EventChannel.EventSink? = null

    /** The Service Worker client this view installed, so dispose() can tell. */
    private var serviceWorkerClient: ServiceWorkerClientCompat? = null

    /**
     * The User-Agent the handoff should present, mirrored onto the main thread
     * rather than read off the interceptor thread - [android.webkit.WebSettings]
     * is not safe to reach from there, and this is the only value the offer
     * needs from it.
     */
    @Volatile private var handoffUserAgent: String = ""

    private val webView: WebView = WebView(activity).apply {
        setBackgroundColor(Color.WHITE)
        isHorizontalScrollBarEnabled = false
        isVerticalScrollBarEnabled = false
        isFocusable = true
        isFocusableInTouchMode = true
        settings.apply {
            javaScriptEnabled = true
            // localStorage: plenty of pages need it to render at all. Web SQL
            // is deliberately NOT enabled - it is deprecated and removed from
            // the platform.
            domStorageEnabled = true
            // A stream must be able to start without a tap, or there is nothing
            // for the sniff to capture.
            mediaPlaybackRequiresUserGesture = false
            // Needed for onCreateWindow to fire at all. Scripted popups are a
            // separate switch and stay OFF: a window.open with no user gesture
            // is the one the design drops.
            setSupportMultipleWindows(true)
            javaScriptCanOpenWindowsAutomatically = false
            useWideViewPort = true
            loadWithOverviewMode = true
            builtInZoomControls = true
            displayZoomControls = false
        }
        webViewClient = BrowserWebViewClient()
        webChromeClient = BrowserChromeClient()
        setDownloadListener(BrowserDownloadListener())
    }

    init {
        handoffUserAgent = webView.settings.userAgentString ?: ""
        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
                eventSink = sink
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })
        methodChannel.setMethodCallHandler { call, result -> onMethodCall(call, result) }
        // Service Worker requests never reach shouldInterceptRequest, so the
        // matcher installs its own hook. One client per process; the last view
        // to install wins, and dispose() uninstalls it when it is still ours.
        installServiceWorkerHook()
    }

    override fun getView(): View = webView

    // ---- commands from Dart --------------------------------------------------

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "open" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrBlank()) {
                    result.error("bad_args", "url required", null)
                    return
                }
                @Suppress("UNCHECKED_CAST")
                val headers = call.argument<Map<String, String>>("headers")
                val userAgent = call.argument<String>("userAgent")
                open(url, headers, userAgent)
                result.success(null)
            }
            "reload" -> {
                webView.reload()
                result.success(null)
            }
            "goBack" -> {
                if (webView.canGoBack()) webView.goBack()
                result.success(null)
            }
            "goForward" -> {
                if (webView.canGoForward()) webView.goForward()
                result.success(null)
            }
            "canGoBack" -> result.success(webView.canGoBack())
            "canGoForward" -> result.success(webView.canGoForward())
            "setAdBlockEnabled" -> {
                adBlockEnabled = call.argument<Boolean>("enabled") ?: true
                result.success(null)
            }
            "blockedCount" -> result.success(blockedRequests.get())
            "closeTab" -> {
                // The platform view itself is torn down by Flutter when the
                // widget unmounts, which is what calls dispose(). This only
                // stops the tab's own work so nothing keeps a dead channel
                // busy in between.
                offeredUrls.clear()
                webView.stopLoading()
                Log.i(TAG, "closeTab: tab $tabId stopped")
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun open(url: String, headers: Map<String, String>?, userAgent: String?) {
        if (!userAgent.isNullOrBlank()) {
            webView.settings.userAgentString = userAgent
            handoffUserAgent = userAgent
        }
        // A fresh document starts a fresh offer set, or a manifest already
        // offered on the previous page could never be offered again.
        offeredUrls.clear()
        pageUrl = ""
        webView.stopLoading()
        if (headers.isNullOrEmpty()) {
            webView.loadUrl(url)
        } else {
            webView.loadUrl(url, HashMap(headers))
        }
        Log.i(TAG, "open: tab $tabId $url")
    }

    // ---- events to Dart ------------------------------------------------------

    /** Every channel call happens on the main thread; the hooks do not run there. */
    private fun emit(event: Map<String, Any?>) {
        val sink = eventSink ?: return
        mainHandler.post {
            try {
                sink.success(event)
            } catch (e: Exception) {
                // A torn-down sink must never take the interceptor with it.
                Log.w(TAG, "emit failed on tab $tabId: ${e.message}")
            }
        }
    }

    private fun emitUrlChanged(url: String) = emit(mapOf("event" to "urlChanged", "url" to url))

    private fun emitTitle(title: String) =
        emit(mapOf("event" to "titleChanged", "title" to title))

    private fun emitProgress(fraction: Double) =
        emit(mapOf("event" to "progress", "progress" to fraction))

    private fun emitBlockedCount() =
        emit(mapOf("event" to "blockedCount", "count" to blockedRequests.get()))

    private fun emitError(message: String) = emit(mapOf("event" to "error", "message" to message))

    private fun emitPopup(url: String, userGesture: Boolean) = emit(
        mapOf("event" to "popupRequested", "url" to url, "userGesture" to userGesture),
    )

    /**
     * Raises the media offer. [headers] is what the handoff needs to fetch the
     * URL later - cookies, a Referer, a User-Agent - because the browser's own
     * request worked and a plain later fetch may not.
     */
    private fun emitMediaDetected(
        url: String,
        suggestedFilename: String?,
        contentDisposition: String?,
    ) {
        val headers = HashMap<String, String>()
        try {
            // Cookie for the OFFER's host: that is the host a later fetch hits.
            val cookie = CookieManager.getInstance().getCookie(url)
            if (!cookie.isNullOrEmpty()) headers["Cookie"] = cookie
            if (pageUrl.isNotEmpty()) headers["Referer"] = pageUrl
            if (handoffUserAgent.isNotEmpty()) headers["User-Agent"] = handoffUserAgent
        } catch (e: Exception) {
            // A missing cookie must not lose the offer itself.
            Log.w(TAG, "cookie read failed for $url: ${e.message}")
        }
        emit(
            mapOf(
                "event" to "mediaDetected",
                "url" to url,
                "headers" to headers,
                "suggestedFilename" to suggestedFilename,
                "contentDisposition" to contentDisposition,
            ),
        )
    }

    // ---- the interception ----------------------------------------------------

    /**
     * [mediaSniffDecision] wrapped so a page cannot be lost to a bad URL: any
     * failure answers "nothing to offer" and logs, because a page that renders
     * without its ad is better than a page that does not render.
     */
    private fun sniffDecision(
        url: String,
        contentType: String?,
        contentDisposition: String?,
    ): String =
        try {
            mediaSniffDecision(url, contentType, contentDisposition, pageUrl)
        } catch (e: Exception) {
            Log.w(TAG, "media sniff failed for $url: ${e.message}")
            SNIFF_NONE
        }

    /**
     * Offers a URL already classified as media, once per page per URL. The dedup
     * is what stops one manifest becoming hundreds of offers, and a replay of
     * the same request from raising the sheet twice.
     */
    private fun offerOnce(
        url: String,
        decision: String,
        contentType: String?,
        contentDisposition: String?,
    ) {
        when (decision) {
            SNIFF_PLAYLIST -> Log.i(TAG, "media offer (playlist): $url")
            SNIFF_OFFER -> Log.i(TAG, "media offer: $url")
            // The caller checks first, so this only guards a future caller.
            else -> return
        }
        // One offer per page per URL.
        if (!offeredUrls.add(url)) return
        emitMediaDetected(
            url = url,
            suggestedFilename = sniffAttachmentFilename(contentDisposition),
            contentDisposition = contentDisposition,
        )
    }

    /**
     * Classifies and offers a URL, answering whether it was worth offering.
     *
     * [contentType] and [contentDisposition] are only known where a response is
     * in hand (the download path); the subresource path passes null for both,
     * which is why the URL's extension decides first.
     */
    private fun considerMediaOffer(
        url: String,
        contentType: String?,
        contentDisposition: String?,
    ): Boolean {
        val decision = sniffDecision(url, contentType, contentDisposition)
        if (decision == SNIFF_NONE) return false
        offerOnce(url, decision, contentType, contentDisposition)
        return true
    }

    /**
     * True when this request must be blocked. The matcher runs FIRST, and the
     * media check wins: a URL classified as a media offer is never blocked,
     * because this browser exists to capture media. A blocked ad must never be
     * mistaken for the video the user came for.
     */
    private fun shouldBlock(request: WebResourceRequest, url: String, isMediaOffer: Boolean): Boolean {
        if (!adBlockEnabled) return false
        return try {
            rules.blockUnlessMedia(
                BlockRequest(
                    url = url,
                    pageHost = sniffHostOf(pageUrl),
                    type = sniffRequestType(request),
                    thirdParty = sniffHostOf(url) != sniffHostOf(pageUrl),
                ),
                isMediaOffer,
            )
        } catch (e: Exception) {
            // A matcher fault must fail open: a broken page is worse than an ad.
            Log.w(TAG, "matcher failed for $url: ${e.message}")
            false
        }
    }

    /**
     * A block is a FAILURE, never an empty 200 - see [failureBlock]. The status
     * and reason go in the six-argument constructor because there is no
     * `setStatusCode`: the only setter is `setStatusCodeAndReasonPhrase`, and
     * leaving the status at its 200 default would be the cached-success bug the
     * shape exists to prevent.
     */
    private fun blockedResponse(): WebResourceResponse {
        val shape = failureBlock()
        return WebResourceResponse(
            shape.mime,
            shape.encoding,
            shape.statusCode,
            shape.reason,
            // Belt and braces: a 403 is not cached by a Service Worker, and this
            // keeps any other cache honest about it too.
            mapOf("Cache-Control" to "no-store"),
            ByteArrayInputStream(ByteArray(0)),
        )
    }

    private inner class BrowserWebViewClient : WebViewClient() {

        override fun shouldInterceptRequest(
            view: WebView,
            request: WebResourceRequest,
        ): WebResourceResponse? {
            val url = request.url?.toString() ?: return null
            // One classification per request, feeding both decisions.
            val decision = sniffDecision(url, null, null)
            val isMediaOffer = decision != SNIFF_NONE
            // The matcher runs FIRST; a media offer is never blocked, which is
            // what blockUnlessMedia enforces.
            if (shouldBlock(request, url, isMediaOffer)) {
                val count = blockedRequests.incrementAndGet()
                Log.i(TAG, "blocked ($count): $url")
                emitBlockedCount()
                return blockedResponse()
            }
            if (isMediaOffer) offerOnce(url, decision, null, null)
            return null
        }

        override fun shouldOverrideUrlLoading(
            view: WebView,
            request: WebResourceRequest,
        ): Boolean {
            val url = request.url?.toString() ?: return false
            // A tapped media link is offered instead of navigated to.
            if (considerMediaOffer(url, null, null)) {
                Log.i(TAG, "tap offered, navigation suppressed: $url")
                return true
            }
            return false
        }

        override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
            val target = url ?: return
            // A different document starts a fresh offer set.
            if (target != pageUrl) offeredUrls.clear()
            pageUrl = target
            emitUrlChanged(target)
            emitProgress(0.0)
        }

        override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) {
            // A single-page app changes the URL without onPageStarted.
            if (url != pageUrl) offeredUrls.clear()
            pageUrl = url
            emitUrlChanged(url)
        }

        override fun onPageFinished(view: WebView, url: String?) {
            emitProgress(1.0)
            val title = view.title
            if (!title.isNullOrEmpty()) emitTitle(title)
        }

        override fun onReceivedError(
            view: WebView,
            request: WebResourceRequest,
            error: android.webkit.WebResourceError,
        ) {
            if (!request.isForMainFrame) return
            val description = try {
                error.description?.toString()
            } catch (_: Exception) {
                null
            }
            emitError(description ?: "This page could not be loaded")
        }
    }

    private inner class BrowserChromeClient : WebChromeClient() {

        override fun onProgressChanged(view: WebView, newProgress: Int) {
            // A fraction, never a percentage: the Dart side clamps 0..1 and a
            // percent would render a permanently full progress bar.
            emitProgress((newProgress.coerceIn(0, 100)) / 100.0)
        }

        override fun onReceivedTitle(view: WebView, title: String?) {
            if (!title.isNullOrEmpty()) emitTitle(title)
        }

        override fun onCreateWindow(
            view: WebView,
            isDialog: Boolean,
            isUserGesture: Boolean,
            resultMsg: Message,
        ): Boolean {
            // The URL is NOT handed to onCreateWindow, and a throwaway WebView
            // just to read it back is a second load this browser does not need:
            // the only popups worth reporting come from a tap, and a tapped
            // anchor is still the view's current hit-test result. A scripted
            // window.open with no gesture is dropped, which is what the design
            // asks for.
            val target = try {
                val hit = view.hitTestResult
                if (hit.type == WebView.HitTestResult.SRC_ANCHOR_TYPE) hit.extra else null
            } catch (e: Exception) {
                Log.w(TAG, "popup hit test failed: ${e.message}")
                null
            }
            if (target.isNullOrEmpty()) {
                Log.i(TAG, "popup dropped (no anchor target, userGesture=$isUserGesture)")
                return false
            }
            emitPopup(target, isUserGesture)
            // Dart opens its own tab; this view does not become a second browser.
            return false
        }
    }

    /**
     * An attachment disposition is the one place a response header reaches this
     * side, so `Content-Disposition` and the suggested filename are read here.
     * A media attachment is offered (and the app's own download flow, driven by
     * the sheet, does the saving); anything else a page asks to save is dropped
     * rather than half-downloaded, because the app's downloader takes one file
     * and this browser's job is the media handoff.
     */
    private inner class BrowserDownloadListener : DownloadListener {
        override fun onDownloadStart(
            url: String?,
            userAgent: String?,
            contentDisposition: String?,
            mimetype: String?,
            contentLength: Long,
        ) {
            val target = url ?: return
            if (target.startsWith("data:") || target.startsWith("blob:")) return
            if (considerMediaOffer(target, mimetype, contentDisposition)) return
            Log.i(TAG, "download dropped (not media): $target")
        }
    }

    // ---- Service Worker interception ----------------------------------------

    /**
     * Service Worker requests bypass [WebViewClient.shouldInterceptRequest]
     * entirely, so the matcher installs its own hook or a page's ads sail
     * straight through. The response here must be a FAILURE: a Service Worker
     * caches a 200, so an empty success would keep the page broken even after
     * the rule is gone from the list.
     */
    private fun installServiceWorkerHook() {
        val client = object : ServiceWorkerClientCompat() {
            override fun shouldInterceptRequest(
                request: WebResourceRequest,
            ): WebResourceResponse? {
                val url = request.url?.toString() ?: return null
                val isMediaOffer = sniffDecision(url, null, null) != SNIFF_NONE
                if (shouldBlock(request, url, isMediaOffer)) {
                    val count = blockedRequests.incrementAndGet()
                    Log.i(TAG, "sw blocked ($count): $url")
                    emitBlockedCount()
                    return blockedFailureResponse()
                }
                return null
            }
        }
        serviceWorkerClient = client
        try {
            ServiceWorkerControllerCompat.getInstance().setServiceWorkerClient(client)
            // The controller is process-wide and offers no read-back of its
            // client, so the installed one is remembered to be uninstalled.
            installedWorkerHook.set(client)
        } catch (e: Exception) {
            Log.w(TAG, "service worker hook not installed: ${e.message}")
        }
    }

    /** [failureBlock] built into the object the interceptor must answer with. */
    private fun blockedFailureResponse(): WebResourceResponse = blockedResponse()

    // ---- teardown -----------------------------------------------------------

    override fun dispose() {
        methodChannel.setMethodCallHandler(null)
        eventSink = null
        try {
            webView.stopLoading()
            webView.webChromeClient = null
            (webView.parent as? ViewGroup)?.removeView(webView)
            webView.destroy()
        } catch (e: Exception) {
            Log.w(TAG, "web view teardown on tab $tabId threw: ${e.message}")
        }
        try {
            // Uninstall only when ours is still the installed one: unloading a
            // newer tab's hook would leave a live view with no matcher at all.
            if (installedWorkerHook.get() === serviceWorkerClient) {
                ServiceWorkerControllerCompat.getInstance().setServiceWorkerClient(null)
                installedWorkerHook.set(null)
            }
        } catch (e: Exception) {
            Log.w(TAG, "service worker hook teardown threw: ${e.message}")
        }
    }

    private companion object {
        const val TAG = "BrowserView"

        /**
         * The Service Worker client currently installed on the process-wide
         * [ServiceWorkerControllerCompat]. The controller exposes no read-back
         * of its client, so this is how a disposed tab's hook is uninstalled
         * instead of lingering with a dead view's matcher behind it - and how a
         * disposed OLD tab is stopped from unloading a newer tab's hook.
         */
        private val installedWorkerHook =
            java.util.concurrent.atomic.AtomicReference<ServiceWorkerClientCompat?>(null)
    }
}

/**
 * The tab's id from the native view's CREATION PARAMS - never the Android
 * factory's own [platformViewId], which is Flutter's platform-view id and names
 * nothing across the two sides.
 */
private fun readTabId(creationParams: Any?, platformViewId: Int): Int {
    val raw = (creationParams as? Map<*, *>)?.get("viewId")
    val parsed = when (raw) {
        is Number -> raw.toInt()
        is String -> raw.toIntOrNull()
        else -> null
    }
    if (parsed != null) return parsed
    // Dart always passes the param, so this is a defensive fallback that keeps
    // the channel named after something rather than throwing on the first frame.
    Log.w("BrowserView", "no viewId in creation params; using platform view id $platformViewId")
    return platformViewId
}

/**
 * Registers viewType `dreamplayer/browser`. One per tab; only the selected tab
 * mounts its view, so this is never created alongside the two player factories.
 */
class BrowserViewFactory(
    private val activity: Activity,
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        BrowserView(activity, viewId, messenger, args)
}