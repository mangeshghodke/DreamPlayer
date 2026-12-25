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
}
