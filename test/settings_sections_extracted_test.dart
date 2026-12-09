import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source-reading pins for the TV two-pane Settings refactor: every section's
/// rows must live in ONE builder that both layouts render, so the accordion
/// (phone/tablet) and the TV right pane cannot drift apart. Section drift is
/// the anti-goal of the whole change.
void main() {
  late String src;

  setUpAll(() {
    src = File('lib/screens/settings_screen.dart').readAsStringSync();
  });

  group('section builders exist and are the single source', () {
    test('each top-level section has a _sectionX() builder', () {
      for (final name in const [
        'General',
        'Player',
        'Audio',
        'Subtitles',
        'Metadata',
        'About',
        'Help',
        'Premium',
        'Support',
      ]) {
        // Whitespace-tolerant: the list literal may sit on the next line.
        expect(
          RegExp(r'List<Widget> _section' + name + r'\(\)\s*=>\s*\[')
              .hasMatch(src),
          isTrue,
          reason: 'missing _section$name() builder',
        );
      }
    });

    test("build's accordion children call the builders, not inline lists", () {
      for (final name in const [
        'General',
        'Player',
        'Audio',
        'Subtitles',
        'Metadata',
        'About',
      ]) {
        expect(
          src.contains('children: _section$name()'),
          isTrue,
          reason: 'the $name ExpansionTile must render _section$name()',
        );
      }
    });

    test('the three nested accordions have their own row lists', () {
      // On TV these render as a sub-header + rows, so the accordion and the
      // TV pane must share one list rather than each holding a copy.
      expect(src.contains('List<Widget> _badgeOptionsRows()'), isTrue);
      expect(src.contains('List<Widget> _ac3VolumeBody()'), isTrue);
      expect(src.contains('List<Widget> _faqTiles()'), isTrue);
      expect(src.contains('children: _badgeOptionsRows()'), isTrue);
      expect(src.contains('children: _ac3VolumeBody()'), isTrue);
      expect(src.contains('children: _faqTiles()'), isTrue);
    });

    test('_LayoutSection can render bare (no accordion header) on TV', () {
      expect(src.contains('this.bare = false'), isTrue);
      expect(src.contains('final bool bare;'), isTrue);
    });

    test('a distinctive row text appears exactly once (no copies)', () {
      // `settingsOnScreenBadges` is a single Row in the Player section today;
      // two occurrences would mean the section body was copied rather than
      // shared between the accordion and the TV pane. (Strings that appear
      // twice today - a row plus its dialog label, like
      // `settingsDefaultEngine` - must not be used for this pin.)
      final matches = RegExp('settingsOnScreenBadges').allMatches(src).length;
      expect(matches, 1,
          reason: 'the badges row appears $matches times - the sections have '
              'been duplicated between layouts');
    });
  });
}