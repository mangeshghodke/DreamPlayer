import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source-reading pins for the Jellyfin stream-quality picker (quick win #7),
/// details-screen half. The details screen needs a network layer, so the
/// wiring is pinned against the source instead of a pumped widget.
void main() {
  late String screen;
  late String arbEn;

  setUpAll(() {
    screen = File('lib/screens/tmd_details_screen.dart').readAsStringSync();
    arbEn = File('lib/l10n/app_en.arb').readAsStringSync();
  });

  group('_play accepts a quality', () {
    test('the _play signature carries a StreamQuality parameter', () {
      expect(
        screen,
        contains(
          "Future<void> _play({\n    bool fromBeginning = false,\n    PlayEngine? engine,\n    StreamQuality quality = StreamQuality.original,\n  })",
        ),
      );
    });

    test('a non-original Jellyfin pick builds the tier item', () {
      expect(screen, contains('transcodedVideoItem('));
      expect(screen, contains('target = tierVideo'));
      expect(screen, contains('video: target,'));
    });

    test('a failed build shows a snackbar and does not navigate', () {
      expect(screen, contains('playerStreamQualityFailed'));
      // The null branch must return before the push uses the tier item.
      final idx = screen.indexOf('if (tierVideo == null)');
      final assign = screen.indexOf('target = tierVideo');
      expect(idx, greaterThan(0));
      expect(assign, greaterThan(idx));
    });
  });

  group('long-press opens the sheet', () {
    test('all three Play buttons are wrapped for a long-press', () {
      expect(screen, contains('_openQualitySheet'));
      // One shared wrapper used by the resume row, the has-resume branch and
      // the no-resume branch.
      expect(
        RegExp(r'_qualityLongPress\(').allMatches(screen).length,
        greaterThanOrEqualTo(4),
      );
      expect(screen, contains('onLongPress: () => _openQualitySheet()'));
    });

    test('the tap still reaches the button (translucent behavior)', () {
      expect(screen, contains('HitTestBehavior.translucent'));
    });
  });

  group('the sheet itself', () {
    test('one radio row per tier', () {
      expect(screen, contains('for (final q in StreamQuality.values)'));
      expect(screen, contains('radio_button_checked'));
    });

    test('the caption says transcoding drops Dolby Vision / HDR', () {
      expect(arbEn, contains('playerStreamQualityCaption'));
      final caption =
          RegExp(r'"playerStreamQualityCaption": "([^"]*)"')
                  .firstMatch(arbEn)
                  ?.group(1) ??
              '';
      expect(caption, isNotEmpty);
      expect(caption, contains('Dolby Vision'));
      expect(caption, contains('HDR'));
    });

    test('only Jellyfin items offer the sheet', () {
      expect(
        RegExp(r'video\.jellyfinServerId == null').hasMatch(screen),
        isTrue,
      );
    });

    test('audio items never reach the tier sheet', () {
      // Reviewer finding: the details screen used to gate on the server id
      // alone, so a Jellyfin audio file long-press presented all four tiers
      // and only failed after a pick. The media-type gate must precede the
      // sheet (pin: the gate is inside _openQualitySheet, before the sheet).
      final start = screen.indexOf('Future<void> _openQualitySheet()');
      expect(start, greaterThan(0));
      final body = screen.substring(start, start + 700);
      expect(body, contains('isVideoQualityAvailable('));
      expect(body, contains('mediaTypeForVideo(video)'));
      // And it happens BEFORE the sheet is shown.
      final gate = body.indexOf('mediaTypeForVideo(video)');
      final sheet = body.indexOf('showModalBottomSheet<void>(');
      expect(gate, greaterThan(0));
      expect(gate, lessThan(sheet));
    });
  });

  group('localization', () {
    test('the new keys exist in all five locales', () {
      for (final locale in ['en', 'es', 'zh', 'ru', 'fr']) {
        final arb = File('lib/l10n/app_$locale.arb').readAsStringSync();
        expect(arb, contains('"playerStreamQuality"'),
            reason: 'sheet title missing in $locale');
        expect(arb, contains('"playerStreamQualityCaption"'),
            reason: 'caption missing in $locale');
        expect(arb, contains('"playerStreamQualityFailed"'),
            reason: 'failure text missing in $locale');
      }
    });
  });
}