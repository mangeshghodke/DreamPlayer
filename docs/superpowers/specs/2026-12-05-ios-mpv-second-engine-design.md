# iOS second engine: libmpv (MPVKit) Implementation Design

Date: 2026-12-05
Status: **PARKED by user decision 2026-12-05 - do not implement.** The research
below stands (it is the accurate picture of the options); the work starts only
on an explicit go-ahead.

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