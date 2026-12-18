// iOS implementation of the `dreamplayer/browser` platform view: one WKWebView
// behind the Task 5 channel contract, identical to `android/.../BrowserView.kt`
// on the Dart side.
//
// What iOS cannot do, and how this file answers it:
//   * Apple does NOT expose a page's subresource requests to the app, so the
//     "the page loaded a media URL itself" case (which Android sees in
//     `shouldInterceptRequest`) is reported by an injected JS bridge - a
//     `WKUserScript` at document start that hooks `fetch` / `XMLHttpRequest`
//     and posts `performance` resource-timing entries back over the event
//     channel. This is the accepted cost of the platform.
//   * WebKit gives no per-request hook for the content-blocker rules, so the
//     blocked-request counter cannot be filled in here. `blockedCount` answers
//     0 on iOS and the event carries 0: a fabricated number would be worse than
//     an honest zero. The Dart UI already treats 0 as "nothing blocked yet".
//
// Both platforms decide media classification on their own rules
// (`mediaSniffDecision`, the mirror of `lib/services/browser_media_intent.dart`),
// and both emit the SAME event map keys, so Dart decodes either one unchanged.

import Flutter
import Foundation
import UIKit
import WebKit

// MARK: - The media sniff (mirror of lib/services/browser_media_intent.dart)

/// Mirror of `lib/utils/media_extensions.dart`'s `videoExtensions`. Keep the two
/// in step; the source-reading pin in `test/browser_media_intent_test.dart`
/// compares the Kotlin and Swift lists against the Dart one.
private let browserVideoExtensions = [
    ".mkv", ".mp4", ".avi", ".webm", ".mov", ".ts", ".m2ts", ".mts", ".wmv",
    ".flv", ".ogv", ".ogm", ".rmvb", ".mpg", ".mpeg", ".m2v", ".vob", ".3gp",
    ".3g2", ".m4v", ".divx", ".xvid", ".strm", ".m3u", ".m3u8",
]

/// Mirror of `audioExtensions`.
private let browserAudioExtensions = [
    ".m4a", ".flac", ".wav", ".mp3", ".aac", ".ogg", ".oga", ".opus", ".wma",
    ".aiff", ".aif", ".mka", ".ape", ".alac", ".caf",
]

/// Extensions that ARE the offer for a live stream. Also playable extensions,
/// which is why this list is tested before the general one.
private let browserManifestExtensions = [".m3u8", ".mpd", ".strm"]

/// Extensions of the fragments a manifest pulls in - never a whole file.
private let browserSegmentExtensions = [".ts", ".m4s", ".cmfv", ".cmfa", ".aac"]

/// Media MIME types that do not start with `video/` or `audio/`.
private let browserMediaMimeTypes = [
    "application/vnd.apple.mpegurl",
    "application/x-mpegurl",
    "application/mpegurl",
    "application/dash+xml",
    "application/mp4",
    "application/ogg",
    "application/x-matroska",
]

/// MIME types that mean "this is a manifest" rather than a media file. The
/// decision here only needs the extensions above; this list is mirrored so the
/// Dart module's manifest-by-content-type rule has a counterpart if the sheet's
/// kind decision ever moves native, and so the parity pin compares it.
private let browserManifestMimeTypes = [
    "application/vnd.apple.mpegurl",
    "application/x-mpegurl",
    "application/mpegurl",
    "application/dash+xml",
]

/// What a URL the browser captured is worth. The raw strings are the Kotlin
/// mirror's values, so both native sides log and compare identically.
private enum MediaSniff: String {
    /// An ordinary link - let the browser handle it.
    case none
    /// A media link - raise the offer.
    case offer
    /// An HLS/DASH manifest - streams, but not one file.
    case playlist
}

/// Decides what a URL the browser captured is worth, mirroring Dart's
/// `classifyMediaUrl` in `lib/services/browser_media_intent.dart`.
///
/// THE ORDER IS THE FEATURE, and it is the same order as the Dart module:
/// inert targets, the page's own document, manifest, segment, general extension.
/// `.m3u8`/`.mpd`/`.strm` and `.ts`/`.m4s`/`.aac` are ALL playable extensions, so
/// if the manifest and segment tests did not run before the general extension
/// test, one playing stream would offer every fragment as a separate video.
///
/// WHAT IT DOES NOT DO: `alreadyOffered` is the view's per-page state, not a
/// parameter, so "one offer per page per URL" is enforced by the caller.
///
/// WHY IT IS MIRRORED AND NOT SHARED: the Dart side owns the classifier because
/// the sheet and the handoff are Dart, but each platform decides on its own
/// (Android off the UI thread, iOS on the main thread) for every request. Two
/// implementations that DRIFT is the failure mode, so the source-reading pin
/// compares the extension lists against the Dart ones.
private func mediaSniffDecision(
    url: String,
    contentType: String?,
    disposition: String?,
    pageUrl: String
) -> MediaSniff {
    let target = url.trimmingCharacters(in: .whitespacesAndNewlines)
    if target.isEmpty { return .none }

    // 1. Inert browser targets: a `data:` URL is inline bytes the page made and
    //    a `blob:` URL is a handle to them - neither is a link anyone can keep.
    if target.hasPrefix("data:") || target.hasPrefix("blob:") { return .none }

    // 2. The page's own document is not something it loaded.
    if mediaSniffSameDocument(target, pageUrl) { return .none }

    let path = mediaSniffPathOf(target)
    let filename = mediaSniffAttachmentFilename(disposition)

    // 3. A manifest is the offer for a live stream, before the general test.
    if mediaSniffPathEndsWithAny(path, browserManifestExtensions) { return .playlist }

    // 4. A segment is never an offer, however playable its extension is.
    if mediaSniffPathEndsWithAny(path, browserSegmentExtensions) { return .none }

    // 5. Named by the URL, by an attachment's filename, or by a media type.
    let isMedia = mediaSniffIsPlayableMedia(path)
        || (filename.map { mediaSniffIsPlayableMedia($0) } ?? false)
        || (contentType.map { mediaSniffIsMediaContentType($0) } ?? false)
    return isMedia ? .offer : .none
}

/// The URL's path with the query string and fragment removed and percent-escapes
/// decoded, so `a%2Emkv?token=1` still ends in `.mkv`. A URL `URLComponents`
/// cannot parse falls back to the raw text, cut at the first `?` or `#`.
private func mediaSniffPathOf(_ url: String) -> String {
    var path: String
    if let components = URLComponents(string: url), !components.percentDecodedPath.isEmpty {
        path = components.percentDecodedPath
    } else {
        path = url
    }
    if let cut = path.rangeOfCharacter(from: CharacterSet(charactersIn: "?#")) {
        path = String(path[..<cut.lowerBound])
    }
    return path
}

private func mediaSniffPathEndsWithAny(_ path: String, _ extensions: [String]) -> Bool {
    let lower = path.lowercased()
    return extensions.contains { lower.hasSuffix($0) }
}

private func mediaSniffIsPlayableMedia(_ name: String) -> Bool {
    mediaSniffPathEndsWithAny(name, browserVideoExtensions)
        || mediaSniffPathEndsWithAny(name, browserAudioExtensions)
}

private func mediaSniffIsMediaContentType(_ contentType: String) -> Bool {
    let mime = mediaSniffMimeOf(contentType)
    return mime.hasPrefix("video/") || mime.hasPrefix("audio/") || browserMediaMimeTypes.contains(mime)
}

/// `video/mp4; codecs="avc1.4d401f"` -> `video/mp4`.
private func mediaSniffMimeOf(_ contentType: String) -> String {
    let head = contentType.split(separator: ";", maxSplits: 1).first
        ?? Substring(contentType)
    let type = head.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if type.hasPrefix("content-type:") {
        return String(type.dropFirst("content-type:".count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return type
}

/// True when [url] is the document the browser is currently showing. The
/// comparison ignores the fragment and decodes percent-escapes, because a page's
/// own URL is reported the same way by both native sides.
private func mediaSniffSameDocument(_ url: String, _ pageUrl: String) -> Bool {
    if url.isEmpty || pageUrl.isEmpty { return false }
    if mediaSniffWithoutFragment(url) == mediaSniffWithoutFragment(pageUrl) { return true }
    guard
        let a = URLComponents(string: mediaSniffWithoutFragment(url)),
        let b = URLComponents(string: mediaSniffWithoutFragment(pageUrl))
    else { return false }
    return a.host == b.host && a.path == b.path && a.query == b.query
}

private func mediaSniffWithoutFragment(_ url: String) -> String {
    guard let cut = url.range(of: "#") else { return url }
    return String(url[..<cut.lowerBound])
}

/// The filename an `attachment` disposition carries, unquoted. An `inline`
/// disposition is not a download, so it never names a file to keep.
private func mediaSniffAttachmentFilename(_ disposition: String?) -> String? {
    guard let value = disposition, value.lowercased().hasPrefix("attachment") else {
        return nil
    }
    // The raw strings below keep the quotes readable: Swift's raw-string
    // delimiters leave a regex's escaped quote exactly as the engine wants it.
    if let quoted = mediaSniffFirstGroup(value, #"filename[ ]*=[ ]*\"([^\"]*)\""#),
       !quoted.isEmpty {
        return quoted
    }
    // RFC 5987: `filename*=UTF-8''Avengers.2026.mkv`
    if let extended = mediaSniffFirstGroup(value, #"filename[*]=[^']*'[^']*'([^;]+)"#) {
        let raw = extended.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            return raw.removingPercentEncoding ?? raw
        }
    }
    if let bare = mediaSniffFirstGroup(value, #"filename[ ]*=[ ]*([^;]+)"#) {
        let name = bare.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
    return nil
}

private func mediaSniffFirstGroup(_ value: String, _ pattern: String) -> String? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let range = NSRange(value.startIndex..., in: value)
    guard let match = regex.firstMatch(in: value, options: [], range: range),
          match.numberOfRanges > 1,
          let group = Range(match.range(at: 1), in: value)
    else { return nil }
    return String(value[group])
}

// MARK: - The content-blocker rules (Task 10's converter output)

/// The compiled WebKit content-blocker rules, loaded from the converter's
/// output file.
///
/// The path is the contract with Task 10: the Dart store downloads the lists and
/// the converter writes `<app support>/browser_filters/content-blocker.json`,
/// which is the same file the Dart side manages and the file the source-reading
/// pin names.
///
/// MISSING OR STALE LISTS DEGRADE TO NO BLOCKING, NEVER TO A BROKEN PAGE: the
/// compile is asked, and any failure (no file, a non-array file, WebKit
/// rejecting the source) answers nil and the tab simply renders unfiltered.
/// A page that loads with its ads is a better failure than a page that does not
/// load.
private enum BrowserFilterRules {
    /// The Task 10 converter's output, relative to the app support directory.
    static let sourceRelativePath = "browser_filters/content-blocker.json"

    /// `WKContentRuleListStore` persists by identifier; a per-process cache keeps
    /// N open tabs from recompiling the same file N times.
    private static var cachedList: WKContentRuleList?
    private static var cachedStamp: Date?

    /// The compiled list, or nil when there is nothing usable on disk.
    static func load(completion: @escaping (WKContentRuleList?) -> Void) {
        guard
            let support = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first
        else {
            completion(nil)
            return
        }
        let url = support.appendingPathComponent(sourceRelativePath)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            // Missing file is the normal state before Task 10's first download.
            completion(nil)
            return
        }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))
            ?[.modificationDate] as? Date
        if let cachedList, let cachedStamp, cachedStamp == stamp {
            completion(cachedList)
            return
        }
        // Cheap shape check: the content-blocker format is a JSON ARRAY of rule
        // objects, so anything not starting with "[" is not a list this build
        // can use. WebKit is the authority on the rest.
        let source = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.hasPrefix("[") else {
            SBMLog.log("browser: filter list is not a JSON array - no blocking")
            completion(nil)
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(
            withIdentifier: "dreamplayer-browser-filters",
            source: source
        ) { list, error in
            if let error {
                SBMLog.log("browser: filter list rejected - \(error.localizedDescription)")
                completion(nil)
                return
            }
            cachedList = list
            cachedStamp = stamp
            completion(list)
        }
    }
}

// MARK: - The tab's id

/// The tab's id from the native view's CREATION PARAMS - never the Flutter
/// factory's own `viewIdentifier`, which is Flutter's platform-view id and names
/// nothing across the two sides.
///
/// Dart sends the tab id in `creationParams` (`lib/widgets/browser_view.dart`,
/// `{'viewId': controller.viewId}` through the standard codec, so it lands as an
/// `Int`). Both channels are then named by it: `dreamplayer/browser_<tabId>` and
/// `dreamplayer/browser_events_<tabId>`. Reading the factory id instead would
/// silently break every command and event, which is why the fallback logs.
private func readBrowserTabId(_ creationParams: Any?, flutterViewId: Int) -> Int {
    let raw = (creationParams as? [String: Any])?["viewId"]
    let parsed: Int?
    switch raw {
    case let value as Int:
        parsed = value
    case let value as NSNumber:
        parsed = value.intValue
    case let value as String:
        parsed = Int(value)
    default:
        parsed = nil
    }
    if let parsed { return parsed }
    // Dart always passes the param, so this is a defensive fallback that keeps
    // the channel named after something rather than throwing on the first frame.
    NSLog("[BrowserView] no viewId in creation params; using platform view id \(flutterViewId)")
    return flutterViewId
}

// MARK: - The platform view

/// Factory registered for `dreamplayer/browser` in `AppDelegate`, beside
/// `dreamplayer/exo_player` and `dreamplayer/airplay`. One per tab; only the
/// selected tab mounts its view (see `lib/models/browser_tab.dart`).
final class BrowserViewFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        super.init()
    }

    func create(
        withFrame frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?
    ) -> FlutterPlatformView {
        // UIKit platform views are created on the platform (main) thread, so the
        // MainActor-isolated BrowserView init is safe to assume here.
        MainActor.assumeIsolated {
            BrowserView(messenger: messenger, viewId: viewId, frame: frame, args: args)
        }
    }

    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }
}

// MARK: - The JS media bridge

/// The page-side half of the subresource sniff. Apple does not tell the app what
/// a page loads, so this script is injected at document start and reports back
/// over the same event channel:
///   * `performance.getEntriesByType('resource')` - what the page already loaded
///     by the time its `load` event fires;
///   * hooked `fetch` / `XMLHttpRequest` - what it loads afterwards, which is
///     where a play button's resolved manifest usually lands.
///
/// The native side classifies every URL with the same rules as Android; this
/// script only carries the strings, so it filters nothing and decides nothing.
/// `data:` and `blob:` URLs are dropped here because no renderer can refetch
/// them, and every URL is posted once per document so a replay cannot flood the
/// offer sheet.
private enum BrowserMediaBridge {
    static let source = """
    (function () {
      var handler = window.webkit
        && window.webkit.messageHandlers
        && window.webkit.messageHandlers.dreamplayerBrowser;
      if (!handler) { return; }
      var seen = {};
      function report(url) {
        if (!url || typeof url !== "string") { return; }
        if (url.indexOf("data:") === 0 || url.indexOf("blob:") === 0) { return; }
        if (seen[url]) { return; }
        seen[url] = 1;
      }
      function postAll() {
        var pending = [];
        for (var key in seen) {
          if (seen[key] === 1) {
            seen[key] = 2;
            pending.push(key);
          }
        }
        if (pending.length === 0) { return; }
        try { handler.postMessage({ urls: pending }); } catch (error) { }
      }
      function track(url) {
        report(url);
        // Hooked requests are the interesting ones, so post them as they happen
        // rather than waiting for the load event.
        postAll();
      }
      var fetchImpl = window.fetch;
      if (fetchImpl) {
        window.fetch = function (input, init) {
          try {
            if (typeof input === "string") {
              track(input);
            } else if (input && input.url) {
              track(input.url);
            }
          } catch (error) { }
          return fetchImpl.apply(this, arguments);
        };
      }
      var openImpl = XMLHttpRequest.prototype.open;
      if (openImpl) {
        XMLHttpRequest.prototype.open = function (method, url) {
          try { track(String(url)); } catch (error) { }
          return openImpl.apply(this, arguments);
        };
      }
      function reportResources() {
        try {
          var entries = performance.getEntriesByType("resource");
          for (var i = 0; i < entries.length; i++) {
            if (entries[i] && entries[i].name) { report(entries[i].name); }
          }
          postAll();
        } catch (error) { }
      }
      if (document.readyState === "complete") {
        reportResources();
      } else {
        window.addEventListener("load", function () { reportResources(); });
      }
    })();
    """
}

/// Receives the bridge's posts and forwards the URL list to the owning tab.
private final class BrowserScriptRelay: NSObject, WKScriptMessageHandler {
    /// Set by the owning view once it exists.
    var onUrls: (([String]) -> Void)?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? [String: Any] else { return }
        let urls = body["urls"] as? [String] ?? []
        if urls.isEmpty { return }
        onUrls?(urls)
    }
}

/// One `WKWebView` per tab behind the Task 5 channel contract: same method
/// names, same event map keys, same event wire values as
/// `android/.../BrowserView.kt`, so the Dart `BrowserController` is identical on
/// both platforms.
///
/// THE CHANNEL IS NAMED BY THE TAB, NOT BY THIS VIEW'S id - see
/// [readBrowserTabId].
///
/// A web fault must not take playback or the app down: every hook here is
/// main-thread and answers its decision handler on every path, and a missing
/// filter list degrades to no blocking rather than to a page that will not load.
///
/// THE THREE WEBKIT DELEGATES ARE DECLARED, NOT IMPLIED. The class below assigns
/// `self` to `web.navigationDelegate`, `web.uiDelegate` and `download.delegate`,
/// and those properties are typed `(any WKNavigationDelegate)?` /
/// `(any WKUIDelegate)?` / `(any WKDownloadDelegate)?` - so the conformance has
/// to be in the inheritance clause. Even past that, with no conformance declared
/// Swift infers no `@objc` for the members (SE-0160 limits inference to
/// overrides, satisfied requirements and `dynamic`), so the delegate callbacks
/// would not reach the Objective-C runtime at all. The sample-buffer PiP
/// delegate in `AvPlayerView.swift` has the same shape; both are pinned by
/// `tool/ios_native_check.py`'s protocol-conformance rule and by the Dart
/// source-reading pin in `test/ios_browser_view_test.dart`.
@MainActor
final class BrowserView: NSObject,
    FlutterPlatformView,
    FlutterStreamHandler,
    WKNavigationDelegate,
    WKUIDelegate,
    WKDownloadDelegate
{

    // The tab's id: it names this view's two channels.
    private let tabId: Int

    private let container: UIView
    private let webView: WKWebView

    private let methodChannel: FlutterMethodChannel
    private let eventChannel: FlutterEventChannel
    private var eventSink: FlutterEventSink?

    /// The document currently shown, for the "same document" sniff rule.
    private var pageUrl: String = ""

    /// URLs already offered on this page, so one manifest cannot become hundreds
    /// of offers and a replay of the same request cannot raise the sheet twice.
    private var offeredUrls: Set<String> = []

    /// The ad-block default is ON, matching the Dart store's default. The user's
    /// real choice arrives as `setAdBlockEnabled` on the first frame.
    private var adBlockEnabled = true

    /// The compiled filter list, nil until the file is on disk and compiles.
    private var ruleList: WKContentRuleList?

    /// The User-Agent the handoff should present, when `open` supplied one.
    private var customUserAgent: String?

    private var progressObservation: NSKeyValueObservation?
    private var titleObservation: NSKeyValueObservation?

    /// Receives the JS bridge's posts. A separate object because the handler must
    /// be installed while the configuration is built, before `self` exists, and
    /// one per tab so a page's URLs reach the tab that loaded it.
    private let scriptRelay: BrowserScriptRelay

    /// The message name the injected JS bridge posts to. The Dart side never
    /// sees it; it is the page -> app hop the subresource sniff rides on.
    private static let messageHandlerName = "dreamplayerBrowser"

    /// The app's dark scaffold colour, so the browser never flashes white on
    /// open. The WKWebView itself is transparent and paints the page over it.
    private static let darkBackground = UIColor(
        red: 14.0 / 255.0, green: 14.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0
    )

    init(messenger: FlutterBinaryMessenger, viewId: Int64, frame: CGRect, args: Any?) {
        let tab = readBrowserTabId(args, flutterViewId: Int(viewId))
        tabId = tab

        let container = UIView(frame: frame)
        container.backgroundColor = Self.darkBackground
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        let configuration = WKWebViewConfiguration()
        let content = configuration.userContentController
        let relay = BrowserScriptRelay()
        // The media bridge rides on the same controller as the filter list, at
        // document start so a page's own scripts cannot beat it to a URL.
        content.addUserScript(
            WKUserScript(
                source: BrowserMediaBridge.source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
        )
        // The relay, not self: the handler is installed while the configuration
        // is built, before super.init has run.
        content.add(relay, name: Self.messageHandlerName)

        let web = WKWebView(frame: container.bounds, configuration: configuration)
        // Transparent, never the platform default white: the dark container
        // shows through until the page paints its own background.
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.allowsBackForwardNavigationGestures = true
        container.addSubview(web)

        methodChannel = FlutterMethodChannel(
            name: "dreamplayer/browser_\(tab)", binaryMessenger: messenger
        )
        eventChannel = FlutterEventChannel(
            name: "dreamplayer/browser_events_\(tab)", binaryMessenger: messenger
        )
        self.container = container
        webView = web
        scriptRelay = relay
        super.init()

        // The relay cannot capture self before super.init, so the wire-up is set
        // here instead; the handler itself was installed with the configuration.
        scriptRelay.onUrls = { [weak self] urls in
            self?.onScriptMediaUrls(urls)
        }
        web.navigationDelegate = self
        web.uiDelegate = self

        // KVO is the only progress signal WebKit gives: estimatedProgress is a
        // 0..1 FRACTION already, so there is no percent conversion to get wrong.
        progressObservation = web.observe(\.estimatedProgress, options: [.new]) {
            [weak self] observed, _ in
            let value = observed.estimatedProgress
            Task { @MainActor [weak self] in self?.emitProgress(value) }
        }
        titleObservation = web.observe(\.title, options: [.new]) { [weak self] observed, _ in
            let title = observed.title ?? ""
            Task { @MainActor [weak self] in self?.emitTitle(title) }
        }

        eventChannel.setStreamHandler(self)
        methodChannel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }

        // The filter list compiles asynchronously and lands when it lands; until
        // then the tab has no rules, which is the documented degradation.
        BrowserFilterRules.load { list in
            Task { @MainActor [weak self] in
                guard let self, let list else { return }
                self.ruleList = list
                if self.adBlockEnabled {
                    self.webView.configuration.userContentController.add(list)
                }
            }
        }
    }

    // MARK: - FlutterPlatformView

    func view() -> UIView { container }

    func dispose() {
        methodChannel.setMethodCallHandler(nil)
        eventChannel.setStreamHandler(nil)
        eventSink = nil
        progressObservation?.invalidate()
        progressObservation = nil
        titleObservation?.invalidate()
        titleObservation = nil
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        if let ruleList {
            webView.configuration.userContentController.remove(ruleList)
            self.ruleList = nil
        }
        // Uninstalling the handler releases the tab's relay with it; a disposed
        // view must not leave a message handler a page can still post to.
        webView.configuration.userContentController
            .removeScriptMessageHandler(forName: Self.messageHandlerName)
        webView.stopLoading()
        webView.removeFromSuperview()
    }

    // MARK: - FlutterStreamHandler

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        eventSink = events
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        eventSink = nil
        return nil
    }

    // MARK: - Commands from Dart

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "open":
            let args = call.arguments as? [String: Any]
            let url = args?["url"] as? String ?? ""
            guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                result(FlutterError(code: "bad_args", message: "url required", details: nil))
                return
            }
            let headers = args?["headers"] as? [String: String] ?? [:]
            let userAgent = args?["userAgent"] as? String
            open(url, headers: headers, userAgent: userAgent)
            result(nil)
        case "reload":
            webView.reload()
            result(nil)
        case "goBack":
            if webView.canGoBack { webView.goBack() }
            result(nil)
        case "goForward":
            if webView.canGoForward { webView.goForward() }
            result(nil)
        case "canGoBack":
            result(webView.canGoBack)
        case "canGoForward":
            result(webView.canGoForward)
        case "setAdBlockEnabled":
            adBlockEnabled = call.arguments?["enabled"] as? Bool ?? true
            applyAdBlockState()
            result(nil)
        case "blockedCount":
            // WebKit gives the app no per-request hook, so this stays 0 on iOS.
            // See the note at the top of this file.
            result(0)
        case "closeTab":
            // The platform view itself is torn down by Flutter when the widget
            // unmounts, which is what calls dispose(). This only stops the tab's
            // own work so nothing keeps a dead channel busy in between.
            offeredUrls.removeAll()
            webView.stopLoading()
            SBMLog.log("browser: closeTab: tab \(tabId) stopped")
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func open(_ url: String, headers: [String: String], userAgent: String?) {
        if let userAgent, !userAgent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            webView.customUserAgent = userAgent
            customUserAgent = userAgent
        } else {
            webView.customUserAgent = nil
            customUserAgent = nil
        }
        // A fresh document starts a fresh offer set, or a manifest already
        // offered on the previous page could never be offered again.
        offeredUrls.removeAll()
        pageUrl = ""
        webView.stopLoading()
        guard let target = URL(string: url) else {
            emitError("That address could not be parsed")
            return
        }
        var request = URLRequest(url: target)
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        webView.load(request)
        SBMLog.log("browser: open: tab \(tabId) \(url)")
    }

    /// Adds or removes the compiled list for the live toggle. WebKit has no
    /// per-rule enable switch, so the toggle is an add/remove of the whole list:
    /// removing it stops every rule at once and applies to requests made from
    /// then on, which is the observable behaviour the user asked for.
    private func applyAdBlockState() {
        let content = webView.configuration.userContentController
        guard let ruleList else {
            // No list on disk (or it did not compile): turning the toggle either
            // way is a no-op, which is the honest "nothing to block with" state.
            return
        }
        if adBlockEnabled {
            content.add(ruleList)
        } else {
            content.remove(ruleList)
        }
        // WebKit never counts a block for us (see the note at the top of this
        // file), so the event is the Dart UI's cue that the count may have moved:
        // turning the filter off makes every already-blocked request count as
        // nothing, and the tab's counter follows.
        emitBlockedCount(0)
    }

    // MARK: - Events to Dart

    private func emit(_ event: [String: Any]) {
        guard let eventSink else { return }
        eventSink(event)
    }

    private func emitUrlChanged(_ url: String) {
        emit(["event": "urlChanged", "url": url])
    }

    private func emitTitle(_ title: String) {
        guard !title.isEmpty else { return }
        emit(["event": "titleChanged", "title": title])
    }

    /// [fraction] is a 0..1 FRACTION, never a percentage: the Dart side clamps
    /// 0..1 and a percent would render a permanently full progress bar.
    private func emitProgress(_ fraction: Double) {
        emit(["event": "progress", "progress": min(1, max(0, fraction))])
    }

    private func emitBlockedCount(_ count: Int) {
        emit(["event": "blockedCount", "count": count])
    }

    private func emitError(_ message: String) {
        emit(["event": "error", "message": message])
    }

    private func emitPopup(url: String, userGesture: Bool) {
        emit(["event": "popupRequested", "url": url, "userGesture": userGesture])
    }

    /// Raises the media offer. [headers] is what the handoff needs to fetch the
    /// URL later - cookies, a Referer, a User-Agent - because the browser's own
    /// request worked and a plain later fetch may not.
    private func emitMediaDetected(
        url: String,
        contentType: String?,
        suggestedFilename: String?,
        contentDisposition: String?
    ) {
        let page = pageUrl
        let agent = customUserAgent
        let store = webView.configuration.websiteDataStore.httpCookieStore
        // getAllCookies answers off the main thread, so the map is built there
        // and the emit is handed back to the main actor.
        store.getAllCookies { cookies in
            var headers: [String: String] = [:]
            if !page.isEmpty { headers["Referer"] = page }
            if let agent, !agent.isEmpty { headers["User-Agent"] = agent }
            let jar = cookies.filter { cookie in
                // Only the cookies for the offer's host: that is the host a
                // later fetch hits, and shipping another site's session cookies
                // would be both useless and a leak.
                let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                let host = browserCookieHost(url)
                return host == domain || host.hasSuffix("." + domain)
            }.map { "\($0.name)=\($0.value)" }
            if !jar.isEmpty { headers["Cookie"] = jar.joined(separator: "; ") }
            // Weak, so a cookie read in flight when the tab closes cannot keep
            // the view (and its whole web view) alive past dispose().
            Task { @MainActor [weak self] in
                self?.emit([
                    "event": "mediaDetected",
                    "url": url,
                    "headers": headers,
                    "suggestedFilename": suggestedFilename,
                    "contentDisposition": contentDisposition,
                    // Android's response has no Content-Type to send here; iOS
                    // usually does (the attachment path), so the key is included
                    // whenever there is one. Dart ignores unknown keys.
                    "contentType": contentType,
                ])
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let url = navigationAction.request.url?.absoluteString ?? ""
        // A new-window request is not ours to allow or block: createWebViewWith
        // decides and reports it, so the policy is always "yes" and the delegate
        // does the work.
        if navigationAction.targetFrame == nil {
            decisionHandler(.allow)
            return
        }
        // A tapped media link is offered instead of navigated to, which is the
        // second of the two capture sources (the first is the JS bridge).
        let decision = sniffDecision(url: url, contentType: nil, disposition: nil)
        if decision != .none {
            SBMLog.log("browser: tap offered, navigation suppressed: \(url)")
            offerOnce(url: url, decision: decision, contentType: nil, disposition: nil)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if navigationResponse.canShowMIMEType {
            decisionHandler(.allow)
            return
        }
        // The web view cannot display it, so this is the attachment case - the
        // one place a response header reaches this side. `Content-Disposition`
        // and the suggested filename are read here.
        let url = navigationResponse.response.url?.absoluteString ?? ""
        let contentType = navigationResponse.response.mimeType
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")
        let suggested = navigationResponse.response.suggestedFilename
        let decision = sniffDecision(
            url: url, contentType: contentType, disposition: disposition
        )
        if decision != .none {
            SBMLog.log("browser: media offer: \(url)")
            offerOnce(
                url: url,
                decision: decision,
                contentType: contentType,
                disposition: disposition,
                suggestedFilename: suggested
            )
            decisionHandler(.cancel)
            return
        }
        // Not media: the app's own downloader takes one file and this browser's
        // job is the media handoff, so a non-media attachment is dropped rather
        // than half-downloaded. Flagging this as the first thing to revisit if a
        // user asks to save a PDF from a page.
        SBMLog.log("browser: download dropped (not media): \(url)")
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        let target = webView.url?.absoluteString ?? ""
        // A different document starts a fresh offer set.
        if target != pageUrl { offeredUrls.removeAll() }
        pageUrl = target
        emitUrlChanged(target)
        emitProgress(0)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        let target = webView.url?.absoluteString ?? ""
        if target != pageUrl {
            offeredUrls.removeAll()
            pageUrl = target
            emitUrlChanged(target)
        }
    }

    func webView(
        _ webView: WKWebView,
        didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!
    ) {
        // A redirect changes the document's URL, and the offer set belongs to the
        // old one.
        let target = webView.url?.absoluteString ?? ""
        if target != pageUrl { offeredUrls.removeAll() }
        pageUrl = target
        emitUrlChanged(target)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        emitProgress(1)
        let target = webView.url?.absoluteString ?? ""
        if target != pageUrl {
            // A single-page app changed the URL without a provisional navigation.
            pageUrl = target
            emitUrlChanged(target)
        }
        emitTitle(webView.title ?? "")
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        let nsError = error as NSError
        // A cancelled navigation is the browser's own decision (an offered media
        // link, a suppressed popup), not a failure the user needs to see.
        if nsError.code == NSURLErrorCancelled { return }
        emitError(error.localizedDescription)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // The renderer died under us. Nothing to recover but to say so, and to
        // leave the tab's state alone so the toolbar can reload it.
        emitError("The web page stopped unexpectedly")
    }

    // A download the page started anyway (an `<a download>` tap, or a
    // `Content-Disposition` the web view refused). Both of these are
    // WKNavigationDelegate members in Apple's SDK - `webView(_:navigationResponse:didBecome:)`
    // and `webView(_:navigationAction:didBecome:)`, verified against Apple's docs
    // JSON - NOT WKDownloadDelegate members, which is why they live here. This
    // browser does not save files itself (the app's own downloader, driven by
    // the sheet, does), so a real WKDownload is cancelled rather than
    // half-written into a temp file nobody can reach.
    func webView(
        _ webView: WKWebView,
        navigationResponse: WKNavigationResponse,
        didBecome download: WKDownload
    ) {
        download.delegate = self
        SBMLog.log("browser: download refused (the app's own downloader saves): \(download.originalRequest?.url?.absoluteString ?? "")")
        download.cancel()
    }

    func webView(
        _ webView: WKWebView,
        navigationAction: WKNavigationAction,
        didBecome download: WKDownload
    ) {
        download.delegate = self
        SBMLog.log("browser: download refused (the app's own downloader saves): \(download.originalRequest?.url?.absoluteString ?? "")")
        download.cancel()
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Unlike Android's onCreateWindow, iOS DOES hand us the URL here, so no
        // throwaway web view is needed to read one back.
        let url = navigationAction.request.url?.absoluteString ?? ""
        // iOS exposes no user-gesture flag, so a real link activation
        // (navigationType == .linkActivated) is the only honest proxy. A scripted
        // window.open reports not-user-initiated, which is exactly the case the
        // design drops.
        let userGesture = navigationAction.navigationType == .linkActivated
        if url.isEmpty {
            SBMLog.log("browser: popup dropped (no url, userGesture=\(userGesture))")
            return nil
        }
        emitPopup(url: url, userGesture: userGesture)
        // Dart opens its own tab; this view does not become a second browser.
        return nil
    }

    // MARK: - WKDownloadDelegate

    // The two `didBecome download` members that used to sit here are
    // WKNavigationDelegate members in Apple's SDK (verified against the docs
    // JSON), not WKDownloadDelegate members, so they live in that section above.
    // What is left below is the WKDownloadDelegate protocol itself.

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        // Required by the protocol; nil means "do not save". Every download that
        // reaches this tab was already cancelled above, so this is unreachable
        // except as the contract's shape.
        completionHandler(nil)
    }

    func downloadDidFinish(_ download: WKDownload) {
        // Nothing to report: no file was written.
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        // A cancelled download reports a cancellation error. That is our own
        // decision, not a page failure the user needs an error surface for.
    }

    // MARK: - The JS media bridge

    /// The JS bridge's URL list, classified and offered like any other capture.
    /// Apple gives the app no request here, so `contentType` and the disposition
    /// are nil and the URL's extension decides - which is the documented
    /// extension-first rule.
    private func onScriptMediaUrls(_ urls: [String]) {
        for url in urls {
            let decision = sniffDecision(url: url, contentType: nil, disposition: nil)
            if decision != .none {
                SBMLog.log("browser: script loaded media (\(decision.rawValue)): \(url)")
                offerOnce(url: url, decision: decision, contentType: nil, disposition: nil)
            }
        }
    }

    // MARK: - The offer pipeline

    /// [mediaSniffDecision] wrapped so a page cannot be lost to a bad URL: any
    /// failure answers "nothing to offer" and logs, because a page that renders
    /// without its ad is better than a page that does not render.
    ///
    /// The wrapper also carries the guard a future caller needs: an empty URL is
    /// never offered, however the classifier is called.
    private func sniffDecision(
        url: String,
        contentType: String?,
        disposition: String?
    ) -> MediaSniff {
        guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .none
        }
        return mediaSniffDecision(
            url: url, contentType: contentType, disposition: disposition, pageUrl: pageUrl
        )
    }

    /// Offers a URL already classified as media, once per page per URL. The dedupe
    /// is what stops one manifest becoming hundreds of offers, and a replay of the
    /// same request from raising the sheet twice.
    private func offerOnce(
        url: String,
        decision: MediaSniff,
        contentType: String?,
        disposition: String?,
        suggestedFilename: String? = nil
    ) {
        switch decision {
        case .playlist:
            SBMLog.log("browser: media offer (playlist): \(url)")
        case .offer:
            break
        case .none:
            // The caller checks first, so this only guards a future caller.
            return
        }
        // One offer per page per URL.
        guard !offeredUrls.contains(url) else { return }
        offeredUrls.insert(url)
        emitMediaDetected(
            url: url,
            contentType: contentType,
            suggestedFilename: suggestedFilename ?? mediaSniffAttachmentFilename(disposition),
            contentDisposition: disposition
        )
    }
}

/// The offer URL's host, without the scheme's userinfo or port - `URLComponents`
/// strips both, which is what the cookie-domain comparison needs, and the result
/// is what the cookie-domain comparison in [BrowserView.emitMediaDetected] uses.
private func browserCookieHost(_ url: String) -> String {
    (URLComponents(string: url)?.host ?? "").lowercased()
}
