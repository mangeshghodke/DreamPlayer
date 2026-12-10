import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The "Video info" sheet behind the player's ⓘ button must scroll with the
/// D-pad on a TV (user report 2026-12-10).
///
/// Its rows are read-only cards - nothing focusable - so up/down never
/// reached the ListView and the sheet appeared stuck. The rows are therefore
/// wrapped in TvFocusWrap on TV (focus moves row-to-row, the ListView follows
/// focus), leaving the phone layout untouched.
///
/// The player screen cannot be pumped in a widget test (it needs a live video
/// platform view), so the wiring is pinned by reading the source.
void main() {
  late String src;

  setUpAll(() {
    src = File('lib/screens/player_screen.dart').readAsStringSync();
  });

  group('info sheet rows are TV-focusable', () {
    test('the sheet wraps its rows in TvFocusWrap', () {
      expect(src.contains('import \'../widgets/tv_tile.dart\';'), isTrue);
      // The gate and the wrapper appear together in the row builder.
      expect(src.contains('if (!isTvMode(context)) return card;'), isTrue);
      expect(src.contains('return TvFocusWrap('), isTrue);
    });

    test('the wrapper does not inset the card twice', () {
      // The sheet row already pads itself by 20 px; TvFocusWrap's default
      // margin would add a second inset and darken the row spacing.
      expect(
        RegExp(r'return TvFocusWrap\(\s*margin: EdgeInsets\.zero,').hasMatch(src),
        isTrue,
      );
    });

    test('the phone path returns the plain card', () {
      expect(src.contains('final card = Padding('), isTrue);
    });
  });
}