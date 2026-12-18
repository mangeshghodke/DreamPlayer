# In-app browser behind the home "+", with a Stream / Download handoff

Status: proposed (2026-12-18). Supersedes nothing. Covers roadmap item #11.

## Intent and the why

The user wants a browser reachable from the home "+" menu so a site can be
opened in the app, a video link tapped, and that video either played by
DreamPlayer or saved to the device. They asked for ad blocking and for tabs,
including popups opening as tabs.

This is not a general-purpose browser project. The browser exists to get a
media link from a page into the player, so every decision below trades
browser completeness for that handoff being reliable.

## Goals

- A "Browser" row in the home "+" sheet opens a browser screen.
- Multiple tabs; a popup (with a user gesture) opens as a new tab.
- Ad blocking enforced on both platforms from public filter lists.
- A tapped media link offers **Stream** or **Download** instead of navigating.
- A media URL that a page loads on its own (a play button resolving a link)
  is detected and offered the same way.
- Stream hands off to the existing `PlayerScreen` path with the headers the
  request needs; Download uses the existing `DownloadManager`.
- Android: a WebView fault must not take playback or the app down.

## Non-goals and anti-goals

- **No site-specific extractors.** No decrypting a site's stream API, no
  Cloudflare or bot-challenge bypass, no rotating-host handling. Any
  site-specific work of that kind exists to defeat access controls on
  infringing copies and is out of scope permanently, not deferred.
- No cosmetic / element-hiding filtering in v1 (network-level blocking only).
- No bookmarks, history, password manager, sync, or incognito in v1.
- No yt-dlp or platform-stream resolution.
- The browser does not download non-media files in v1.

## Constraints found in the project

- **No new iOS dependency mechanism.** The repo has had no CocoaPods since
  2026-11-21 and every iOS dependency is SPM, which rules out a Flutter
  browser plugin whose iOS side needs a Podfile.
- **New Swift files must be registered in `project.pbxproj`** -
  `tool/ios_native_check.py` fails with "on disk but not in any
  PBXSourcesBuildPhase". Every prior omission compiled to nothing and died at
  link with `Undefined symbol`.
- **The Android WebView has aborted this device's process once.** Loading
  `libwebviewchromium.so` (via `WebSettings.getDefaultUserAgent`) ended in an
  fdsan abort in `fdopendir` - a native abort no Kotlin handler can catch. The
  UA read was re-pointed at `PackageManager` instead, but a real browser loads
  the same library. This was a live risk, not a theoretical one - and the
  2026-12-18 spike installed a plain `WebView` on the same device and measured
  it safe, including the exact `libwebviewchromium.so` load that aborted before.
  The evidence is scoped, not final: **not reproduced on 159.0.8154.107 as of
  2026-12-18; the 2026-12-09 tombstone was on WebView 158**, a different
  provider build, so the faulting condition is shown dormant on this build and
  not retired - re-run this gate after any WebView provider update. See
  "Verification gates" for the measured lines.
- **iOS does not expose a page's subresource requests to the app**, so the
  "the page loaded a media URL" case needs a JS bridge.
- **Headers:** the player already carries `VideoItem.httpHeaders` and exposes
  a `requestHeaders` channel method, so a browser handoff can send Referer,
  Cookie and User-Agent with no new native plumbing.
- **App Store review.** An in-app browser whose purpose is fetching streaming
  video is a review risk (Guideline 1.1 / 1.4). Keep the framing and the
  strings on "open your own links"; never market it around any site.
- **Licence.** uBlock Origin's code is GPL-3.0 and is a WebExtension, so it
  cannot and will not be used. EasyList / EasyPrivacy are dual-licensed
  GPL-3.0 or CC-BY-SA-3.0; the uBlock and AdGuard lists are GPL-3.0. Lists are
  therefore **downloaded at runtime, never bundled**, and credited in
  Settings → About. Bundling GPL data into a distributed APK is the kind of
  thing that is avoidable for free.
- **`minSdk` is 24 and nothing overrides it** (`minSdk = flutter.minSdkVersion`,
  Flutter 3.47.2's default). The chosen Android ad-block wrapper declares
  minSdk 26, so the manifest merge conflicts - see the open question below.
- **`isPlayableMedia` already calls HLS things "media"** - verified in
  `lib/utils/media_extensions.dart`: `videoExtensions` contains `.ts`, `.m2ts`,
  `.m3u` and `.m3u8`. So a naive extension check fires the offer sheet on every
  segment of a playing HLS stream, not just the manifest. The sniffer must
  separate manifests from segments - see the open question below.

## Approaches considered

**A. A Flutter browser plugin** (`flutter_inappwebview`, MIT). Tabs, popups,
request interception and a download callback all come built in, so it is the
fastest to build. Rejected: it is a large new dependency, and its iOS side has
historically required CocoaPods, which this repo has deliberately avoided.

**B. Native surfaces on both sides** - a Kotlin WebView and a Swift WKWebView
behind method channels, matching how the player, files, SMB and WebDAV
surfaces already work. Chosen: no new iOS build mechanism, full control over
request interception (needed for both ad blocking and media detection), and it
matches the repo's one existing pattern rather than introducing a second.

**C. No browser** - register a share / "Open with" target so a link copied in
Safari or Chrome lands straight in the player. Rejected: no ad-block, no tabs,
no in-app browsing, and it does not answer the request.

## The design

### Dart layer

`lib/models/browser_tab.dart` - `BrowserTab`: id, url, title, favicon path
(optional), isLoading, canGoBack, canGoForward, blockedCount, detectedUrls.

`lib/services/browser_controller.dart` - `BrowserController`, one per tab,
wrapping the `dreamplayer/browser_<id>` MethodChannel plus an EventChannel,
mirroring `ExoPlayerController`: `open(url, headers, userAgent)`, `stop`,
`reload`, `goBack`, `goForward`, `canGoBack`, `canGoForward`, `closeTab`,
`setAdBlockEnabled(bool)`, plus streams for `url`, `title`, `progress`,
`events`.

`lib/widgets/browser_view.dart` - `BrowserView(controller:)`, a
`PlatformViewLink` + `initExpensiveAndroidView` (the same hybrid-composition
pattern the player uses; a WebView needs real touch and keyboard focus, which a
virtual-display texture does not give).

`lib/screens/browser_screen.dart` - the UI: a tab strip (titles + close + a
"+" tab), a toolbar (back / forward / reload / address field / progress), the
`BrowserView` filling the rest, and a bottom sheet that appears when a media
link is captured.

`lib/services/browser_media_intent.dart` - pure logic, unit-tested: decides
whether a captured URL is a media offer. Inputs: URL, response Content-Type,
`Content-Disposition`, whether it is the page's own document. Output:
`BrowserMediaIntent.stream | .download | .navigate`. Uses the existing
`isPlayableMedia` for the extension check and accepts the common media MIME
families plus `attachment` with a media filename.

**Classification is extension-first, with a probe only where it earns its keep.**
Neither platform hands the app response headers for requests it lets through -
Android's `shouldInterceptRequest` sees the request and returns its own response,
and iOS only reads `mimeType` / `suggestedFilename` on the main-frame navigation
(JS resource-timing entries carry no response headers at all). So the URL's
extension decides first. A HEAD probe runs from Dart only when the extension is
absent or ambiguous (a query-string URL like the signed R2 example, or no
extension at all), and when even that cannot run the offer is made
extension-only. The consequence, stated plainly: the two platforms can
occasionally classify the same link differently, and the sheet says "Stream"
either way. Relaying every subresource through the app to see headers was
considered and rejected - it would put the app on the network path for every
image and script on every page.

### Media capture - the core of the feature

Two sources feed one decision:

1. **A tapped link.** `shouldOverrideUrlLoading` (Android) and
   `decidePolicyFor navigationAction` (iOS) see the navigation before it
   happens. If it is a media offer, we do not navigate; the sheet appears.
2. **A URL the page loads itself.** Android sees every request in
   `shouldInterceptRequest`; the ad-block check runs first and the media check
   second, so a blocked ad is never mistaken for media. iOS cannot see these,
   so an injected JS bridge reports them: `performance` resource-timing entries
   plus hooked `fetch` / `XMLHttpRequest`, posted back over the EventChannel.

Both paths dedupe per tab, ignore `data:` / `blob:`, ignore the page's own
document URL, and ignore URLs already offered in this tab.

### Handoff

- **Stream** builds a `VideoItem` (uri, `resumeKey: 'url:<url>'`, title, and
  `httpHeaders` assembled from `CookieManager` on Android / `WKHTTPCookieStore`
  on iOS, plus Referer and User-Agent) and pushes `PlayerScreen` exactly the
  way `home_screen._playUrlDialog` already does.
- **Download** builds the same `VideoItem` and calls
  `DownloadManager.startDownload(video)`, so the notification, progress,
  cancel and the home-screen download list come for free. On iOS the existing
  download gate applies; streaming stays ungated.

### Ad blocking

- Android: **our own pure-Kotlin matcher**, not a native engine. The
  `adblock-rust` Kotlin wrapper was the first choice and was dropped because it
  declares minSdk 26 while this app runs 24, and raising minSdk would drop the
  Fire TV Stick (API 25) the repo supports, tests against and publishes for.
  `android/.../AdBlockEngine.kt` follows the shape that works at this scale:
  host-only rules (the large majority of any list) hashed to a 64-bit key in a
  sorted `LongArray` with binary search over host and parent domains, conditions
  packed into a parallel `IntArray`; complex rules (path, regex, `$domain=`)
  indexed by their longest word token, with lazily compiled regexes and a small
  always-check set. Roughly 12 bytes per rule keeps a million rules near 12 MB.
  Matching runs off the UI thread (`shouldInterceptRequest` is called off it).
  No scriptlets and no cosmetic hiding in v1, which is already a non-goal, so a
  Kotlin matcher costs nothing we wanted.
- iOS: the same lists converted to the WebKit content-blocker JSON format by a
  small `tool/` converter, compiled once through
  `WKContentRuleListStore.compileContentRuleList` and attached with
  `userContentController.add`.
- Lists are downloaded on first browser use and refreshed weekly, with a
  Settings row (Browser section) showing the ad-block toggle, the list state
  and the last update, and a per-tab blocked counter surfaced in the UI.
- Attribution in Settings → About, as the licences require.
- **Two traps worth building in from the first commit.** (1) Service Worker
  requests bypass `shouldInterceptRequest` entirely, so `ServiceWorkerControllerCompat`
  needs its own hook or a page's ads sail straight through. (2) A blocked Service
  Worker response must be a failure (403), never an empty 200 - a 200 is cached
  by the worker and the page stays broken even after the rule is removed.

### What the sniffer offers (HLS/DASH, decided)

**Manifests are in scope; segments are not.** A page's `.m3u8` / `.mpd` is
offered like any other media link, but the `.ts` / `.m4s` / `.aac` segment URLs
it then spawns are excluded, so a normal HLS page fires the sheet once, not
three hundred times. One offer per page per URL, and Download refuses a
playlist outright with a message that says saving a playlist is not saving a
video - the existing `DownloadManager` writes one file and has no segment-joining
path. Direct links (`.mkv`, `.mp4`, ...) behave exactly as before.

### Tabs and popups

Android `WebChromeClient.onCreateWindow` and iOS
`WKUIDelegate.createWebViewWith` both emit a `popupRequested` event carrying
the URL and whether the gesture came from the user. A user-gesture popup
becomes a new tab; a scripted `window.open` with no gesture is dropped.
Closing the last tab closes the browser screen.

**One web view is mounted at a time.** Hybrid-composition platform views are
created and destroyed with the Flutter widget, so carrying N live WebViews would
put N browsers' memory next to the 4K decoder pressure this app already
survives on a 192 MB heap. Every tab keeps its state (url, title, blocked
count, history depth) in Dart; only the selected tab mounts its platform view,
and switching tabs reloads that view from its URL. Scroll position within a page
is not preserved across a switch in v1.

**The Browser row is gated on `!isTvMode()`.** The "+" sheet is offered on TV
today, so the row would land there by default, and a D-pad browsing surface is a
second test matrix on a box that matters here: focus has to reach into the web
content and the address bar needs the `TvTextField` skipTraversal pattern rather
than auto-opening the IME. Gate the row, never the whole "+" sheet - the same
rule as the touch-only rows elsewhere in Settings.

### Channel contract

`dreamplayer/browser_<id>`, one per tab, same shape as `dreamplayer/exo_<id>`.
Methods: `open(url, headers, userAgent)`, `stop`, `reload`, `goBack`,
`goForward`, `canGoBack`, `canGoForward`, `closeTab`, `setAdBlockEnabled(bool)`,
`getBlockedCount`. Events: `urlChanged`, `titleChanged`, `progress`,
`didStart`, `didFinish`, `mediaDetected` (url, headers, suggestedFilename,
contentDisposition, source), `popupRequested` (url, userGesture),
`blockedCount`, `error`.

### Android specifics

`android/.../BrowserView.kt` registers viewType `dreamplayer/browser` in
`MainActivity` alongside the two player factories. It owns one `WebView` with
a `WebViewClient` (ad block, then media sniff, then fall-through navigation) and
a `WebChromeClient` (popups, progress, title). Cleartext is already permitted
app-wide, so `http://` links need no change. The WebView's own cookie jar is
read with `CookieManager.getCookie(url)` and converted to a `Cookie:` header
for the handoff.

### iOS specifics

`ios/Runner/BrowserView.swift` is a `UiKitView` registered in `AppDelegate`
alongside `dreamplayer/exo_player` and `dreamplayer/airplay`. One `WKWebView`
per tab with `WKNavigationDelegate`, `WKUIDelegate`, `WKDownloadDelegate`
(iOS 14.5+, inside the 18.0 target) and the JS bridge installed as a
`WKUserScript` at document start. The `canShowMIMEType` / suggested-filename
path on `decidePolicyFor navigationResponse` covers attachment downloads. The
file is registered in `project.pbxproj` the same day - `ios_native_check.py`
runs before any commit that touches it.

## Verification gates

1. **The WebView spike (Android, before anything else).** A minimal screen
   holding a plain `WebView` is installed on device `a019b7f3` and opened,
   navigated, rotated and backgrounded. This is a throwaway spike, not part of
   the feature.
   - **If it survives**, the Android browser ships open to everyone and the
     December note counts as not reproduced on the tested provider build -
     a scoped pass, not a retired risk. Re-run this gate after any WebView
     provider update.
   - **If the process aborts** (the user's decision), Android ships the browser
     behind an opt-in Settings pref that says plainly that the system web view
     has crashed this device before. The "a WebView fault must not take playback
     down" goal is then knowingly relaxed to "the user chooses", and that
     relaxation is written into the release notes rather than hidden.
     Isolating the WebView in its own process is not a fallback: a WebView in
     another process cannot be a hybrid-composition platform view, so it would
     force the virtual-display texture path this design rejects.
    - **MEASURED 2026-12-18 on device `a019b7f3` (OnePlus CPH2573, Android 16):
      GATE 1 PASSED.** The throwaway spike (a debug-only activity holding a
      plain `WebView`, `exported="false"`, launched from a temporary home
      screen button) was installed, opened, navigated, rotated and
      backgrounded, and the outcome is recorded here in full:
      - WebView provider: `com.google.android.webview`, versionName
        **159.0.8154.107** (`adb shell dumpsys package com.google.android.webview
        | grep versionName`; the `com.android.webview` name in the original
        task note does not exist on this device). The second reading,
        146.0.7680.177, is the minimum-acceptable version from
        `dumpsys webviewupdate`, not the installed one.
      - The decisive line: at 13:15:09.232, 0.02 s after the spike's
        `onCreate`, our own process (pid 31257) loaded the exact library that
        aborted the process on 2026-12-09 -
        `D/nativeloader(31257): Load /data/app/.../com.google.android.webview-.../
        base.apk!/lib/arm64-v8a/libwebviewchromium.so using class loader ns
        clns-10 ...: ok` - followed by
        `Load /system/lib64/libwebviewchromium_plat_support.so ...: ok`.
      - Exercises, all with `adb shell pidof com.dreamplayer.app` unchanged at
        **31257** from baseline to the last action: page 1
        `onPageFinished url=https://example.com/`; a real in-page link tap
        navigating to page 2 `onPageFinished url=https://www.iana.org/help/
        example-domains`; rotation to landscape and back (the activity carries
        no `configChanges`, so each rotation recreated it and reloaded the
        page: `onDestroy`/`onCreate` at 13:15:14.8 and 13:15:21.6); HOME
        backgrounding (`onPause` 13:15:28.298) and foregrounding (`onResume`
        13:15:32.694).
      - The failure-signature grep over the full capture
        (`fdsan|fdopendir|libwebviewchromium|SIGABRT|Fatal signal`) returned
        **zero** `fdsan` / `fdopendir` / `SIGABRT` / `Fatal signal` hits, and
        no new tombstone (`/data/tombstones` newest is 2026-12-09, the original
        incident). The only `libwebviewchromium` hits are the two successful
        load lines above and unrelated processes' standard library-preload
        listings. The WebView multiprocess service also stayed healthy
        (`com.google.android.webview:sandboxed_process...` alive, parented by
        `webview_zygote`).
      - Consequence: the Android browser ships open to everyone, and the
        December note is not reproduced on this provider build. No opt-in
        Settings pref, no relaxed goal, no release-note caveat. Scope of the
        pass: 159.0.8154.107 on 2026-12-18, against a 2026-12-09 tombstone
        from WebView 158 - re-run this gate after any WebView provider update.
2. **iOS structure**, before any TestFlight: `python3 tool/ios_native_check.py`
   passes with the new file in `project.pbxproj`, then a real build.
3. **Handoff correctness**: a signed direct link (the Cloudflare R2 example)
   streams and downloads; a link needing Referer/Cookie/UA streams; a page that
   resolves its media by script offers the sheet on both platforms.
4. **Ad-block does not eat the media** - the interceptor must never block the
   URL the user is there to capture, and the blocked counter must never include
   it.
5. **Regression**: `flutter test` (2054 tests) and `flutter analyze` stay green.
   Measured 2026-12-18 with the shipped Impeller/Vulkan opt-out in place
   (`io.flutter.embedding.android.EnableImpeller=false`): that opt-out masks
   this device's GPU-driver fd bug, so a green run is evidence for the opted-out
   build only. If the opt-out is ever removed, this gate has to be re-measured.

## Tests

- `test/browser_media_intent_test.dart` - the pure decision: extension, MIME
  family, attachment disposition, `data:`/`blob:` rejection, own-document
  rejection, dedupe.
- `test/browser_tab_model_test.dart` - tab add/close/switch, last-tab closes
  the screen, popup-to-tab with and without a gesture.
- `tool/` converter test - a handful of real EasyList rules become valid
  WebKit JSON.
- `AdBlockEngineTest.kt` (JVM, matching the repo's existing native-module test
  pattern of `HwSdrToneMapTest.kt` / `Mp4CoverArtTest.kt`) - host-only, parent
  domain, path, `$domain=`, `@@` exception, flag-only (`$important`) precedence,
  and the manifest-versus-segment rule, run against a real list excerpt.
- Source-reading pins, in the repo's established style: the channel methods
  exist on both platforms; the viewTypes are registered on both platforms; the
  JS bridge is installed at document start; the ad-block check runs before the
  media check.

## What is left to the builder

- The exact tab strip and toolbar layout, and whether favicons are fetched.
- Which filter lists ship in the default set.
- How the list download behaves offline, and how a stale list is handled.
- Whether the ad-block toggle is per-tab or global (proposal: global, with a
  per-tab counter).
- Whether the browser opens the system keyboard on first focus (proposal: no,
  matching `TvTextField`'s remote behaviour).
- **The iOS filter-list converter**: adblock-rust ships its own
  filter-list-to-content-blocker-JSON converter, so `tool/` wraps or calls a
  maintained implementation before writing a new one.

## Size

A project. Roughly: 4 Dart files, 1 Kotlin platform view with a filter engine,
1 Swift platform view with content rules and a JS bridge, 1 converter tool,
plus tests - and two gates that can each send a day back to the drawing board
(the WebView spike and the iOS build).