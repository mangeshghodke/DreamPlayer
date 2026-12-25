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
    expect('if (!_hasVideoTrack) _loadAudioExtras();'
        .allMatches(player)
        .length, greaterThanOrEqualTo(2));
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

  test('the audio transport row keeps wrapping skips and single-track disable',
      () {
    expect(player.contains('(_siblingCount ?? 0) > 1'), isTrue);
    // _skipTrack is explicit about wrapping (the audio row loops tracks).
    expect(player.contains('_pickSibling(delta, wrap: true)'), isTrue);
    // _pickSibling honours the flag: forward via nextPlaybackIndex, backward
    // wrapping only when wrap is set.
    expect(
      player.contains(
          'nextPlaybackIndex(idx, siblings.length, wrap: wrap, shuffle: false)'),
      isTrue,
    );
    expect(
      player.contains(
          'idx - 1 < 0 ? (wrap ? siblings.length - 1 : null) : idx - 1'),
      isTrue,
    );
  });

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
    // Match logic, not line breaks.
    final flat = player.replaceAll(RegExp(r'\s+'), ' ');
    // First episode: previous disabled (null handler).
    expect(
      flat.contains(
          '(_siblingsIndex ?? 0) > 0 ? () => _skipEpisode(-1) : null'),
      isTrue,
    );
    // Last episode: next disabled (null handler).
    expect(
      flat.contains(
          '_siblingsIndex! < (_siblingCount ?? 0) - 1 ? () => _skipEpisode(1) : null'),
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

  test('the mpv reload path refreshes the snapshot too', () {
    // _playSibling routes mpv switches through _reloadMpv, which never
    // runs _openCurrent - the snapshot must reload there or the episode
    // buttons keep the previous file's dim/enabled state for the rest of
    // the session (review finding, 2026-12-25).
    final start = player.indexOf('Future<void> _reloadMpv(');
    final end = player.indexOf('/// The file/stream URL handed to libmpv', start);
    expect(start, greaterThan(-1));
    expect(end, greaterThan(start));
    final body = player.substring(start, end);
    expect(body.contains('_loadSiblingSnapshot();'), isTrue);
  });

  test('the snapshot reset is atomic so stale buttons never linger', () {
    // The reset must be a setState, not two bare field writes, or the UI
    // keeps rendering the previous file's button states until the listing
    // answers (review finding, 2026-12-25).
    final start = player.indexOf('void _loadSiblingSnapshot()');
    final stop = player.indexOf('unawaited(', start);
    expect(start, greaterThan(-1));
    expect(stop, greaterThan(start));
    final body = player.substring(start, stop);
    expect(
      body.contains(
        'setState(() {\n      _siblingCount = null;\n      _siblingsIndex = null;\n    });',
      ),
      isTrue,
    );
  });
}
