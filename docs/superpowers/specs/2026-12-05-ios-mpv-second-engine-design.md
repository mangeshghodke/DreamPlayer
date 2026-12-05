# iOS second engine: libmpv (MPVKit) Implementation Design

Date: 2026-12-05
Status: **DROPPED by user decision 2026-12-05 - do not implement, do not
re-plan.** Reason: AetherEngine already covers almost every format on iOS (native
AVPlayer path for Apple containers with real DV/HDR, FFmpeg path for
MKV/TS/AVI/WebM and the wide decoder set), so an mpv second engine would add an
SDR-only, no-PiP, no-media-session path for nearly zero new coverage. This doc
is kept only as the record of the research: the option table below and Annex A
(the 11 concrete issues the re-check found, including that MPVKit's iOS slices
are static archives and that media_kit_video 2.0.1 from pub.dev is
CocoaPods-only on iOS). If the idea ever returns, start here.

## Annex A - re-check 2026-12-05: concrete issues found when implementing (still parked)

A second pass on the real artifacts corrected one assumption and produced the
issue list below. All evidence is from the actual binaries/repos, not docs.

**Correction to the table above:** MPVKit 1.1.0-n9.0.2's `Libmpv.xcframework`
iOS slices are **static archives** (the fat wrapper's slice starts with
`!<arch>`, not a Mach-O header), and its `Libav*.xcframework` slices are static
too (libmpv-ios's own docs: "static linking throughout"). So
`MediaKit.ensureInitialized(libmpv: 'Libmpv.framework/Libmpv')` would fail with
"not a mach-o file" (flutter/flutter#116950 documents exactly this). The FFI
load that works with a static libmpv is opening the app's own executable:
`MediaKit.ensureInitialized(libmpv: Platform.executable)` - libmpv's symbols
are linked into Runner, and `dlopen` of the main executable resolves them.

### Issues that will occur, with evidence

1. **FFI load path.** Static archive cannot be `DynamicLibrary.open`'d. Use
   `Platform.executable` as the library path (process symbols). dart:ffi on
   iOS works only in AOT/release builds - fine here, since iOS verification is
   CI/TestFlight only (no Mac in the loop). media_kit's default name
   `Mpv.framework/Mpv` will not match MPVKit's `Libmpv.framework`.
2. **media_kit_video 2.0.1 from pub.dev is CocoaPods-only on iOS** (its podspec
   links `-framework Mpv`; media-kit#709 "ld: framework not found Mpv").
   Using it reintroduces a Podfile and demands a framework literally named
   `Mpv`. Upstream added SPM manifests only on git main (2026-05/06); pub.dev
   2.0.1 is stale, and Moonfin pins a git fork for this reason. **Do not use
   media_kit_video on iOS** - write our own ~200-line Swift render view:
   `Libmpv.framework` ships `Headers/` + `Modules/module.modulemap`, so
   `import Libmpv` works; pass `player.handle` (the `mpv_handle*`) over our
   own method channel exactly the way media_kit_video's
   NativeVideoController does internally (`'handle': handle.toString()`),
   then `mpv_render_context_create(..., MPV_RENDER_API_TYPE_OPENGL, ...)` into
   a `CAEAGLLayer`-backed `UiKitView` (mirror of Android's MpvSurfaceView).
3. **Two FFmpegs in one binary.** Our AetherEngine fork pins FFmpegBuild 3.x,
   which renamed every framework with an `Aether` prefix precisely so a second
   FFmpeg can coexist ("3.0.0: every target, product, framework bundle and
   install name carries an Aether prefix, so this build can sit in an app that
   already has an FFmpeg"). MPVKit's static archives land in Runner's image;
   AetherEngine binds to its `AetherLibav*` dylibs under two-level namespace.
   Links, but the #1 on-device check is that AetherEngine playback is unchanged
   after libmpv is linked in (Moonfin's pubspec records the un-prefixed case
   aborting playback via wrong-symbol binding).
4. **LGPL gets heavier with static linking.** Statically linked libmpv makes
   the combined binary a derived work: LGPL 4(d) requires shipping the object
   archives + relinking instructions. Extend the `verify_ipa_libsmb2` pattern to
   a `mpv-objects.zip` asset in the IPA. Ship the **LGPL** variant, never the
   `-GPL` one (it adds Samba; we already have libsmb2).
5. **App Store / signing.** Static linking is the safest shape under guideline
   2.5.2 (bare `.dylib` in Frameworks/ gets rejected; embedded signed
   frameworks are fine - VLC/Outplayer precedent). Add MPVKit zips as local SPM
   `binaryTarget`s with checksums and **do not modify their contents** - Xcode
   15+ verifies the xcframework signature and stops the build if it changed.
   No embed/codesign step needed for static slices.
6. **No AVPlayerLayer, ever, on the mpv path.** SDR-only output; no PiP
   (AVPictureInPictureController needs an AVPlayerLayer or a sample-buffer
   source we do not have); no lock-screen/media-session controls (mpv has none,
   same as Android). The engine must stay labelled "SDR only". AVAudioSession
   hand-off between AetherEngine and mpv's coreaudio AO must be handled when
   switching engines mid-session.
7. **Android-only plumbing to gate off:** the `wid`/`vo=null`/
   `android-surface-size`/`gpu-context=android` attach dance,
   `hwdec=mediacodec*`, `SmbHttpProxy` (Kotlin loopback), `PipManager`,
   `PlaybackManager.attachMpv`. iOS open = render-API view + `hwdec` at
   `videotoolbox` (present in MPVKit's build; `videotoolbox-pl` too).
8. **Source reach is local/http(s)/WebDAV/Jellyfin/FTP/UPnP only in phase 1.**
   mpv (LGPL build) has no smb protocol; Android bridges SMB via the Kotlin
   loopback. iOS SMB needs a Swift loopback over our existing LibSMB2Session -
   that is phase 2 and is what makes the engine useful for the NAS library.
9. **Slow verification loop.** No Mac: every iteration is a full `ios.yml`
   run on the `xcode-27` runner plus a TestFlight upload. Lean on
   source-reading tests (`test/mpv_ios_engine_test.dart` pattern) and
   `tool/ios_native_check.py` so most breakage is caught on Linux. Note the
   libmpv-ios finding that plain `swift build` cannot resolve iOS
   `binaryTarget`s - we build via `flutter build ipa`/xcodebuild, so fine.
10. **media_kit 1.2.6 bindings vs mpv 0.41.** mpv's client API is stable
    (2.x) and media_kit has no version assert; low risk, but verify on the
    first TestFlight build (the 0.36-era bindings calling into 0.41).
11. **Size and store form.** +~60-120 MB in the IPA (static FFmpeg set); well
    under the OTA limit. mbedtls in libmpv = standard TLS, answer the ASC
    encryption question with the usual exemption (VLC does). Privacy manifest
    not required - mpv/FFmpeg are not on Apple's required-SDK list - but the
    nutrition labels still need answers.

## Intent

iOS gets the user-chosen second playback engine (parity with Android's
"Play with MPV"), so files the AetherEngine path cannot handle have a second
route and the engine-choice UX matches across platforms. User decision
2026-11-27; this doc is the build plan's argument.

## The research that settles it (all measured live 2026-12-05)

The expensive assumption was "we must write our own control plane". That is
wrong, and the check found why:

| Finding | Evidence | Consequence |
|---|---|---|
| media_kit's iOS control plane is **Dart FFI**, not a platform plugin | `lib/src/player/native/core/native_library.dart`: `DynamicLibrary.open(libmpv)` | The ~100 `player.platform.setProperty/getProperty/command` call sites in `player_screen.dart` work on iOS unchanged - **no Dart control-plane rewrite** |
| `MediaKit.ensureInitialized({String? libmpv})` **accepts an explicit library path on iOS** | `lib/src/media_kit.dart` | We can point the FFI at any embedded framework by its real name - **no rename, no re-sign** |
| media-kit's own darwin builds are stuck at **mpv 0.36.0** | `libmpv-darwin-build` v0.7.3 (2026-09-14, newest release) - `strings` on `Mpv.xcframework` says `mpv 0.36.0`, `-Dlibplacebo=disabled`, `-Dvideotoolbox-gl=disabled` | The pink/green DOVI RPU bug (fixed in 0.40) would still ship; and `media_kit_libs_ios_video` 1.1.4 (unlisted, 2023, **CocoaPods podspec**) pins that same old build |
| **MPVKit 1.1.0-n9.0.2 (2026-10-07) is mpv 0.41.0 + FFmpeg n9.0.2** | `strings` on `Libmpv.xcframework/ios-arm64`: `libmpv-v0.41.0`, `-Dios-gl=enabled`, `videotoolbox` + `videotoolbox-pl` hwdecs, `vulkan=enabled` | Dolby Vision colours correct (0.40+), VideoToolbox hwaccel, and `ios-gl` is exactly the embedding path media_kit_video's iOS plugin needs |
| media_kit_video 2.0.1 renders iOS video as a Flutter GLES texture through its own method-channel plugin | `ios/Classes/plugin/gles/TextureGLESContext.swift`, `VideoController` sets `player.platform?.isVideoControllerAttached` | The Android-only mpv wiring (`wid`, `vo=null`, `android-surface-size`, `gpu-context=android`, `hwdec=mediacodec*`) becomes platform-conditional; iOS renders via the `Video` widget |

## Design

### 1. Vendored libmpv (no Podfile, no unlisted package)

- New `ios/mpv_libs_build.sh` (mirrors `ios/libsmb2_build.sh`): downloads
  `MPVKit` 1.1.0-n9.0.2's `Libmpv.xcframework.zip` + the FFmpeg
  `Libav*.xcframework` set, verifies checksums, thins to the **ios-arm64**
  slice only (tvos/xros/simulator slices dropped), extracts into
  `ios/MpvLibs/Frameworks/` (gitignored).
- `project.pbxproj`: link + embed the xcframeworks on the Runner target
  (Frameworks phase + Embed Frameworks, `CodeSignOnCopy`). No CocoaPods: the
  project stays SPM-only.
- `ios.yml` runs the script before the IPA build; a new
  `tool/verify_ipa_mpv.py` (the `verify_ipa_libsmb2.py` pattern) asserts the
  IPA carries `Libmpv.framework` plus the LGPL relink material/notice.
  MPVKit's LGPL variant is the one we ship.

### 2. Loading it

- `_startMpvFallback` (the single `MediaKit.ensureInitialized()` call site,
  `player_screen.dart:1981`) passes the iOS path:
  `MediaKit.ensureInitialized(libmpv: await _iosMpvLibraryPath())`.
- `_iosMpvLibraryPath()`: try `'Libmpv.framework/Libmpv'` (media_kit's
  documented convention) then an absolute path from a tiny Swift helper
  (`Bundle.main.privateFrameworksPath` + the framework name) on the
  `dreamplayer/device` channel. The helper can go if the relative name works
  on the first TestFlight build - decided by evidence, not guesswork.

### 3. pubspec and rendering

- `media_kit_video: ^2.0.1` returns as a dependency, used **on iOS only**
  (`Video(controller:)` in the player's mpv branch). Android keeps
  `MpvSurfaceView` - the package's dormant Android code is bundle size only.
- iOS mpv branch mounts `Video`, Android keeps the SurfaceView; exactly one
  video surface per session (the existing hard constraint).

### 4. Dart gating (the engine becomes reachable on iOS)

- `_startMpvFallback`'s `if (!Platform.isAndroid) return;` allows iOS.
- Android-only mpv properties move behind `Platform.isAndroid`: the `wid`
  attach dance, `vo=null`, `android-surface-size`, `gpu-context=android`,
  `hwdec=mediacodec-copy`/`mediacodec`. iOS opens with `vo=gpu`,
  `gpu-api`/hwdec left at mpv defaults with `hwdec=videotoolbox` preferred
  where the retry path lets us choose (first device build decides;
  `videotoolbox-pl` is probed and used when present).
- Details screen: `Play with MPV` / `Try with MPV` stop being
  Android-gated; `_resolveEngine` / `_resolveFolderEngine` return
  `PlayEngine.mpv` for audio files on Android only (unchanged - iOS has no
  mpv audio path requirement; AetherEngine's audio session is better there).
- Engine labels: `libmpv` on iOS, and the "SDR only - no Dolby Vision / HDR"
  honesty row stays (mpv on iOS never has an AVPlayerLayer).

### 5. Feature matrix (phase 1)

Works on iOS mpv (all Dart or mpv-property level): transport/seek, audio
track select + the container-default pin + resume restore, subtitle select +
external attach + styling (`sub-*`), user `mpv.conf` (`parseMpvConf`),
speed, chapters, repeat/shuffle/sleep/A-B, skip pill (same clients), the
audio-only UI, PiP refusal for audio, the codec-error software retry,
bitrate/resume stats.

Deliberately out of phase 1: **SMB** (Android's `SmbHttpProxy` is Kotlin -
phase 2 builds the Swift loopback over the existing libsmb2 session),
**PiP** (no `AVPlayerLayer` to attach `AVPictureInPictureController` to),
**media session / notification** (Android's `PlaybackManager` is
Activity-scoped; mpv has none on either platform), **deinterlacing /
Anime4K / HDR mode matrix** (need libplacebo's gpu-next, which MPVKit's
build does not enable - phase 3 is our own libmpv build if the user wants
them). Frame interpolation is a spike item: `display-resample` may work on
`vo=gpu`.

### 6. Paywall, tests, docs

- Gates live in Dart and inherit unchanged; engine choice stays free
  (Android parity).
- Tests: source-reading pins for the gating, the conditional property set and
  the FFI path call (`test/mpv_ios_engine_test.dart`);
  `tool/ios_native_check.py` for any new Swift/pbxproj; a pure test for the
  iOS-safe property map if it becomes a helper.
- Docs: this section replaces "not started" in AGENTS.md when it ships;
  `CHANGELOG.md` (0.6.0) + the iOS release notes (engine choice, SDR-only
  label, the codec reason it exists).

### 7. Verification

`ios.yml` build + TestFlight; the user verifies on the iPad Pro M2: a file
AetherEngine struggles with, a Dolby Vision file (colours correct - the 0.36
bug would show pink/green), audio track switch, external subtitle + style,
resume, audio-only playback, and that Media3/AetherEngine is untouched for
local MP4/HDR.

## Size

This is a project, not a patch: roughly 8-12 tasks. Phase 1 alone is a
vendoring script, a pbxproj change, the Swift helper, the Dart gating and
conditionals, the pubspec/video-widget swap, tests and CI - a first
TestFlight build with the engine reachable, sources limited to
local/http(s)/WebDAV/Jellyfin/FTP/UPnP. Phase 2 (SMB bridge) is the one
that makes it useful for the user's NAS library.

## Approaches considered

| Approach | Verdict |
|---|---|
| Our own libmpv xcframework built in `ios.yml` (mpv 0.41 + libplacebo) | best features, biggest job; deferred to phase 3 |
| MPVKit via SPM + our own Swift view + Dart channel facade | no Dart rewrite false start - the FFI finding above kills the need; rejected as unnecessary |
| MPVKit's frameworks vendored by our CI + `MediaKit.ensureInitialized(libmpv:)` | **chosen** - modern mpv, zero Dart control-plane work, no Podfile |
| media-kit's darwin builds (v0.7.3) vendored | rejected: mpv 0.36 = the DV colour bug |
| `media_kit_libs_ios_video` pub package | rejected: unlisted, CocoaPods, and pins the 0.36 build |