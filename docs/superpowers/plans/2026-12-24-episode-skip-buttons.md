# Previous / Next Episode Buttons (issue #77) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add dedicated Previous / Next Episode buttons to the center transport row, outside the chapter buttons, with edge dimming and context-aware visibility.

**Architecture:** Reuse the existing sibling machinery (`_orderedSiblings` / `_pickSibling` / `_playSibling`). Add a fire-and-forget sibling snapshot (count + index) loaded at every video open, generalize `_pickSibling` with a `wrap` flag (audio keeps wrap, episodes do not), and render two new circled 48px buttons through the same TV/touch platform split as the chapter buttons.

**Tech Stack:** Flutter/Dart, existing `player_screen.dart` transport row, source-reading tests (the player screen cannot be pumped as a widget).

**Spec:** `docs/superpowers/specs/2026-12-24-episode-skip-buttons-design.md`

## Global Constraints

- Single hyphens everywhere (`-`), never em-dashes, in code comments, commit messages, CHANGELOG.
- All player transport buttons carry `ValueKey('transport_*')` (the TV focus-key rule from 2026-12-10).
- Touch-path non-TV buttons must not create `Focus`/`IconButton`/`_TvControlButton` in the subtree (the glow-flash saga in AGENTS.md). Same split as `_chapterButton`: `_TvControlButton` on TV only, bare `GestureDetector` on touch.
- The player screen needs a live platform view, so ALL its tests are source-reading tests (`File('lib/screens/player_screen.dart').readAsStringSync()`).
- Navigation is never paywall-gated.
- Use `Colors.white.withValues(alpha: ...)` (the repo's current style), not deprecated `withOpacity`.
- CHANGELOG entries: Android-appropriate phrasing only, no engine names, no iOS/TestFlight text.
- Run single test files with `flutter test test/<file>.dart`; full suite before push.

## Review Focus

- Jellyfin/network listing is slow or dead: the snapshot load is fire-and-forget, so buttons appear late or never and playback never waits. Pinned: loader called via a non-awaited pattern (Task 1).
- Current file not found in the listing (intent-opened files, path-shape mismatches): index unknown means buttons hidden, never a crash. Pinned: `_showEpisodeNav` requires the index (Task 2).
- Narrow portrait phone playing a chaptered file in a multi-video folder: five buttons in the pill must not overflow. Pinned: `FittedBox` + `BoxFit.scaleDown` around the row (Task 2).
- Rapid taps on Next while a switch is in flight: each tap re-opens via `_playSibling`; expectation is last-tap-wins with no crash (same behavior as the existing audio track skip, untested by constraint).
- The audio transport row must keep its wrapping skip and its single-track disable exactly as today. Pinned by updated strings in `test/audio_transport_row_test.dart` (Task 1).

---

### Task 1: Sibling snapshot plumbing (state, loader, `_pickSibling` wrap flag)

**Files:**
- Modify: `lib/screens/player_screen.dart` (anchor strings below, not line numbers)
- Modify: `test/audio_transport_row_test.dart` (two internal-string pins)
- Create: `test/episode_skip_buttons_test.dart`

**Interfaces:**
- Consumes: existing `_orderedSiblings() -> Future<List<VideoItem>?>`, `_siblingCount` field, `_loadAudioExtras()`, `_openCurrent()`, `_startMpvPrimary()`.
- Produces (Task 2 consumes these):
  - `int? _siblingsIndex` - 0-based position of the playing file in the sibling list; null while loading, when total < 2, or when the file is not in the listing.
  - `void _loadSiblingSnapshot()` - resets both fields, then fire-and-forget loads. Sets `_siblingCount` (existing field, unchanged meaning) and `_siblingsIndex`.
  - `Future<VideoItem?> _pickSibling(int delta, {bool wrap = true})` - wrap=false returns null at the ends.

- [ ] **Step 1: Write the failing tests**

In `test/episode_skip_buttons_test.dart`, following the `player_transport_order_test.dart` shape:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Pins the issue #77 episode-skip plumbing: the sibling snapshot that
/// feeds the center transport row's Previous/Next Episode buttons.
void main() {
  final player = File('lib/screens/player_screen.dart').readAsStringSync();

  test('the sibling snapshot loads at every video open, both engines', () {
    expect(player.contains('void _loadSiblingSnapshot()'), isTrue);
    // The loader resets both fields before listing (buttons hidden while
    // unknown) and reads the listing fire-and-forget.
    expect(player.contains('_siblingsIndex = null;'), isTrue);
    expect(player.contains('_siblingCount = null;'), isTrue);
    expect(player.contains('_orderedSiblings().then'), isTrue);
    // _openCurrent is the Media3 choke point; _startMpvPrimary never runs
    // _openCurrent, so it must load too.
    expect('if (!_hasVideoTrack) _loadAudioExtras();'.allMatches(player).length, greaterThanOrEqualTo(2));
    expect(player.contains('_loadSiblingSnapshot();'), isTrue);
    // The audio extras loader no longer duplicates the sibling load
    // (`Future<void> _openCurrent()` is the method right after it).
    final extrasStart = player.indexOf('void _loadAudioExtras()');
    final extras = player.substring(
      extrasStart,
      player.indexOf('Future<void> _openCurrent()', extrasStart),
    );
    expect(extras.contains('_siblingCount'), isFalse);
  });

  test('the audio transport row keeps wrapping skips and single-track disable', () {
    expect(player.contains('(_siblingCount ?? 0) > 1'), isTrue);
    // _skipTrack is explicit about wrapping (the audio row loops tracks).
    expect(player.contains('_pickSibling(delta, wrap: true)'), isTrue);
    // _pickSibling honours the flag: forward via nextPlaybackIndex, backward
    // wrapping only when wrap is set.
    expect(
      player.contains('nextPlaybackIndex(idx, siblings.length, wrap: wrap, shuffle: false)'),
      isTrue,
    );
    expect(
      player.contains('idx - 1 < 0 ? (wrap ? siblings.length - 1 : null) : idx - 1'),
      isTrue,
    );
  });
}
```

In `test/audio_transport_row_test.dart`, replace the two stale internal-string pins (the `'nextPlaybackIndex(idx, siblings.length, wrap: true, shuffle: false)'` expectation and the `'(idx - 1 < 0 ? siblings.length - 1 : idx - 1)'` expectation) with the wrap-parameterized strings above, and add `expect(player.contains('_pickSibling(delta, wrap: true)'), isTrue);` next to the existing `_skipTrack` pin.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/episode_skip_buttons_test.dart test/audio_transport_row_test.dart`
Expected: FAIL (no `_loadSiblingSnapshot`, no `wrap` parameter).

- [ ] **Step 3: Implement in `lib/screens/player_screen.dart`**

1. Next to the `_siblingCount` field declaration, add:

```dart
  /// 0-based position of the playing file inside the sibling listing
  /// (issue #77 episode buttons). Null while loading, when the folder lists
  /// fewer than two videos, or when the current file is not in the listing.
  int? _siblingsIndex;
```

2. Add the loader method (place it near `_pickSibling`):

```dart
  /// Loads the sibling snapshot the transport row's episode buttons read
  /// (issue #77): total count plus the current file's index in playback
  /// order. Fire-and-forget - a slow or dead listing must never delay
  /// playback; the buttons simply stay hidden until it answers.
  void _loadSiblingSnapshot() {
    _siblingCount = null;
    _siblingsIndex = null;
    unawaited(_orderedSiblings().then((s) {
      if (!mounted) return;
      final cur = _current;
      final idx = (s == null || s.length < 2)
          ? -1
          : s.indexWhere((v) => v.path == cur.path && v.uri == cur.uri);
      setState(() {
        _siblingCount = s?.length;
        _siblingsIndex = idx >= 0 ? idx : null;
      });
    }));
  }
```

3. In `_openCurrent`, immediately after the existing line `if (!_hasVideoTrack) _loadAudioExtras();`, add `_loadSiblingSnapshot();`.
4. In `_startMpvPrimary`, immediately after its own `if (!_hasVideoTrack) _loadAudioExtras();`, add `_loadSiblingSnapshot();`.
5. In `_loadAudioExtras`, delete the sibling block (the `_siblingCount = null;` line and the `unawaited(_orderedSiblings().then(...))` block) - the shared loader now covers it.
6. Change `_pickSibling`'s signature to `Future<VideoItem?> _pickSibling(int delta, {bool wrap = true})`, update its doc comment to mention the flag (manual episode skips pass wrap: false, issue #77), and parameterize the two index expressions:

```dart
    final nextIdx = delta > 0
        ? nextPlaybackIndex(idx, siblings.length, wrap: wrap, shuffle: false)
        : (idx - 1 < 0 ? (wrap ? siblings.length - 1 : null) : idx - 1);
```

7. In `_skipTrack`, make the wrap explicit: `_pickSibling(delta, wrap: true)`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/episode_skip_buttons_test.dart test/audio_transport_row_test.dart`
Expected: PASS. Then `flutter analyze` - clean.

- [ ] **Step 5: Commit**

```bash
git add lib/screens/player_screen.dart test/episode_skip_buttons_test.dart test/audio_transport_row_test.dart
git commit -m "feat(player): sibling snapshot + non-wrapping pick for episode buttons (issue #77)"
```

---

### Task 2: The episode buttons in the center transport row

**Files:**
- Modify: `lib/screens/player_screen.dart` (center transport Row + new members)
- Modify: `test/player_transport_order_test.dart` (new outermost-order test)
- Modify: `test/episode_skip_buttons_test.dart` (button pins)

**Interfaces:**
- Consumes: `_siblingsIndex`, `_siblingCount`, `_loadSiblingSnapshot()`, `_pickSibling(delta, wrap: false)`, `_playSibling(next)` from Task 1; `_chapterButton`'s platform-split pattern; `_TvControlButton` (params: `key`, `onPressed`, `iconSize`, `icon`, `color`, `onFocusChange`).
- Produces: user-facing buttons keyed `transport_prev_episode` / `transport_next_episode`.

- [ ] **Step 1: Write the failing tests**

Append to `test/episode_skip_buttons_test.dart`:

```dart
  test('episode buttons are gated on a known index in a multi-video folder', () {
    expect(
      player.contains(
        'bool get _showEpisodeNav => (_siblingCount ?? 0) > 1 && _siblingsIndex != null;',
      ),
      isTrue,
    );
    // Both row entries gate on the getter.
    expect('if (_showEpisodeNav)'.allMatches(player).length, 2);
  });

  test('the ends dim instead of wrapping', () {
    // First episode: previous disabled (null handler).
    expect(
      player.contains('(_siblingsIndex ?? 0) > 0 ? () => _skipEpisode(-1) : null'),
      isTrue,
    );
    // Last episode: next disabled (null handler).
    expect(
      player.contains('_siblingsIndex! < (_siblingCount ?? 0) - 1 ? () => _skipEpisode(1) : null'),
      isTrue,
    );
    // Episode skips never wrap; audio tracks always do.
    expect(player.contains('_pickSibling(delta, wrap: false)'), isTrue);
  });

  test('episode buttons look distinct: circled, larger, double arrows', () {
    expect(player.contains('Icons.keyboard_double_arrow_left'), isTrue);
    expect(player.contains('Icons.keyboard_double_arrow_right'), isTrue);
    // The chapter buttons keep their own icons.
    expect(player.contains('Icons.skip_previous'), isTrue);
    expect(player.contains('Icons.skip_next'), isTrue);
    final btnStart = player.indexOf('Widget _episodeButton(');
    final btn = player.substring(btnStart, player.indexOf('///', btnStart + 10));
    expect(btn.contains('BoxShape.circle'), isTrue);
    expect(btn.contains('iconSize: 48'), isTrue);
    expect(btn.contains('GestureDetector('), isTrue);
    // No Focus anywhere in the touch path (the glow-flash rule).
    expect(btn.contains('Focus('), isFalse);
    expect(btn.contains('IconButton'), isFalse);
  });
```

Add to `test/player_transport_order_test.dart` a new test after the existing two:

```dart
  test('the episode buttons sit outside the chapter buttons (issue #77)', () {
    final source = File('lib/screens/player_screen.dart').readAsStringSync();

    final start = source.indexOf('// Episode skip buttons (issue #77)');
    final end = source.indexOf('if (_chapterToast != null)');
    expect(start, greaterThan(-1), reason: 'the episode block moved');
    expect(end, greaterThan(start), reason: 'the transport cluster moved');

    final cluster = source.substring(start, end);

    final prevEp = cluster.indexOf('transport_prev_episode');
    final prevCh = cluster.indexOf('transport_prev_chapter');
    final play = cluster.indexOf('transport_play_pause');
    final nextCh = cluster.indexOf('transport_next_chapter');
    final nextEp = cluster.indexOf('transport_next_episode');

    final positions = {
      'prev episode': prevEp,
      'prev chapter': prevCh,
      'play/pause': play,
      'next chapter': nextCh,
      'next episode': nextEp,
    };
    positions.forEach((label, offset) {
      expect(offset, greaterThan(-1), reason: '$label left the cluster');
    });

    expect(prevEp, lessThan(prevCh));
    expect(prevCh, lessThan(play));
    expect(play, lessThan(nextCh));
    expect(nextCh, lessThan(nextEp));
  });
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/episode_skip_buttons_test.dart test/player_transport_order_test.dart`
Expected: FAIL (no `_showEpisodeNav`, no `_episodeButton`, no row entries).

- [ ] **Step 3: Implement in `lib/screens/player_screen.dart`**

1. Add the visibility getter next to `_siblingsIndex`:

```dart
  /// Issue #77: the episode prev/next buttons show only when the folder
  /// lists multiple playable videos AND the current file sits in that
  /// listing - standalone movies and unlistable sources show nothing.
  bool get _showEpisodeNav => (_siblingCount ?? 0) > 1 && _siblingsIndex != null;
```

2. Add the skip handler next to `_skipTrack`:

```dart
  /// Manual episode skip from the center transport row (issue #77). Like
  /// the audio track skip but NON-wrapping: at the ends the buttons dim
  /// instead of looping.
  Future<void> _skipEpisode(int delta) async {
    if (_touchLocked || !_backendReady) return;
    final next = await _pickSibling(delta, wrap: false);
    if (next == null || !mounted) return;
    await _playSibling(next);
  }
```

3. Add `_episodeButton` right after `_chapterButton`. Same platform split, larger and circled; a null `onPressed` renders the dimmed edge state:

```dart
  /// One episode-skip button (issue #77). Same platform split as
  /// [_chapterButton] - a real focusable button on TV, a bare tappable
  /// icon on touch (no Focus in the subtree, so no ring can flash) - but
  /// circled and larger so episode navigation reads differently from
  /// chapter navigation. A null [onPressed] is the dimmed edge state.
  Widget _episodeButton({
    Key? key,
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    final enabled = onPressed != null && _backendReady && !_inPip;
    if (_isTv) {
      return _TvControlButton(
        key: key,
        onPressed: enabled ? onPressed : null,
        iconSize: 48,
        icon: Icon(icon),
        color: enabled ? Colors.white : Colors.white24,
        onFocusChange: (_) => _showControls(),
      );
    }
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onPressed : null,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Container(
          width: 64,
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: enabled ? 0.14 : 0.06),
          ),
          child: IconTheme.merge(
            data: IconThemeData(
              size: 44,
              color: enabled ? Colors.white : Colors.white24,
            ),
            child: Icon(icon),
          ),
        ),
      ),
    );
  }
```

4. In the center transport Row (anchor: the line `child: _isAudioOnly && !_inPip`), wrap the Row in a scale-down guard and add the episode entries. The Row becomes:

```dart
                  child: _isAudioOnly && !_inPip
                      ? const SizedBox.shrink()
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Episode skip buttons (issue #77): OUTSIDE
                              // the chapter cluster so episode navigation
                              // reads differently from chapter navigation.
                              // Hidden for standalone movies and any source
                              // whose listing cannot place this file.
                              if (_showEpisodeNav) ...[
                                _episodeButton(
                                  key: const ValueKey('transport_prev_episode'),
                                  icon: Icons.keyboard_double_arrow_left,
                                  onPressed: (_siblingsIndex ?? 0) > 0
                                      ? () => _skipEpisode(-1)
                                      : null,
                                ),
                                const SizedBox(width: 8),
                              ],
                              // Chapter jump, beside play/pause on every platform
                              // (issue #40). ... (existing chapter/TV/play/TV/chapter
                              // entries unchanged)
```

and after the existing trailing `if (_chapters.length > 1) ...[ SizedBox(width: 8), _chapterButton(next) ]` block, append:

```dart
                              if (_showEpisodeNav) ...[
                                const SizedBox(width: 8),
                                _episodeButton(
                                  key: const ValueKey('transport_next_episode'),
                                  icon: Icons.keyboard_double_arrow_right,
                                  onPressed: _siblingsIndex! < (_siblingCount ?? 0) - 1
                                      ? () => _skipEpisode(1)
                                      : null,
                                ),
                              ],
```

Close the extra `)` for the `FittedBox` after the Row's closing paren.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/episode_skip_buttons_test.dart test/player_transport_order_test.dart test/audio_transport_row_test.dart`
Expected: PASS. Then `flutter analyze` - clean.

- [ ] **Step 5: Commit**

```bash
git add lib/screens/player_screen.dart test/episode_skip_buttons_test.dart test/player_transport_order_test.dart
git commit -m "feat(player): prev/next episode buttons outside the chapter controls (issue #77)"
```

---

### Task 3: Full suite, changelog, push, on-device build

**Files:**
- Modify: `CHANGELOG.md`

- [ ] **Step 1: Run the full test suite**

Run: `flutter test`
Expected: every test passes (the new pins plus the existing 364-test suite; `audio_transport_row_test.dart` updated pins included).

- [ ] **Step 2: Add the CHANGELOG entry**

Under the `# Changelog` header (above `## 0.6.1`), add:

```markdown
## 0.6.2

### Added

- **Previous / Next Episode buttons in the player** (issue #77): the center transport row gains two circled episode-skip buttons outside the chapter buttons, shown when the playing folder lists more than one video and hidden for standalone movies. Ordering matches auto-play next (season/episode aware). The buttons dim on the first and last episode instead of looping; the existing chapter buttons, play/pause and the audio transport row are unchanged. The row scales down on narrow screens so chapters plus episode buttons cannot overflow.
```

Commit:

```bash
git add CHANGELOG.md
git commit -m "chore: changelog 0.6.2 - prev/next episode buttons (issue #77)"
```

- [ ] **Step 3: Build and install on the phone (standing permission)**

Run: `flutter build apk --debug --target-platform android-arm64 --dart-define-from-file=.env && flutter install --debug -d a019b7f3`
Expected: build succeeds; install onto the OnePlus CPH2573. If no device is attached, note it and skip - the user verifies on-device.

Verify by eye: open a multi-file series folder from SMB or local storage, reveal controls, tap next episode (title switches instantly), check first/last dimming, then open a chaptered MKV in the same folder to see both button kinds.

- [ ] **Step 4: Push**

```bash
git push origin main
```
