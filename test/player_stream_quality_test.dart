import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source-reading pins for the Jellyfin stream-quality picker (quick win #7),
/// player-sheet half. The player screen needs a live platform view, so the
/// wiring is pinned against the source instead of a pumped widget.
void main() {
  late String screen;

  setUpAll(() {
    screen = File('lib/screens/player_screen.dart').readAsStringSync();
  });

  group('sheet row', () {
    test('the sheet grows a Stream quality section', () {
      expect(screen, contains('Stream quality'));
      expect(screen, contains('expandQuality'));
    });

    test('the row only shows for Jellyfin video items', () {
      // Guard on the server id and the media type (audio streams have no
      // video tiers to offer).
      expect(
        RegExp(
          r'_current\.jellyfinServerId != null[^\n]*\n?[^\n]*isVideoQualityAvailable|isVideoQualityAvailable[^\n]*\n?[^\n]*_current\.jellyfinServerId != null',
        ).hasMatch(screen),
        isTrue,
      );
      expect(screen, contains('mediaTypeForVideo'));
    });

    test('the current tier comes from the live URI', () {
      expect(
        screen,
        contains('streamQualityForTranscodeUri(_current.uri)'),
      );
    });
  });

  group('_switchStreamQuality', () {
    test('reopens with the rebuilt item at the current position', () {
      expect(screen, contains('_switchStreamQuality('));
      expect(screen, contains('transcodedVideoItem('));
      expect(screen, contains('directPlayVideoItem('));
      expect(screen, contains('_reopenAt(_position, _duration, video: next)'));
    });

    test('the mpv engine reopens too (no dead row)', () {
      final start = screen.indexOf('_switchStreamQuality(');
      expect(start, greaterThan(0));
      final body = screen.substring(start, start + 2200);
      expect(body, contains('_reloadMpv(next, _position.inMilliseconds)'));
    });

    test('leaving a transcoded tier stops the old server-side job first', () {
      final start = screen.indexOf('_switchStreamQuality(');
      final body = screen.substring(start, start + 2200);
      final stop = body.indexOf('_stopTranscodeJob()');
      final open = body.indexOf('_reopenAt(_position, _duration, video: next)');
      expect(stop, greaterThan(0));
      expect(stop, lessThan(open));
    });
  });

  group('_reopenAt signature', () {
    test('accepts an explicit replacement video', () {
      expect(
        screen,
        contains(
          'Future<void> _reopenAt(Duration pos, Duration dur, {VideoItem? video})',
        ),
      );
    });
  });
}