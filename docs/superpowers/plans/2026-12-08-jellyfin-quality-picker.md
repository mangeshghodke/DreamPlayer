# Jellyfin Stream Quality Picker Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the user pick a server-transcoded quality (Original / 1080p / 720p / 480p) before or during playback of a Jellyfin item.

**Architecture:** A pure `StreamQuality` tier mapping feeds a new `JellyfinClient.transcodedVideoItem` builder that reuses the existing `master.m3u8` URL path; the details screen opens a quality sheet on long-press of Play, and the player ⋮ sheet switches tiers mid-playback by reopening the stream at the current position. Session-only; the existing automatic fallback is untouched.

**Tech Stack:** Flutter/Dart, JellyfinClient (pure Dart), Media3 + mpv engines unchanged.

**Spec:** `docs/superpowers/specs/2026-12-08-quick-wins-7-16-20-design.md` (section "Approaches and picks - #7")

## Global Constraints

- Single branch `main`; commit and push after every task.
- TDD: every task starts with a failing test.
- No em-dashes in any prose (comments, strings, docs, commit messages).
- New user-visible strings go in all five ARB files (en, es, zh, ru, fr).
- `flutter analyze` clean and the full `flutter test` suite green at the end of every task.
- Transcode is never automatic: the existing `_tryTranscodeFallback` stays exactly as it is.
- MediaMetadataRetriever frame grabs stay banned (not used here).

## Review Focus

- Audio-only Jellyfin items (mediaType Audio) must not offer video tiers - the `master.m3u8` Videos endpoint would fail. Pinned by a test in Task 1 (`isVideoQualityAvailable`) + the gate in Task 3.
- Server no longer saved / not authenticated at pick time: honest failure message, no silent direct-play. Pinned in Task 2 (returns null) + Task 3 (snackbar on null).
- Resume position survives the switch (same resumeKey, reopen at current position). Pinned in Task 4.
- Switching from a transcoded tier back to Original stops the server-side encode job via the existing `_stopTranscodeJob`. Pinned by source pin in Task 4.
- mpv engine: the switched stream is a plain HTTP URL, so it opens unchanged; pinned by source pin that no engine special-case is added (Task 4).

---

### Task 1: StreamQuality tier mapping (pure)

**Files:**
- Create: `lib/utils/stream_quality.dart`
- Test: `test/stream_quality_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `enum StreamQuality { original, p1080, p720, p480 }`; extension getters `label` (String), `maxBitrateBps` (int?, null for original), `heightPx` (int?), `isTranscoded` (bool); `StreamQuality? streamQualityForTranscodeUri(String? uri)` (parses `MaxStreamingBitrate` back to a tier, null for non-transcode/unparseable); `bool isVideoQualityAvailable(String? mediaType)` (false for `Audio`, true otherwise).

- [ ] **Step 1: Write the failing test** - `test/stream_quality_test.dart` covering: labels are exactly `Original` / `1080p` / `720p` / `480p`; `maxBitrateBps` is 8000000 / 4000000 / 1500000 and null for original; `heightPx` is 1080 / 720 / 480 and null for original; `isTranscoded` true only for the three tiers; `streamQualityForTranscodeUri('http://x/Videos/i/master.m3u8?MaxStreamingBitrate=4000000')` returns p720; the same URI with 8000000 returns p1080; a direct-play URL returns null; null returns null; `isVideoQualityAvailable('Audio')` is false, `isVideoQualityAvailable('Video')` and null are true.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/stream_quality_test.dart`
Expected: FAIL (file `lib/utils/stream_quality.dart` does not exist).

- [ ] **Step 3: Implement `lib/utils/stream_quality.dart`**

The enum plus extension; `streamQualityForTranscodeUri` requires the URI to contain `master.m3u8`, then parses the `MaxStreamingBitrate` query value as an int and returns the tier whose `maxBitrateBps` equals it (null when it matches none or the value is unparseable).

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/stream_quality_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/utils/stream_quality.dart test/stream_quality_test.dart
git commit -m "feat: StreamQuality tier mapping for the Jellyfin transcode picker (quick win #7)"
```

### Task 2: JellyfinClient quality-aware item builders

**Files:**
- Modify: `lib/services/jellyfin_client.dart` (the `transcodeUrl` builder around line 1131 and `transcodeFallbackFor` around line 1347)
- Test: `test/jellyfin_test.dart` (add a `StreamQuality` group)

**Interfaces:**
- Consumes: `StreamQuality` from Task 1.
- Produces: `String transcodeUrl(JellyfinServer, JellyfinItem, {required String devId, int? maxBitrateBps, int? heightPx})` (new optional params become `VideoBitrate`/`MaxStreamingBitrate` and new `Height` keys; existing callers unchanged); `Future<VideoItem?> transcodedVideoItem(VideoItem, StreamQuality)` (returns the input unchanged for `original`, null when the item is not Jellyfin / the server is gone / quality is video-only on an audio item, else a copy with the tier URI, same resumeKey/duration/sizeBytes/resolution/title, `httpHeaders` and `allowSelfSigned` preserved, `isTranscoded: true`); `Future<VideoItem?> directPlayVideoItem(VideoItem)` (rebuilds the direct-play `streamUrl` item symmetrically). `transcodeFallbackFor` additionally preserves `httpHeaders` (one-line fix in the returned VideoItem).

- [ ] **Step 1: Write the failing tests** - in `test/jellyfin_test.dart`: `transcodeUrl` with `maxBitrateBps: 4000000, heightPx: 720` contains `VideoBitrate=4000000`, `MaxStreamingBitrate=4000000` and `Height=720`; without the new params the URL is byte-identical to today's; `transcodedVideoItem` returns the same instance for `original`, null for a VideoItem without `jellyfinServerId`, null for `jellyfinItemId == null`, and for a valid item returns a copy whose uri contains `master.m3u8` + the tier bitrate, whose `resumeKey`/`title`/`httpHeaders` equal the input and whose `isTranscoded` is true; `directPlayVideoItem` returns a copy with `static=true` in the uri and the same resumeKey. (Reuse the existing fake/hand-built JellyfinItem patterns in that test file; no network.)

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/jellyfin_test.dart`
Expected: FAIL (no `transcodedVideoItem` / `directPlayVideoItem`).

- [ ] **Step 3: Implement the builders in `jellyfin_client.dart`**

Extract the server lookup used by `transcodeFallbackFor` into one private `Future<JellyfinServer?> serverForVideo(VideoItem)`; `transcodedVideoItem`, `directPlayVideoItem` and `transcodeFallbackFor` all use it. Build `JellyfinItem(id: itemId, name: video.title)` as the fallback already does.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/jellyfin_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/services/jellyfin_client.dart test/jellyfin_test.dart
git commit -m "feat: quality-aware Jellyfin VideoItem builders (quick win #7) - tier URL + direct-play rebuild, httpHeaders preserved"
```

### Task 3: Details screen quality sheet (long-press Play)

**Files:**
- Modify: `lib/screens/tmd_details_screen.dart` (`_play` around line 1549; the bottom-bar Play buttons around lines 2148, 2176, 2207)
- Modify: `lib/l10n/app_en.arb`, `lib/l10n/app_es.arb`, `lib/l10n/app_zh.arb`, `lib/l10n/app_ru.arb`, `lib/l10n/app_fr.arb`
- Test: `test/jellyfin_quality_picker_test.dart` (source-reading pins, the screen needs a network layer and cannot be pumped whole)

**Interfaces:**
- Consumes: `StreamQuality` (Task 1), `JellyfinClient.transcodedVideoItem` (Task 2).
- Produces: `Future<void> _play({bool fromBeginning = false, PlayEngine? engine, StreamQuality quality = StreamQuality.original})` and `Future<void> _openQualitySheet()` on `_TmdDetailsScreenState`.

- [ ] **Step 1: Write the failing test** - source-reading pins: `_play` accepts a `quality` parameter; when `quality != StreamQuality.original` and the video is a Jellyfin item the route is pushed with the result of `transcodedVideoItem`; a null result shows a SnackBar and does not navigate; `GestureDetector(onLongPress:` wraps the Play FilledButton (both the resume row and the plain-Play branches); the sheet lists one row per `StreamQuality.values` with `radio_button_checked` on the current pick and a caption that transcoding drops Dolby Vision/HDR; the sheet is offered for Jellyfin items only (guard on `widget.video?.jellyfinServerId`).

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/jellyfin_quality_picker_test.dart`
Expected: FAIL (no quality plumbing).

- [ ] **Step 3: Implement** - add the four new ARB keys (sheet title, caption, failure SnackBar text, tier labels come from `StreamQuality.label` so no per-tier strings); `GestureDetector` wraps the two `_tvWrap(FilledButton...)` buttons (`behavior: HitTestBehavior.translucent` so the tap still reaches the button); `_openQualitySheet` is a `showModalBottomSheet` radio list that pops with the pick and calls `_play(quality: q)`.

- [ ] **Step 4: Run tests to verify it passes**

Run: `flutter test test/jellyfin_quality_picker_test.dart test/stream_quality_test.dart && flutter analyze`
Expected: PASS, no issues.

- [ ] **Step 5: Commit**

```bash
git add lib/screens/tmd_details_screen.dart lib/l10n/ test/jellyfin_quality_picker_test.dart
git commit -m "feat: long-press Play opens the stream quality sheet (quick win #7)"
```

### Task 4: Player sheet quality switch

**Files:**
- Modify: `lib/screens/player_screen.dart` (`_openMoreSheet` around line 8126; `_reopenAt` around line 4900; field area near `_transcodeActive` line 490)
- Test: `test/player_stream_quality_test.dart` (source-reading pins)

**Interfaces:**
- Consumes: Tasks 1-2.
- Produces: `StreamQuality get _streamQuality` (derived: `streamQualityForTranscodeUri(_current.uri) ?? original`, recomputed when `_current` changes); `Future<void> _switchStreamQuality(StreamQuality q)`; `Future<void> _reopenAt(Duration pos, Duration dur, {VideoItem? video})` (video defaults to `_current`).

- [ ] **Step 1: Write the failing test** - pins: the ⋮ sheet has a `Stream quality` section visible only when `_current.jellyfinServerId != null` and `isVideoQualityAvailable(mediaType)`; each tier row radios against the current quality; picking a tier calls `_switchStreamQuality`; `_switchStreamQuality` rebuilds the item (transcoded or direct), sets `_current`, reopens at the current position (passes `video:`), and calls `_stopTranscodeJob()` when leaving a transcoded tier (source pin on the `_stopTranscodeJob` call inside the `original` branch); no engine special-case exists for the mpv path.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/player_stream_quality_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement** - add the `expandQuality` bool and dropdown following the `expandFlip` pattern exactly; `_switchStreamQuality` builds the new item, `setState(() { _current = v; })`, then `await _reopenAt(_position, _duration, video: v)`; when the previous URI was a transcode URI, call the existing `_stopTranscodeJob()` before reopening.

- [ ] **Step 4: Run tests to verify it passes**

Run: `flutter test test/player_stream_quality_test.dart && flutter test`
Expected: all green.

- [ ] **Step 5: Commit**

```bash
git add lib/screens/player_screen.dart test/player_stream_quality_test.dart
git commit -m "feat: switch stream quality mid-playback from the player sheet (quick win #7)"
```

### Task 5: Docs pass and full verification

**Files:**
- Modify: `CHANGELOG.md` (`## 0.6.0` Added), `AGENTS.md` (tick #7 in the competitor-gap tables + roadmap order line), `docs/features.md` (Jellyfin section)

**Interfaces:**
- Consumes: Tasks 1-4.

- [ ] **Step 1: Write the CHANGELOG entry** - one bullet under `## 0.6.0` -> `### Added`: long-press Play and the player sheet pick a server-transcoded tier (Original/1080p/720p/480p), session-only, transcoding drops Dolby Vision/HDR and the sheet says so; the fallback-on-error behavior is unchanged. Reference the test files.

- [ ] **Step 2: Update AGENTS.md and docs/features.md** - mark #7 done in both gap tables; note the only-obvious cost (transcode loses DV/HDR) in AGENTS.md.

- [ ] **Step 3: Full verification**

Run: `flutter analyze && flutter test`
Expected: no issues; full suite green (baseline was 1856).

- [ ] **Step 4: Commit and push**

```bash
git add CHANGELOG.md AGENTS.md docs/features.md
git commit -m "docs: CHANGELOG/AGENTS/website for the Jellyfin quality picker (quick win #7)"
git push origin main
```