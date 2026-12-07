import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/utils/screen_flip.dart';

void main() {
  group('ScreenFlip', () {
    test('off leaves the surface untouched', () {
      expect(flipScaleX(ScreenFlip.off), 1.0);
      expect(flipScaleY(ScreenFlip.off), 1.0);
    });

    test('horizontal mirrors X only', () {
      expect(flipScaleX(ScreenFlip.horizontal), -1.0);
      expect(flipScaleY(ScreenFlip.horizontal), 1.0);
    });

    test('vertical mirrors Y only', () {
      expect(flipScaleX(ScreenFlip.vertical), 1.0);
      expect(flipScaleY(ScreenFlip.vertical), -1.0);
    });

    test('both mirrors both axes', () {
      expect(flipScaleX(ScreenFlip.both), -1.0);
      expect(flipScaleY(ScreenFlip.both), -1.0);
    });

    test('every mode carries a label', () {
      for (final f in ScreenFlip.values) {
        expect(f.label.isNotEmpty, isTrue);
      }
    });
  });

  group('player wiring (source-reading)', () {
    late String src;

    setUpAll(() {
      src = File('lib/screens/player_screen.dart').readAsStringSync();
    });

    test('every video-surface branch is wrapped in the flip transform', () {
      // Media3 ExoPlayerView + both mpv SurfaceView branches (with and
      // without the forced-aspect box).
      expect(
        'scaleX: flipScaleX(_screenFlip),'.allMatches(src).length,
        3,
      );
      expect(
        'scaleY: flipScaleY(_screenFlip),'.allMatches(src).length,
        3,
      );
      // Never rebuilds the surface: the view itself is inside, untouched.
      expect(
        src.contains(
          'child: ExoPlayerView(\n                      controller: _exo! as ExoPlayerController,\n                      fitMode: _fitMode,\n                    ),',
        ),
        isTrue,
      );
    });

    test('the more sheet offers the four flip modes', () {
      expect(src.contains('for (final flip in ScreenFlip.values)'), isTrue);
      expect(src.contains('setState(() => _screenFlip = flip);'), isTrue);
    });
  });
}