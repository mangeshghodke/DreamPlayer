# Screenshot During Playback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Capture the currently displayed video frame from the player and let the user share or save it, on both engines and both platforms, with an honest error where capture is impossible.

**Architecture:** New `captureFrame` channel methods (Android: PixelCopy on the engine's SurfaceView - ExoPlayerView + MpvSurfaceView; iOS: `AVAssetImageGenerator` in AvPlayerView) return PNG bytes to a Dart service that caches the file and shares it via the already-present `share_plus`; `saveFrame` writes it to the photo library (Android MediaStore, iOS PHPhotoLibrary). A pumpable sheet widget offers Save/Share after the capture.

**Tech Stack:** Flutter/Dart, Kotlin (PixelCopy, MediaStore), Swift (AVAssetImageGenerator, PHPhotoLibrary), share_plus.

**Spec:** `docs/superpowers/specs/2026-12-08-quick-wins-7-16-20-design.md` (section "Approaches and picks - #16")

## Global Constraints

- Single branch `main`; commit and push after every task.
- TDD: every task starts with a failing test (Dart source-reading pins for native wiring, per repo convention).
- `MediaMetadataRetriever.getFrameAtTime` must not be used anywhere (DV/HDR black-frame trap).
- iOS: every native change passes `python3 tool/ios_native_check.py`; no new Swift files (extend `AvPlayerView.swift` only, so no pbxproj churn).
- iOS photo-library add needs `NSPhotoLibraryAddUsageDescription` in `Info.plist`.
- `flutter analyze` clean and full `flutter test` green at the end of every task.
- No em-dashes in prose; new strings in all five ARB files.

## Review Focus

- PiP mode and the TextureView surface (Hardware SDR tone-map setting ON) have no capturable SurfaceView: capture returns null and the sheet says so. Pinned by Task 1 unit tests + Task 2 source pin (`videoSurfaceView` null check).
- Capture failure (screen off, surface lost) must never crash the player and never block the sheet. Pinned in Task 1.
- Share with an unsupported path (iOS software playback path) shows the unavailable message instead of an empty share. Pinned in Task 5 widget test.
- Save to Photos denied (Android 13+ partial access / iOS denied) reports failure in the sheet. Pinned by Task 1 service test (false return path).
- The screenshot row must be hidden in PiP and gated on `!_inPip`. Pinned in Task 5 source pin.

---

### Task 1: Dart capture service (testable)

**Files:**
- Create: `lib/services/screenshot_capture.dart`
- Test: `test/screenshot_capture_test.dart` (mock MethodChannels via `TestDefaultBinaryMessengerBinding`)

**Interfaces:**
- Consumes: `ExoPlayerController` (has `channel`-level access through its existing method invocations; the plan target is `Future<Uint8List?> captureFrame()` added to `ExoPlayerController` in Task 2, and `MpvSurfaceViewController.captureFrame()` in Task 3).
- Produces: `Future<Uint8List?> captureVideoFrame()` (dispatching to the active engine's controller; null on any failure); `Future<File?> cachePng(Uint8List bytes)` (writes `screenshot_<epochms>.png` under the temp dir); `Future<bool> saveToPhotos(File png)` (invokes `saveFrame` with the path on the active engine channel; false on failure); `Future<bool> sharePng(File png)` (share_plus; false on failure).

- [ ] **Step 1: Write the failing test** - mocked `dreamplayer/exo_1` / `dreamplayer/mpv_1` channels plus a mocked `sqflite`-free temp dir (use `path_provider` mock as the repo's other tests do): capture returns bytes when the exo channel answers and null when it throws; capture on the mpv controller invokes the mpv channel; `cachePng` writes a readable file ending in `.png`; `saveToPhotos` returns true on a truthy answer and false on an error; `sharePng` returns false when share_plus has no platform (guard with `kIsWeb`-independent try/catch - pin that it never throws).

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/screenshot_capture_test.dart`
Expected: FAIL (service missing).

- [ ] **Step 3: Implement `lib/services/screenshot_capture.dart`**

One class with static methods; every platform call in try/catch returning null/false; the active-engine dispatch is a parameter (`captureVideoFrame({required bool mpv})`) so the service stays testable without a live player.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/screenshot_capture_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/services/screenshot_capture.dart test/screenshot_capture_test.dart
git commit -m "feat: screenshot capture service - engine dispatch, temp cache, save/share (quick win #16)"
```

### Task 2: Android ExoPlayerView capture + save

**Files:**
- Modify: `android/app/src/main/kotlin/com/dreamplayer/app/ExoPlayerView.kt`
- Modify: `lib/services/exo_player.dart` (`PlaybackController` interface + `ExoPlayerController`)
- Test: `test/screenshot_native_source_test.dart` (Kotlin source-reading pins)

**Interfaces:**
- Consumes: nothing.
- Produces: Kotlin `captureFrame(result)` and `saveFrame(call, result)` on the `dreamplayer/exo_<id>` channel; Dart `Future<Uint8List?> captureFrame()` and `Future<bool> saveFrame(String path)` on `ExoPlayerController` and on the `PlaybackController` interface.

- [ ] **Step 1: Write the failing test** - pins on `ExoPlayerView.kt`: `captureFrame` uses `PixelCopy.request(...)` (and the string `android.graphics.PixelCopy` is absent nowhere - i.e. it IS present); it bails returning null when `videoSurfaceView is not SurfaceView` (TextureView surface / hw tone-map mode); `saveFrame` inserts into `MediaStore.Images` under `Pictures/DreamPlayer` with `IS_PENDING` handling on API 29+; `MediaMetadataRetriever` is not called for the capture path; Dart pins: `captureFrame`/`saveFrame` exist on the interface and the controller, sent through the same exo channel.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/screenshot_native_source_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement Kotlin + Dart**

Kotlin: `captureFrame` grabs the PlayerView's `videoSurfaceView` (already `as? SurfaceView`-guarded elsewhere in the file), PixelCopy into an ARGB_8888 bitmap sized to the view, on success compress to PNG and `result.success(bytes)`, on failure `result.success(null)`; main-thread callback with a `CountDownLatch`-free `CompletableFuture`-style handler as the file's other channel handlers do. `saveFrame` reads the temp path, decodes the PNG, inserts via `MediaStore.Images.Media.EXTERNAL_CONTENT_URI` (RELATIVE_PATH `Pictures/DreamPlayer` on Q+, else legacy `Environment.getExternalStoragePublicDirectory(DIRECTORY_PICTURES)`), clears `IS_PENDING`, returns true. Dart: two methods invoking the exo channel's method names.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/screenshot_native_source_test.dart && python3 tool/ios_native_check.py`
Expected: PASS / PASS.

- [ ] **Step 5: Commit**

```bash
git add android/app/src/main/kotlin/com/dreamplayer/app/ExoPlayerView.kt lib/services/exo_player.dart test/screenshot_native_source_test.dart
git commit -m "feat: Android capture/save frame via PixelCopy + MediaStore (quick win #16)"
```

### Task 3: Android MPV surface capture

**Files:**
- Modify: `android/app/src/main/kotlin/com/dreamplayer/app/MpvSurfaceView.kt`
- Modify: `lib/services/mpv_surface_view.dart`
- Test: `test/screenshot_native_source_test.dart` (extend the pins)

**Interfaces:**
- Consumes: Task 2's Kotlin approach (duplicate the minimal PixelCopy + MediaStore code in this view; it has its own channel `dreamplayer/mpv_<id>`).
- Produces: Dart `Future<Uint8List?> MpvSurfaceViewController.captureFrame()` and `Future<bool> saveFrame(String path)` on the mpv channel.

- [ ] **Step 1: Write the failing test** - extend the source pins: `MpvSurfaceView.kt` handles a `captureFrame` case on the `dreamplayer/mpv_<id>` channel with PixelCopy on its own SurfaceView, and a `saveFrame` case; `mpv_surface_view.dart` exposes the two methods on `_method`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/screenshot_native_source_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement** - same PixelCopy/MediaStore code as Task 2 inside `MpvSurfaceView.kt`'s method handler; Dart methods invoke `_method`.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/screenshot_native_source_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add android/app/src/main/kotlin/com/dreamplayer/app/MpvSurfaceView.kt lib/services/mpv_surface_view.dart test/screenshot_native_source_test.dart
git commit -m "feat: mpv engine surface capture (quick win #16)"
```

### Task 4: iOS capture + save in AvPlayerView

**Files:**
- Modify: `ios/Runner/AvPlayerView.swift`
- Modify: `ios/Runner/Info.plist` (`NSPhotoLibraryAddUsageDescription`)
- Modify: `lib/services/exo_player.dart` (Dart side already interfaces with this view; verify method names match Task 2)
- Test: `test/screenshot_native_source_test.dart` (extend pins)

**Interfaces:**
- Consumes: Task 2's Dart method names (identical channel contract).
- Produces: Swift `captureFrame` (returns PNG bytes via the existing byte-array answer pattern) and `saveFrame` (PHPhotoLibrary) on `dreamplayer/exo_<id>`.

- [ ] **Step 1: Write the failing test** - pins on `AvPlayerView.swift`: `case "captureFrame":` exists and uses `AVAssetImageGenerator` (or the engine's current-frame hook if present) at `currentTime`; `case "saveFrame":` exists and uses `PHPhotoLibrary.shared().performChanges`; `Info.plist` carries `NSPhotoLibraryAddUsageDescription`; the software path answers null honestly when no frame API exists.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/screenshot_native_source_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement Swift + plist**

`captureFrame`: locate the AVPlayer path (`findPlayerLayer()`), build `AVAssetImageGenerator(asset: item.asset)` with the player's current time, `copyCGImage` off the main actor, PNG-compress, answer bytes; null when no player layer (software path). `saveFrame`: read the temp file, `PHAssetCreationRequest.creationRequestForAsset(from:)` inside `performChanges`, reply true/false. Add the plist key with a one-sentence string.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/screenshot_native_source_test.dart && python3 tool/ios_native_check.py`
Expected: PASS / PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Runner/AvPlayerView.swift ios/Runner/Info.plist lib/services/exo_player.dart test/screenshot_native_source_test.dart
git commit -m "feat: iOS capture/save frame in AvPlayerView (quick win #16)"
```

### Task 5: Player sheet row + Save/Share sheet widget

**Files:**
- Create: `lib/widgets/screenshot_sheet.dart`
- Modify: `lib/screens/player_screen.dart` (`_openMoreSheet` around line 8126; add `_takeScreenshot`)
- Modify: `lib/l10n/app_en.arb` + es/zh/ru/fr
- Test: `test/screenshot_sheet_test.dart` (pump the sheet widget; mock the capture service via an injectable callback)

**Interfaces:**
- Consumes: `ScreenshotCapture` (Task 1), engine `captureFrame`/`saveFrame` (Tasks 2-4).
- Produces: `Future<void> takeScreenshot()` on the player state; `ScreenshotSheet.show(context, {required Uint8List bytes, required Future<bool> Function() onSave, required Future<bool> Function() onShare})`.

- [ ] **Step 1: Write the failing test** - pump `ScreenshotSheet.show` with fake callbacks: the sheet shows the image preview, a Save row and a Share row; tapping Save awaits `onSave` and pops with result true; a failing `onSave` (false) keeps the sheet open and shows an error line; the unavailable state (null bytes / forced unavailable flag) shows an explanatory text and no Save/Share rows; player source pins: the ⋮ sheet has a `Screenshot` row gated on `!_inPip`, its tap pops the sheet and calls `takeScreenshot`, which routes capture by engine (`_engine == PlayEngine.mpv` uses the mpv controller).

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/screenshot_sheet_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement**

Widget + player wiring; five new ARB keys (row title, sheet title, save, share, unavailable text noting the capture shows the display as-is including HDR tone-mapping); `takeScreenshot` captures, caches the PNG, then shows the sheet.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/screenshot_sheet_test.dart && flutter test`
Expected: all green.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/screenshot_sheet.dart lib/screens/player_screen.dart lib/l10n/ test/screenshot_sheet_test.dart
git commit -m "feat: screenshot row and Save/Share sheet in the player (quick win #16)"
```

### Task 6: Docs pass and full verification

**Files:**
- Modify: `CHANGELOG.md` (`## 0.6.0` Added), `AGENTS.md` (tick #16 in the gap tables + note the PixelCopy/MMR decision), `docs/features.md`

**Interfaces:**
- Consumes: Tasks 1-5.

- [ ] **Step 1: CHANGELOG + AGENTS + docs** - one bullet under `## 0.6.0` -> `### Added` (row in the player sheet, Save/Share, honest unavailable message, PixelCopy instead of MMR and why); tick #16 in both gap tables; record the TextureView/PiP capture limits in AGENTS.md.

- [ ] **Step 2: Full verification**

Run: `flutter analyze && flutter test && python3 tool/ios_native_check.py`
Expected: clean, suite green, iOS check PASS.

- [ ] **Step 3: Commit and push**

```bash
git add CHANGELOG.md AGENTS.md docs/features.md
git commit -m "docs: CHANGELOG/AGENTS/website for screenshot capture (quick win #16)"
git push origin main
```