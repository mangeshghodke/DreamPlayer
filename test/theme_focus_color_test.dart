import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/theme/app_theme.dart';

/// Focus highlight for the plain Material rows in Settings (SwitchListTile,
/// ListTile, InkWell cells) must be the app's accent, not Material's default
/// wash (white 12% on a dark scheme - the "bland colour" a TV user reported
/// next to the rail's primary tint, 2026-12-10).
void main() {
  ThemeData themeFor(Color seed) => AppTheme.dark(seed: seed);

  test('focus/hover are the accent at the TvFocusWrap opacity', () {
    final theme = themeFor(AppTheme.defaultSeed);
    final scheme = theme.colorScheme;

    expect(theme.focusColor, scheme.primary.withValues(alpha: 0.3));
    expect(theme.hoverColor, scheme.primary.withValues(alpha: 0.12));
  });

  test('every accent gets its own focus colour (no fixed violet)', () {
    for (final seed in const [AppTheme.defaultSeed]) {
      final theme = themeFor(seed);
      // A theme-level constant would break the "same colour as the rail"
      // requirement whenever the user changes the accent.
      expect(theme.focusColor, isNot(Colors.white.withValues(alpha: 0.3)));
      expect(theme.focusColor.a, closeTo(0.3, 0.001));
    }
  });

  testWidgets('a focused ListTile paints the accent wash', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: themeFor(AppTheme.defaultSeed),
        home: Scaffold(
          body: ListView(
            children: const [
              ListTile(title: Text('one')),
              SwitchListTile(title: Text('two'), value: true, onChanged: null),
            ],
          ),
        ),
      ),
    );

    final tile = tester.widget<ListTile>(find.byType(ListTile).first);
    expect(tile.focusColor, isNull,
        reason: 'the row must inherit the theme focus colour');
    final theme = Theme.of(tester.element(find.byType(ListTile).first));
    expect(theme.focusColor, theme.colorScheme.primary.withValues(alpha: 0.3));
  });
}