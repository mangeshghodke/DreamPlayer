import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// TV player control buttons need stable keys.
///
/// The transport row grows when chapters arrive (previous/next are prepended
/// and appended) and the top bar's right cluster changes with mpv/lyrics
/// state. Without keys Flutter re-matches those children BY INDEX, so each
/// `_TvControlButtonState`'s `late final _node` ends up holding a focus node
/// that now belongs to a DIFFERENT button: the reveal lands on play/pause but
/// the highlight paints the -10 s control, focus vanishes when the user walks
/// between the pill and the seekbar, and the top-right info button cannot be
/// activated (user reports 2026-12-10).
void main() {
  late String src;

  setUpAll(() {
    src = File('lib/screens/player_screen.dart').readAsStringSync();
  });

  group('control buttons carry stable keys', () {
    test('the transport row is keyed per button', () {
      for (final key in const [
        'transport_prev_episode',
        'transport_prev_chapter',
        'transport_seek_back',
        'transport_play_pause',
        'transport_seek_forward',
        'transport_next_chapter',
        'transport_next_episode',
      ]) {
        expect(src.contains("ValueKey('$key')"), isTrue,
            reason: 'missing $key');
      }
    });

    test('the top bar is keyed per button (info button included)', () {
      for (final key in const [
        'top_bar_back',
        'top_bar_info',
        'top_bar_art_style',
        'top_bar_lyrics',
        'top_bar_tune',
      ]) {
        expect(src.contains("ValueKey('$key')"), isTrue,
            reason: 'missing $key');
      }
    });

    test('the bottom bar is keyed per button', () {
      for (final key in const ['bottom_bar_audio', 'bottom_bar_subs']) {
        expect(src.contains("ValueKey('$key')"), isTrue,
            reason: 'missing $key');
      }
    });

    test('_TvControlButton forwards the key', () {
      expect(src.contains('const _TvControlButton({\n    super.key,'), isTrue);
    });

    test('_episodeButton accepts and forwards a key', () {
      expect(src.contains('Widget _episodeButton({\n    Key? key,'), isTrue);
      // Both branches (TV and touch) must carry the key.
      final start = src.indexOf('Widget _episodeButton(');
      final body = src.substring(start, src.indexOf('/// Number of playable siblings', start));
      expect(RegExp(r'key: key,').allMatches(body).length >= 2, isTrue);
    });

    test('_chapterButton accepts and forwards a key', () {
      expect(src.contains('Widget _chapterButton({\n    Key? key,'), isTrue);
      // The touch branch must carry it too - identity matters there as well.
      expect(src.contains('return GestureDetector(\n      key: key,'), isTrue);
    });

    test('every keyed button passes the key in the call', () {
      // Each wxidget call must actually GIVE a key, not just have one
      // available: count key: ValueKey occurrences in the control calls.
      final calls = RegExp(r"_TvControlButton\(\s*(?:\n\s*)?key: const ValueKey\(")
          .allMatches(src)
          .length;
      expect(calls >= 9, isTrue,
          reason: 'the control call sites must pass their keys (found $calls)');
    });
  });

  group('the video surface never takes the remote', () {
    test('the platform view subtree is excluded from focus', () {
      // PlatformViewLink wraps its surface in a Focus node for
      // framework<->native focus sync. Focusable, it is the FIRST focusable
      // widget in the player Stack, so it holds the remote and every D-pad
      // press dies there: no control responds, focus "vanishes" on video
      // (audio worked because no video surface is mounted for it).
      expect(src.contains('Positioned.fill(child: ExcludeFocus(child: videoLayer))'),
          isTrue);
    });

    test('the native surface blocks Android-side focus too', () {
      // Belt and braces: the ANDROID side also must not take focus, or the
      // keys never reach Flutter at all.
      final kt = File('android/app/src/main/kotlin/com/dreamplayer/app/ExoPlayerView.kt')
          .readAsStringSync();
      expect(kt.contains('descendantFocusability = android.view.ViewGroup.FOCUS_BLOCK_DESCENDANTS'),
          isTrue);
      expect(kt.contains('isFocusable = false'), isTrue);
      final mpv = File('android/app/src/main/kotlin/com/dreamplayer/app/MpvSurfaceView.kt')
          .readAsStringSync();
      expect(mpv.contains('FOCUS_BLOCK_DESCENDANTS'), isTrue);
    });
  });
}
