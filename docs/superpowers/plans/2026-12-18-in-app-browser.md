# In-app browser (home "+" -> Browser) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A "Browser" row in the home "+" sheet opens an in-app browser with ad blocking and tabs, where a tapped or auto-loaded media link offers Stream (into the existing player) or Download (into the existing download manager).

**Architecture:** Native web views behind a per-tab method channel, matching the existing `dreamplayer/exo_<id>` platform-view pattern. Dart owns the tab model, the media-classification decision and the UI; each platform owns its own request interception (ad-block first, media check second). Only the selected tab mounts its web view.

**Tech Stack:** Flutter (Dart), Android `WebView` + `androidx.webkit`, iOS `WKWebView` + `WKContentRuleListStore`, pure-Kotlin filter matcher, Python list converter in `tool/`.

**Spec:** `docs/superpowers/specs/2026-12-18-in-app-browser-design.md`

## Global Constraints

- `minSdk = 24` and must stay 24 (Flutter's default; raising it drops the API-25 Fire TV Stick). No native dependency may require more.
- No CocoaPods. iOS dependencies stay SPM; a new Swift file must be added to `project.pbxproj` the same day and `python3 tool/ios_native_check.py` must pass.
- Never name another video player in code, README, CHANGELOG or release bodies.
- Single hyphens (`-`), never em-dashes, in all prose including commit messages.
- iOS deployment target is 18.0; do not lower it.
- No site-specific extractors: no decrypting a site's stream API, no Cloudflare or bot-challenge bypass. This is a permanent non-goal.
- The Browser row is gated on `!isTvMode()`; the "+" sheet itself is not.
- Lists are downloaded at runtime, never bundled, and are credited in Settings -> About.
- HLS/DASH: manifests are offered, their segments are not. One offer per page per URL.
- Ad-block ordering: the matcher runs first, but a URL classified as a media offer is never blocked (this app's purpose is capturing media, not perfect blocking).

## Review Focus

- **An HLS page flooding the offer sheet.** A playing `.m3u8` spawns hundreds of `.ts`/`.m4s` requests; the sheet must appear once, for the manifest. Pinned by Task 2 (`test/browser_media_intent_test.dart`, the 300-segment case) and Task 6's interception order test.
- **The matcher blocking the video the user came for.** A filter list mislisting a media CDN must still let the offer through. Pinned by Task 4 (`AdBlockEngineTest`, media override) and Task 6.
- **The handoff losing the page's auth.** A cookie/Referer/User-Agent left behind means a 403 on a link that worked in the browser. Pinned by Task 9 (`test/browser_handoff_test.dart`).
- **Tab and channel lifecycle.** Closing the last tab must close the screen, not leave a dangling channel or a mounted web view. Pinned by Task 3 and Task 5.
- **A link with no usable extension.** The signed Cloudflare R2 example carries its filename only in `response-content-disposition`, so extension-only classification offers nothing. Pinned by Task 2 and Task 9.

---

### Task 1: Android WebView spike (gate)

**Files:**
- Create: `android/app/src/main/kotlin/com/dreamplayer/app/WebViewSpikeActivity.kt` (throwaway, deleted in Step 5)

**Interfaces:**
- Produces: nothing. Its output is a recorded pass/fail in the spec, and a decision that Task 6 depends on.

- [ ] **Step 1: Add a debug-only activity that holds a plain `WebView`**

Declared in `android/app/src/main/AndroidManifest.xml` with `android:exported="false"`, launched by a temporary debug button on the home screen. Loads `https://example.com`.

- [ ] **Step 2: Install on device `a019b7f3` and capture logcat**

Run: `adb logcat -c && adb logcat -v time > /tmp/opencode/spike.log` then open the screen, navigate two pages, rotate, and background/foreground the app.
Expected: the process id is unchanged in `adb shell pidof com.dreamplayer.app` after each action.

- [ ] **Step 3: Search the log for the known failure signature**

Run: `grep -nE 'fdsan|fdopendir|libwebviewchromium|SIGABRT|Fatal signal' /tmp/opencode/spike.log`
Expected: no abort. Any hit means the spike failed.

- [ ] **Step 4: Record the outcome in the spec**

Append to the spec's Verification gates section: the date, the device, the WebView/Chrome version from `adb shell dumpsys package com.android.webview | grep versionName`, and whether gate 1 passed.

- [ ] **Step 5: Delete the spike and commit the note**

```bash
git rm android/app/src/main/kotlin/com/dreamplayer/app/WebViewSpikeActivity.kt
git checkout android/app/src/main/AndroidManifest.xml
git add docs/superpowers/specs/2026-12-18-in-app-browser-design.md
git commit -m "chore: WebView spike result recorded, throwaway screen removed"
```

If the spike fails: Task 6 additionally ships the opt-in Settings pref described in the spec, and the release note says the relaxation plainly.

---

### Task 2: `BrowserMediaIntent` - the classification decision

**Files:**
- Create: `lib/services/browser_media_intent.dart`
- Test: `test/browser_media_intent_test.dart`

**Interfaces:**
- Consumes: `isPlayableMedia`, `isVideoFile`, `isAudioFile` from `lib/utils/media_extensions.dart`.
- Produces:
  - `enum BrowserMediaIntent { none, offer }`
  - `enum MediaOfferKind { video, audio, playlist }` (playlist = HLS/DASH manifest)
  - `BrowserMediaIntent classifyMediaUrl({required String url, String? contentType, String? contentDisposition, required String pageUrl, Set<String> alreadyOffered})`
  - `bool isStreamSegment(String url)`

- [ ] **Step 1: Write the failing tests**

```dart
test('a direct .mkv link is an offer', () {
  expect(classifyMediaUrl(url: 'https://h.example/a.mkv', pageUrl: 'https://h.example/'), BrowserMediaIntent.offer);
});
test('.m3u8 is a playlist offer, .ts segments are not', () {
  expect(classifyMediaUrl(url: 'https://v.example/i.m3u8', pageUrl: 'https://h.example/'), BrowserMediaIntent.offer);
  expect(classifyMediaUrl(url: 'https://v.example/seg1.ts', pageUrl: 'https://h.example/'), BrowserMediaIntent.none);
});
test('one offer per page per url - a replay floods nothing', () {
  final seen = <String>{};
  for (var i = 0; i < 300; i++) {
    classifyMediaUrl(url: 'https://v.example/seg$i.ts', pageUrl: 'https://h.example/', alreadyOffered: seen);
  }
  expect(classifyMediaUrl(url: 'https://v.example/i.m3u8', pageUrl: 'https://h.example/', alreadyOffered: {'https://v.example/i.m3u8'}), BrowserMediaIntent.none);
});
test('an extensionless query-string link with an attachment media disposition is an offer', () {
  expect(classifyMediaUrl(url: 'https://r2.example/Avengers?X-Amz-Expires=28800', contentDisposition: 'attachment; filename="Avengers.2026.mkv"', pageUrl: 'https://r2.example/'), BrowserMediaIntent.offer);
});
test('data:, blob: and the page itself are never offers', () {
  expect(classifyMediaUrl(url: 'data:video/mp4;base64,AAAA', pageUrl: 'https://h.example/'), BrowserMediaIntent.none);
  expect(classifyMediaUrl(url: 'blob:https://h.example/uuid', pageUrl: 'https://h.example/'), BrowserMediaIntent.none);
  expect(classifyMediaUrl(url: 'https://h.example/watch/123', pageUrl: 'https://h.example/watch/123'), BrowserMediaIntent.none);
});
test('an image MIME with no media extension is not an offer', () {
  expect(classifyMediaUrl(url: 'https://h.example/pixel', contentType: 'image/gif', pageUrl: 'https://h.example/'), BrowserMediaIntent.none);
});
```

Run: `flutter test test/browser_media_intent_test.dart`
Expected: FAIL (classifier does not exist).

- [ ] **Step 2: Run to confirm the failure**

Run: `flutter test test/browser_media_intent_test.dart`
Expected: FAIL with "classifyMediaUrl is not defined".

- [ ] **Step 3: Implement `lib/services/browser_media_intent.dart`**

Signatures exactly as the Interfaces block. Rules, in order: `data:`/`blob:` -> none; URL equals the page document -> none; already in `alreadyOffered` -> none; path ends `.m3u8`/`.mpd`/`.strm` -> offer (playlist); `isStreamSegment(url)` -> none (by extension, before `isPlayableMedia` is consulted); `isPlayableMedia` on the path, or a media `contentType`, or an `attachment` `contentDisposition` whose filename extension is media -> offer; else none. Query strings are stripped before the extension test, and `contentDisposition` filenames are unquoted.

- [ ] **Step 4: Run to confirm the pass**

Run: `flutter test test/browser_media_intent_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/services/browser_media_intent.dart test/browser_media_intent_test.dart
git commit -m "feat: browser media-link classifier - manifests offered, HLS segments not"
```

---

### Task 3: `BrowserTab` - the tab model

**Files:**
- Create: `lib/models/browser_tab.dart`
- Test: `test/browser_tab_model_test.dart`

**Interfaces:**
- Produces:
  - `class BrowserTab { final int viewId; String url; String title; bool isLoading; bool canGoBack; bool canGoForward; int blockedCount; Set<String> offered; }`
  - `class BrowserTabs { List<BrowserTab> tabs; int activeIndex; BrowserTab get active; BrowserTab add(String url); void close(int viewId); BrowserTab? activate(int viewId); bool get isEmpty; }`

- [ ] **Step 1: Write the failing tests**

```dart
test('tabs are added at the end and the new one becomes active', () { ... });
test('closing a non-active tab keeps the active index pointing at the same tab', () { ... });
test('closing the last tab empties the model (the screen closes)', () { ... });
test('activating a tab by id returns it, or null when unknown', () { ... });
test('each tab gets a distinct viewId', () { ... });
```

Run: `flutter test test/browser_tab_model_test.dart`
Expected: FAIL.

- [ ] **Step 2: Run to confirm the failure; then implement `lib/models/browser_tab.dart`** with those signatures. `add` returns the created tab; `close` clamps `activeIndex` and yields `isEmpty` at zero.

- [ ] **Step 3: Run to confirm the pass, then commit**

```bash
git add lib/models/browser_tab.dart test/browser_tab_model_test.dart
git commit -m "feat: browser tab model - distinct view ids, close semantics, active tracking"
```

---

### Task 4: `AdBlockEngine` - the pure-Kotlin matcher

**Files:**
- Create: `android/app/src/main/kotlin/com/dreamplayer/app/AdBlockEngine.kt`
- Test: `android/app/src/test/kotlin/com/dreamplayer/app/AdBlockEngineTest.kt`

**Interfaces:**
- Produces (Kotlin, no Android imports):
  - `enum class RequestType { DOCUMENT, SUBDOCUMENT, SCRIPT, IMAGE, STYLESHEET, XHR, MEDIA, FONT, WEBSOCKET, OTHER }`
  - `data class BlockedResponseShape(val mime: String, val encoding: String, val statusCode: Int, val reason: String)` and `fun emptyBlock(): BlockedResponseShape` / `fun failureBlock(): BlockedResponseShape` (403, so a Service Worker never caches it)
  - `data class BlockRequest(val url: String, val pageHost: String, val type: RequestType, val thirdParty: Boolean)`
  - `class RuleSet { fun block(request: BlockRequest): Boolean }`
  - `object AdBlockEngine { fun compile(lines: List<String>): RuleSet }`
  - `fun RuleSet.blockUnlessMedia(request: BlockRequest, isMediaOffer: Boolean): Boolean` returning false when `isMediaOffer` is true.

- [ ] **Step 1: Write the failing JVM tests** using a real list excerpt:

```kotlin
@Test fun `host rule blocks a third-party script`() {
    val rs = AdBlockEngine.compile(listOf("||ads.example.com^"))
    assertTrue(rs.block(BlockRequest("https://ads.example.com/x.js", "page.test", RequestType.SCRIPT, true)))
}
@Test fun `exception rule wins over the block rule`() {
    val rs = AdBlockEngine.compile(listOf("||ads.example.com^", "@@||ads.example.com^"))
    assertFalse(rs.block(BlockRequest("https://ads.example.com/x.js", "page.test", RequestType.SCRIPT, true)))
}
@Test fun `parent domain is matched`() {
    val rs = AdBlockEngine.compile(listOf("||example.com^"))
    assertTrue(rs.block(BlockRequest("https://cdn.example.com/a.png", "page.test", RequestType.IMAGE, true)))
}
@Test fun `same-site request is not third-party`() {
    val rs = AdBlockEngine.compile(listOf("||ads.example.com^$third-party"))
    assertFalse(rs.block(BlockRequest("https://ads.example.com/a.png", "ads.example.com", RequestType.IMAGE, false)))
}
@Test fun `path rule with a token index matches`() {
    val rs = AdBlockEngine.compile(listOf("/banner.js"))
    assertTrue(rs.block(BlockRequest("https://cdn.test/banner.js", "page.test", RequestType.SCRIPT, true)))
}
@Test fun `a media offer is never blocked`() {
    val rs = AdBlockEngine.compile(listOf("||cdn.example.com^"))
    val r = BlockRequest("https://cdn.example.com/movie.mkv", "page.test", RequestType.MEDIA, true)
    assertTrue(rs.block(r))
    assertFalse(rs.blockUnlessMedia(r, isMediaOffer = true))
}
```

Run: `./gradlew :app:testDebugUnitTest --tests '*AdBlockEngineTest*'`
Expected: FAIL to compile.

- [ ] **Step 2: Run to confirm the failure.**

- [ ] **Step 3: Implement `AdBlockEngine.kt`** with those signatures. Host-only rules (a line whose only content is `||host^` plus optional flags) are hashed to a 64-bit FNV-1a key, sorted into a `LongArray` with flags in a parallel `IntArray`; matching walks the host and its parents. Complex rules are indexed by their longest alphanumeric token (>= 3 chars, not `https`/`www`/`com`/`cdn`/`js`/`png`) with lazily compiled regexes and a small always-check list capped at 500. Exceptions live in a second array and are consulted on every block hit; `$important` beats an exception.

- [ ] **Step 4: Run to confirm the pass, then commit**

```bash
git add android/app/src/main/kotlin/com/dreamplayer/app/AdBlockEngine.kt android/app/src/test/kotlin/com/dreamplayer/app/AdBlockEngineTest.kt
git commit -m "feat: pure-Kotlin filter matcher for the browser (minSdk 24, no native deps)"
```

---

### Task 5: `BrowserController` + `BrowserView` (Dart channel contract)

**Files:**
- Create: `lib/services/browser_controller.dart`
- Create: `lib/widgets/browser_view.dart`
- Test: `test/browser_controller_test.dart`

**Interfaces:**
- Consumes: `BrowserTab` from Task 3; `classifyMediaUrl` from Task 2.
- Produces:
  - `const String browserViewType = 'dreamplayer/browser';`
  - `class BrowserController { final int viewId; static Future<BrowserController> create(int viewId); Future<void> open(String url, {Map<String,String> headers, String? userAgent}); Future<void> reload(); Future<void> goBack(); Future<void> goForward(); Future<bool> canGoBack(); Future<bool> canGoForward(); Future<void> setAdBlockEnabled(bool on); Future<int> blockedCount(); Stream<BrowserEvent> get events; Future<void> dispose(); }`
  - `sealed class BrowserEvent` with `BrowserUrlChanged(url)`, `BrowserTitleChanged(title)`, `BrowserProgressChanged(double)`, `BrowserMediaDetected(url, headers, suggestedFilename, disposition)`, `BrowserPopupRequested(url, userGesture)`, `BrowserBlockedCountChanged(int)`, `BrowserError(message)`
  - `class BrowserView extends StatelessWidget { const BrowserView({required this.controller, super.key}); final BrowserController controller; }`

- [ ] **Step 1: Write the failing tests** against the channel contract, using the same `TestDefaultBinaryMessengerBinding` mock style the repo uses elsewhere:

```dart
test('open sends the url and headers on the per-tab method channel', () { ... });
test('a mediaDetected native event decodes with its headers and filename', () { ... });
test('dispose removes the channel handler and stops the event stream', () { ... });
test('a popup with no user gesture reports userGesture false', () { ... });
```

Run: `flutter test test/browser_controller_test.dart`
Expected: FAIL.

- [ ] **Step 2: Run to confirm the failure.**

- [ ] **Step 3: Implement `lib/services/browser_controller.dart`** with those signatures. Channel names exactly `dreamplayer/browser_$viewId` (method) and `dreamplayer/browser_events_$viewId` (event), mirroring `ExoPlayerController`. Method names: `open`, `reload`, `goBack`, `goForward`, `canGoBack`, `canGoForward`, `setAdBlockEnabled`, `blockedCount`, `closeTab`. Event map keys: `event`, `url`, `title`, `progress`, `headers`, `suggestedFilename`, `contentDisposition`, `userGesture`, `count`, `message`. Queued calls replay once the platform view attaches, with `unawaited(...catchError(...))` on the replay loop so an unanswered method can never become an unhandled async error (the `dreamplayer_crash.log` trap).

- [ ] **Step 4: Implement `lib/widgets/browser_view.dart`** as a `PlatformViewLink` + `initExpensiveAndroidView` using `browserViewType` and `controller._attach`, exactly as `ExoPlayerView` does.

- [ ] **Step 5: Run to confirm the pass, then commit**

```bash
git add lib/services/browser_controller.dart lib/widgets/browser_view.dart test/browser_controller_test.dart
git commit -m "feat: browser channel contract and hybrid-composition web view widget"
```

---

### Task 6: Android `BrowserView.kt`

**Files:**
- Create: `android/app/src/main/kotlin/com/dreamplayer/app/BrowserView.kt`
- Modify: `android/app/src/main/kotlin/com/dreamplayer/app/MainActivity.kt` (register the factory beside `dreamplayer/exo_player`)
- Test: `android/app/src/test/kotlin/com/dreamplayer/app/BrowserMediaSniffTest.kt`

**Interfaces:**
- Consumes: `AdBlockEngine` / `RuleSet` / `BlockRequest` / `RequestType` from Task 4; `classifyMediaUrl` semantics mirrored in Kotlin by the tested helper.
- Produces:
  - viewType `dreamplayer/browser`, registered in `MainActivity`
  - `internal fun mediaSniffDecision(url: String, contentType: String?, disposition: String?, pageUrl: String): String` returning `"offer"`, `"none"`, or `"playlist"` (the Kotlin mirror of Task 2, unit-tested)
  - `data class BlockedResponseShape(val mime: String, val encoding: String, val statusCode: Int, val reason: String)` from Task 4, plus `internal fun emptyBlock(): BlockedResponseShape` and `internal fun failureBlock(): BlockedResponseShape`; `BrowserView.kt` builds the real `WebResourceResponse` from the shape (the stub cannot be asserted on the JVM - see the pre-flight ruling)

- [ ] **Step 1: Write the failing JVM tests** for `mediaSniffDecision` and the two shape helpers, covering: manifest -> `"playlist"`; `.ts` -> `"none"`; `.mkv` -> `"offer"`; attachment disposition with a media filename -> `"offer"`; the page's own document -> `"none"`. Also assert `emptyBlock()` has mime `text/plain` and statusCode 200, and `failureBlock()` has statusCode 403.

Run: `./gradlew :app:testDebugUnitTest --tests '*BrowserMediaSniffTest*'`
Expected: FAIL to compile.

- [ ] **Step 2: Run to confirm the failure.**

- [ ] **Step 3: Implement `BrowserView.kt`.** A `WebView` platform view with:
  - a `WebViewClient` whose `shouldInterceptRequest` runs the matcher first, then the media sniff; a media offer is never blocked (Task 4's `blockUnlessMedia`); a block returns `blockedResponse()`
  - a `WebChromeClient` that maps `onCreateWindow` to a `popupRequested` event carrying `userGesture`, and maps progress and title
  - `CookieManager.getCookie(url)` folded into a `Cookie:` header for the handoff
  - `ServiceWorkerControllerCompat` with its own interceptor returning `blockedFailureResponse()`
  - `setDownloadListener` offering Download for attachment dispositions
  - the opt-in pref from Step 4 of Task 1 if the spike failed

- [ ] **Step 4: Register the factory in `MainActivity.kt`** next to the two player factories, with a comment noting it is never mounted alongside them.

- [ ] **Step 5: Run to confirm the pass, then commit**

```bash
git add android/app/src/main/kotlin/com/dreamplayer/app/BrowserView.kt android/app/src/main/kotlin/com/dreamplayer/app/MainActivity.kt android/app/src/test/kotlin/com/dreamplayer/app/BrowserMediaSniffTest.kt
git commit -m "feat: Android web view surface with ad-block + media sniff + popup-to-tab"
```

---

### Task 7: iOS `BrowserView.swift` + content rules

**Files:**
- Create: `ios/Runner/BrowserView.swift`
- Modify: `ios/Runner.xcodeproj/project.pbxproj` (same day)
- Modify: `ios/Runner/AppDelegate.swift` (register `dreamplayer/browser` beside `dreamplayer/exo_player`)

**Interfaces:**
- Consumes: the Task 5 channel contract verbatim.
- Produces: the same method names and event keys as Android, so Dart is identical on both platforms.

- [ ] **Step 1: Register the file in `project.pbxproj` and `AppDelegate.swift`** before any Swift is written, then run `python3 tool/ios_native_check.py`.
Expected: PASS (the check fails with "on disk but not in any PBXSourcesBuildPhase" otherwise - that is the trap this order avoids).

- [ ] **Step 2: Implement `BrowserView.swift`** - a `UiKitView` holding one `WKWebView` with `WKNavigationDelegate` (main-frame `decidePolicyFor navigationAction` for taps, `decidePolicyFor navigationResponse` for `canShowMIMEType` / suggestedFilename), `WKUIDelegate.createWebViewWith` for popups, `WKDownloadDelegate` for attachments, and a `WKUserScript` at document start that posts back `performance` resource-timing entries and hooked `fetch`/`XMLHttpRequest` URLs.

- [ ] **Step 3: Wire the content rules.** `WKContentRuleListStore.default().compileContentRuleList` from the converter's output (Task 10), attached with `userContentController.add`. Missing or stale lists degrade to no blocking, never to a broken page.

- [ ] **Step 4: Run the structural gate**

Run: `python3 tool/ios_native_check.py`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Runner/BrowserView.swift ios/Runner.xcodeproj/project.pbxproj ios/Runner/AppDelegate.swift
git commit -m "feat: iOS web view surface with content rules, popup-to-tab and JS media bridge"
```

---

### Task 8: `BrowserScreen` - tab strip and toolbar

**Files:**
- Create: `lib/screens/browser_screen.dart`
- Test: `test/browser_screen_layout_test.dart`

**Interfaces:**
- Consumes: `BrowserTabs`/`BrowserTab` (Task 3), `BrowserController`/`BrowserView` (Task 5).
- Produces: `static Route<void> route({required String initialUrl})`, plus a `HomeScreen` action string `'browser'`.

- [ ] **Step 1: Write the failing layout tests** (phone portrait, phone landscape at 873x393, a folded-cover-shape window, and a 2.0x text scale) asserting no RenderFlex overflow, the tab strip and toolbar both visible, and that exactly one `BrowserView` is mounted for N tabs.

Run: `flutter test test/browser_screen_layout_test.dart`
Expected: FAIL.

- [ ] **Step 2: Run to confirm the failure.**

- [ ] **Step 3: Implement `lib/screens/browser_screen.dart`.** A `Scaffold` with a tab strip (titles, close buttons, a "+" tab), a toolbar (back / forward / reload / address field / progress), and one `BrowserView` for the active tab. Closing the last tab pops the route. The address field is a plain `TextField` on touch and a `TvTextField` on TV (never auto-focus, matching `TvTextField`'s skipTraversal pattern).

- [ ] **Step 4: Add the "+" sheet row.** In `home_screen._showAddMenu`, a "Browser" `ListTile` returning `'browser'`, gated on `!isTvMode()`, placed after "Internal storage" and before "WiFi file transfer".

- [ ] **Step 5: Run to confirm the pass, then commit**

```bash
git add lib/screens/browser_screen.dart lib/screens/home_screen.dart test/browser_screen_layout_test.dart
git commit -m "feat: browser screen with tab strip and toolbar, Browser row in the + sheet"
```

---

### Task 9: The Stream / Download sheet and the handoff

**Files:**
- Create: `lib/widgets/browser_media_sheet.dart`
- Test: `test/browser_handoff_test.dart`

**Interfaces:**
- Consumes: `classifyMediaUrl`, `MediaOfferKind` (Task 2); `BrowserController` events (Task 5); `VideoItem`, `DownloadManager.startDownload` (existing); `PlayerScreen.route` (existing).
- Produces:
  - `Future<void> showBrowserMediaSheet(BuildContext, {required String url, required Map<String,String> headers, String? suggestedFilename, required MediaOfferKind kind})`
  - `VideoItem browserVideoItem({required String url, required String title, required Map<String,String> headers})`

- [ ] **Step 1: Write the failing tests**

```dart
test('a browser link becomes a PlayerScreen video item with the page headers', () { ... });
test('referer, cookie and user-agent reported by the native side all survive into the item', () { ... });
test('a playlist kind never offers Download', () { ... });
test('the resume key is the url so re-opening resumes', () { ... });
```

Run: `flutter test test/browser_handoff_test.dart`
Expected: FAIL.

- [ ] **Step 2: Run to confirm the failure.**

- [ ] **Step 3: Implement `browser_media_sheet.dart`.** Stream builds `browserVideoItem(...)` (uri, `resumeKey: 'url:<url>'`, title, `httpHeaders`) and pushes `PlayerScreen.route` exactly as `home_screen._playUrlDialog` does. Download calls `DownloadManager.startDownload(video)`. A playlist shows Stream only, with a line saying a playlist cannot be saved as one file.

- [ ] **Step 4: Wire the sheet into `BrowserScreen`** - both `BrowserMediaDetected` events and a tapped link (from the native `decidePolicyFor` path) call `showBrowserMediaSheet`, deduped through the tab's `offered` set.

- [ ] **Step 5: Run to confirm the pass, then commit**

```bash
git add lib/widgets/browser_media_sheet.dart lib/screens/browser_screen.dart test/browser_handoff_test.dart
git commit -m "feat: Stream/Download sheet for a captured media link, headers carried through"
```

---

### Task 10: Filter-list management and the iOS converter

**Files:**
- Create: `tool/filters_to_content_blocker.py`
- Create: `lib/services/browser_adblock_store.dart`
- Test: `test/filters_to_content_blocker_test.dart`, `test/browser_adblock_store_test.dart`

**Interfaces:**
- Consumes: the Task 5 channel's `setAdBlockEnabled` / `blockedCount`; `WKContentRuleListStore` (Task 7).
- Produces:
  - `tool/filters_to_content_blocker.py <input.txt> <output.json>` (WebKit content-blocker JSON)
  - `class BrowserAdblockStore { static Future<bool> enabled(); static Future<void> setEnabled(bool); static Future<DateTime?> lastUpdate(); static Future<void> recordUpdate(DateTime); }`

- [ ] **Step 1: Write the failing converter test** with a handful of real EasyList rules (`||ads.example.com^`, `@@||ads.example.com/allowed^`, `/banner.js`, `##.ad`, `$domain=example.com|example.net`) asserting valid WebKit JSON with the expected `action.type`, `trigger.url-filter` and `resource-type` entries, and skipping rules the format cannot express rather than emitting broken JSON.

Run: `python3 -m unittest test/filters_to_content_blocker_test.py` (or the script's own test entry)
Expected: FAIL.

- [ ] **Step 2: Implement the converter**, checking first whether adblock-rust ships a converter that can be called before writing a new one (the spec leaves this to the builder).

- [ ] **Step 3: Write the failing store tests** (default ON, persist, `recordUpdate` overwrites), then implement `browser_adblock_store.dart` with pref key `dreamplayer.browserAdblock` and `dreamplayer.browserAdblockUpdated`.

- [ ] **Step 4: Wire the runtime download.** Lists download on first browser use and refresh weekly; the file lands in the app support dir and the iOS side hands its path to the converter. Attribution line in Settings -> About.

- [ ] **Step 5: Add the Settings row** (Browser section: toggle, list state, last update) and run all four test files, then commit**

```bash
git add tool/filters_to_content_blocker.py lib/services/browser_adblock_store.dart test/filters_to_content_blocker_test.py test/browser_adblock_store_test.dart lib/screens/settings_screen.dart
git commit -m "feat: filter-list download, WebKit converter, ad-block settings row"
```

---

### Task 11: Whole-feature verification

**Files:** none (verification only).

- [ ] **Step 1: `flutter analyze`** - Expected: "No issues found!".
- [ ] **Step 2: `flutter test`** - Expected: all tests pass (2042 baseline plus this plan's).
- [ ] **Step 3: `./gradlew :app:testDebugUnitTest`** - Expected: the JVM tests, including `AdBlockEngineTest` and `BrowserMediaSniffTest`, pass.
- [ ] **Step 4: `python3 tool/ios_native_check.py`** - Expected: PASS.
- [ ] **Step 5: Device check on `a019b7f3`** - a signed direct link streams and downloads; a link needing a Referer streams; a page that resolves its media by script offers the sheet; an HLS page offers once; the blocked counter never counts the offered URL.
- [ ] **Step 6: Commit any fixes**, then record the release notes: the Browser feature, the minSdk-24 Kotlin matcher, and (if the spike failed) the opt-in pref and its plain warning.

---

## Self-review against the spec

- Goals: a Browser row (Task 8), tabs (Tasks 3, 6, 7, 8), ad blocking (Tasks 4, 6, 7, 10), media link offers (Tasks 2, 6, 7, 9), Stream/Download (Task 9), the WebView fault gate (Task 1). Covered.
- Non-goals: site-specific extractors (never appears as a task), cosmetic filtering (not in task scope), non-media downloads (Task 9 offers media only). Covered.
- Constraints: minSdk 24 (Task 4 is pure Kotlin), no CocoaPods (Task 7 registers in pbxproj only), pbxproj gate (Task 7 Step 1), TV gate (Task 8 Step 4), list licensing (Task 10 Step 4). Covered.
- Verification gates: the spike (Task 1), the iOS structural gate (Task 7 Step 4), the handoff and ad-block checks (Task 11). Covered.
- Review Focus: segment flood (Tasks 2, 6), false positive on a media CDN (Tasks 4, 6), header loss (Task 9), lifecycle (Tasks 3, 5, 8), extensionless signed link (Tasks 2, 9). Each has a named test in its owning task.