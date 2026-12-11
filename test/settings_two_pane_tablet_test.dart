import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/settings_screen.dart';
import 'package:dream_player/utils/tv_helper.dart';
import 'package:dream_player/widgets/tv_tile.dart';

/// Two-pane Settings on any wide window (user request 2026-12-11).
///
/// The layout gate is WIDTH, not device type: 760dp is the app's single
/// wide-screen line (the home grid steps from 2 to 4 columns there), so a
/// phone in landscape gets the two-pane, an iPad's Split View half keeps the
/// accordion, and rotation switches between them with no listener.
///
/// Every case below is at a NON-TV width - `isTvMode` stays false (the width
/// heuristic needs 960dp and the native check is not initialised in a test),
/// so only the new gate fires. The TV layout itself is pinned separately in
/// `settings_two_pane_tv_test.dart`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  /// Runs [body] with the window at [width]x[height] LOGICAL pixels (dp).
  Future<void> atSize(
    WidgetTester tester,
    double width,
    double height, {
    double dpr = 2.0,
    required Future<void> Function() body,
  }) async {
    tester.view.physicalSize = Size(width * dpr, height * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await body();
  }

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

  /// Opens a rail destination, scrolling the RAIL (the first scrollable) so a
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

  /// True when the settings body is the two-pane layout: a category label is
  /// already on screen with nothing expanded.
  bool isTwoPane(WidgetTester tester) =>
      find.text('Audio').evaluate().isNotEmpty &&
      find.byType(ExpansionTile).evaluate().isEmpty;

  group('isWideScreen - the width predicate', () {
    testWidgets('760dp is the line: below it narrow, at it wide', (tester) async {
      final results = <String, bool>{};
      for (final (name, width, height, dpr) in const [
        ('800dp tablet portrait', 800.0, 1280.0, 2.0),
        ('523dp phone portrait', 523.0, 1135.0, 2.75),
        ('759dp just under', 759.0, 1000.0, 2.0),
        ('760dp exactly', 760.0, 1000.0, 2.0),
        ('160dp split view sliver', 160.0, 1366.0, 2.0),
      ]) {
        await atSize(tester, width, height, dpr: dpr, body: () async {
          var wide = false;
          await tester.pumpWidget(Builder(builder: (c) {
            wide = isWideScreen(c);
            return const SizedBox();
          }));
          await tester.pumpAndSettle();
          results[name] = wide;
        });
      }
      expect(results['800dp tablet portrait'], isTrue);
      expect(results['523dp phone portrait'], isFalse);
      expect(results['759dp just under'], isFalse);
      expect(results['760dp exactly'], isTrue);
      expect(results['160dp split view sliver'], isFalse);
    });
  });

  group('the layout follows the width', () {
    testWidgets('a tablet in portrait gets the two-pane', (tester) async {
      await atSize(tester, 800, 1280, body: () async {
        await tester.pumpWidget(wrap(const SettingsScreen()));
        await tester.pumpAndSettle();
      });
      expect(isTwoPane(tester), isTrue,
          reason: 'an 800dp-wide window must list categories without expanding');
    });

    testWidgets('an iPad in portrait gets the two-pane', (tester) async {
      // iPad Pro 11 portrait: 834x1194dp.
      await atSize(tester, 834, 1194, body: () async {
        await tester.pumpWidget(wrap(const SettingsScreen()));
        await tester.pumpAndSettle();
      });
      expect(isTwoPane(tester), isTrue);
    });

    testWidgets('a narrow window keeps the accordion', (tester) async {
      // iPad Split View 1/3: ~320dp.
      await atSize(tester, 320, 1366, body: () async {
        await tester.pumpWidget(wrap(const SettingsScreen()));
        await tester.pumpAndSettle();
      });
      expect(find.byType(ExpansionTile), findsWidgets,
          reason: 'a 320dp window is the phone accordion');
      // A row that only exists INSIDE the Audio section must not be on screen -
      // the accordion hides it until the section is expanded. (The section
      // header itself is an ExpansionTile, so its title is expected here.)
      expect(find.text(l10n(tester, (l) => l.settingsAudioDownmix)),
          findsNothing,
          reason: 'no category rail on a narrow window');
    });

    testWidgets('a phone in portrait keeps the accordion', (tester) async {
      await atSize(tester, 393, 866, body: () async {
        await tester.pumpWidget(wrap(const SettingsScreen()));
        await tester.pumpAndSettle();
      });
      expect(find.byType(ExpansionTile), findsWidgets);
    });

    testWidgets('a phone in LANDSCAPE gets the two-pane', (tester) async {
      // 873x393dp - the case the user asked for explicitly.
      await atSize(tester, 873, 393, dpr: 2.75, body: () async {
        await tester.pumpWidget(wrap(const SettingsScreen()));
        await tester.pumpAndSettle();
      });
      expect(isTwoPane(tester), isTrue);
      // The short side is only 393dp, so the whole screen must still lay out
      // without an overflow (the rail and the pane each scroll).
      expect(tester.takeException(), isNull);
    });

    testWidgets('rotating re-evaluates with no listener', (tester) async {
      await atSize(tester, 800, 1280, body: () async {
        await tester.pumpWidget(wrap(const SettingsScreen()));
        await tester.pumpAndSettle();
        expect(isTwoPane(tester), isTrue);

        // Same widget, rotated to a phone-portrait-sized window.
        tester.view.physicalSize = const Size(393 * 2, 866 * 2);
        tester.view.devicePixelRatio = 2.0;
        await tester.pumpAndSettle();
        expect(find.byType(ExpansionTile), findsWidgets);
        expect(isTwoPane(tester), isFalse);
      });
    });
  });

  group('a wide tablet keeps touch behaviour, not TV chrome', () {
    testWidgets('the option choosers stay radio groups', (tester) async {
      await atSize(tester, 800, 1280, body: () async {
        await tester.pumpWidget(wrap(const SettingsScreen()));
        await tester.pumpAndSettle();
      });
      await tapRail(tester, 'Player');
      // Open the default-engine chooser (a row that opens a modal sheet).
      final engineRow = find.text(l10n(tester, (l) => l.settingsDefaultEngine));
      await tester.scrollUntilVisible(
        engineRow,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(engineRow, warnIfMissed: false);
      await tester.pumpAndSettle();
      // RadioGroup on touch - the TV path uses the TvFocusWrap rows instead.
      // (`find.byType(RadioListTile)` misses: the chooser builds
      // RadioListTile<DefaultEngine>, which does not match the dynamic type a
      // plain byType finder looks for.)
      expect(find.byWidgetPredicate((w) => w is RadioListTile), findsWidgets);
      expect(find.byType(TvFocusWrap), findsNothing);
    });

    testWidgets('"keep screen on" is offered on a tablet', (tester) async {
      await atSize(tester, 800, 1280, body: () async {
        await tester.pumpWidget(wrap(const SettingsScreen()));
        await tester.pumpAndSettle();
      });
      await tapRail(tester, 'Player');
      final row = find.text(l10n(tester, (l) => l.settingsKeepScreenOn));
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(row, findsOneWidget,
          reason: 'a tablet sleeps like a phone, so the row stays');
    });

    testWidgets('no TV overscan inset on a tablet', (tester) async {
      await atSize(tester, 800, 1280, body: () async {
        await tester.pumpWidget(wrap(const SettingsScreen()));
        await tester.pumpAndSettle();
      });
      // TvOverscan passes its child through unchanged off TV, so the settings
      // content starts at the screen edge rather than 36px in.
      final rail = find.byType(Scrollable).first;
      expect(tester.getTopLeft(rail).dx, lessThan(36));
    });
  });
}