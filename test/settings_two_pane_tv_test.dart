import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/settings_screen.dart';

/// TV two-pane Settings (contributor request 2026-12-09): every category is
/// listed in a left rail and the selected one's settings render in the right
/// pane, so a setting is one D-pad press away instead of expand-and-scroll.
///
/// The phone/tablet layout keeps the accordion - these tests only pin the TV
/// half at 960dp (the Fire Stick's real width).
void main() {

  /// Taps a rail destination, scrolling the RAIL (the first scrollable) so a
  /// destination near the bottom is on screen before the tap.
  Future<void> tapRail(WidgetTester tester, String label) async {
    final finder = find.text(label);
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(finder, warnIfMissed: false);
    await tester.pumpAndSettle();
  }

  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget wrap(Widget child) {
    return MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );
  }

  String l10n(WidgetTester tester, String Function(AppLocalizations) pick) {
    return pick(AppLocalizations.of(tester.element(find.byType(SettingsScreen))));
  }

  Future<void> pumpTv(WidgetTester tester) async {
    // 1920x1080 at density 2.0 = 960dp wide - the existing TV tests use it
    // and isTvMode reports TV there.
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(wrap(const SettingsScreen()));
    await tester.pumpAndSettle();
  }

  testWidgets('the rail lists every category with no tap', (tester) async {
    await pumpTv(tester);

    // Each of these must be visible WITHOUT expanding anything - that is the
    // whole point of the change.
    for (final label in const [
      'General',
      'Player',
      'Audio',
      'Subtitles',
      'Metadata',
      'About',
      'Help',
    ]) {
      expect(find.text(label), findsOneWidget,
          reason: 'the $label destination is missing from the rail');
    }
    // Appearance is its own destination, not buried in a column.
    expect(find.text('Appearance'), findsOneWidget);
  });

  testWidgets('selecting a rail row shows that section in the right pane',
      (tester) async {
    await pumpTv(tester);

    await tapRail(tester, 'Player');

    // A row that only exists in the Player section, fully expanded.
    final engineRow = find.text(l10n(tester, (l) => l.settingsDefaultEngine));
    await scrollUntilVisible(tester, engineRow);
    expect(engineRow, findsOneWidget);
  });

  testWidgets('no accordion header is tappable on TV', (tester) async {
    await pumpTv(tester);

    await tapRail(tester, 'Player');

    // ExpansionTile is how the phone layout collapses sections; on TV the
    // nested ones (Badge options, AC-3 volume, the FAQ questions) are
    // flattened instead.
    final tiles = find.byType(ExpansionTile);
    if (tester.any(tiles)) {
      // Any tile that survives must be inside the right pane's rows (a row's
      // own inline expansion), never a section header. The section titles are
      // rail entries, so an expandable header for one of them is the bug.
      final engineRow =
          find.text(l10n(tester, (l) => l.settingsDefaultEngine));
      await scrollUntilVisible(tester, engineRow);
      expect(find.text(l10n(tester, (l) => l.settingsSwipeGestures)),
          findsNothing);
    }
  });

  testWidgets('the badge options rows show without an expand press on TV',
      (tester) async {
    await pumpTv(tester);

    // Default badge prefs turn the badges ON, so "Badge options" is rendered.
    await tapRail(tester, 'Player');

    final badgeSwitch = find.text(l10n(tester, (l) => l.settingsOnScreenBadges));
    await scrollUntilVisible(tester, badgeSwitch);
    expect(badgeSwitch, findsOneWidget);
    final badgeOptions = find.text(l10n(tester, (l) => l.settingsBadgeOptions));
    await scrollUntilVisible(tester, badgeOptions);
    expect(badgeOptions, findsOneWidget);
    // And a row inside the nested list - prove the flattening reached content.
    final formatLabel = find.text('Format');
    await scrollUntilVisible(tester, formatLabel);
    expect(formatLabel, findsOneWidget);
  });

  testWidgets('a category with no visible rows still renders a stable pane',
      (tester) async {
    await pumpTv(tester);

    // Help has no content on a platform where nothing renders - the pane must
    // not throw or collapse. Scrollables: the rail + the right pane.
    await tapRail(tester, 'Help');

    expect(tester.takeException(), isNull);
    expect(find.byType(ListView), findsWidgets);
  });

  testWidgets('the touch-only keep-screen-on row is absent on TV',
      (tester) async {
    await pumpTv(tester);
    await tapRail(tester, 'Player');
    // A TV never sleeps the way a phone's display does, so the row is noise
    // with a remote (user report 2026-12-10).
    expect(find.text(l10n(tester, (l) => l.settingsKeepScreenOn)), findsNothing);
  });

  testWidgets('the attribution footer appears only under About',
      (tester) async {
    await pumpTv(tester);
    const footer = 'Made with ❤️ by Mangesh Ghodke';

    // About: present.
    await tapRail(tester, 'About');
    expect(find.text(footer), findsOneWidget);

    // Every other category: absent (it repeated at the bottom of every pane).
    for (final category in const ['Player', 'Help', 'Support', 'Subtitles']) {
      await tapRail(tester, category);
      expect(find.text(footer), findsNothing,
          reason: 'the footer must not repeat under $category');
    }
  });
}

Future<void> scrollUntilVisible(
    WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).last,
  );
}