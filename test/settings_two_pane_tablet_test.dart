import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/services/entitlements.dart';
import 'package:dream_player/screens/paywall_sheet.dart';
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
    return pick(
      AppLocalizations.of(tester.element(find.byType(SettingsScreen))),
    );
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
    testWidgets('760dp is the line: below it narrow, at it wide', (
      tester,
    ) async {
      final results = <String, bool>{};
      for (final (name, width, height, dpr) in const [
        ('800dp tablet portrait', 800.0, 1280.0, 2.0),
        ('523dp phone portrait', 523.0, 1135.0, 2.75),
        ('759dp just under', 759.0, 1000.0, 2.0),
        ('760dp exactly', 760.0, 1000.0, 2.0),
        ('160dp split view sliver', 160.0, 1366.0, 2.0),
      ]) {
        await atSize(
          tester,
          width,
          height,
          dpr: dpr,
          body: () async {
            var wide = false;
            await tester.pumpWidget(
              Builder(
                builder: (c) {
                  wide = isWideScreen(c);
                  return const SizedBox();
                },
              ),
            );
            await tester.pumpAndSettle();
            results[name] = wide;
          },
        );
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
      await atSize(
        tester,
        800,
        1280,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );
      expect(
        isTwoPane(tester),
        isTrue,
        reason: 'an 800dp-wide window must list categories without expanding',
      );
    });

    testWidgets('an iPad in portrait gets the two-pane', (tester) async {
      // iPad Pro 11 portrait: 834x1194dp.
      await atSize(
        tester,
        834,
        1194,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );
      expect(isTwoPane(tester), isTrue);
    });

    testWidgets('a narrow window keeps the accordion', (tester) async {
      // iPad Split View 1/3: ~320dp.
      await atSize(
        tester,
        320,
        1366,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );
      expect(
        find.byType(ExpansionTile),
        findsWidgets,
        reason: 'a 320dp window is the phone accordion',
      );
      // A row that only exists INSIDE the Audio section must not be on screen -
      // the accordion hides it until the section is expanded. (The section
      // header itself is an ExpansionTile, so its title is expected here.)
      expect(
        find.text(l10n(tester, (l) => l.settingsAudioDownmix)),
        findsNothing,
        reason: 'no category rail on a narrow window',
      );
    });

    testWidgets('a phone in portrait keeps the accordion', (tester) async {
      await atSize(
        tester,
        393,
        866,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );
      expect(find.byType(ExpansionTile), findsWidgets);
    });

    testWidgets('a phone in LANDSCAPE gets the two-pane', (tester) async {
      // 873x393dp - the case the user asked for explicitly.
      await atSize(
        tester,
        873,
        393,
        dpr: 2.75,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );
      expect(isTwoPane(tester), isTrue);
      // The short side is only 393dp, so the whole screen must still lay out
      // without an overflow (the rail and the pane each scroll).
      expect(tester.takeException(), isNull);
    });

    testWidgets('rotating re-evaluates with no listener', (tester) async {
      await atSize(
        tester,
        800,
        1280,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
          expect(isTwoPane(tester), isTrue);

          // Same widget, rotated to a phone-portrait-sized window.
          tester.view.physicalSize = const Size(393 * 2, 866 * 2);
          tester.view.devicePixelRatio = 2.0;
          await tester.pumpAndSettle();
          expect(find.byType(ExpansionTile), findsWidgets);
          expect(isTwoPane(tester), isFalse);
        },
      );
    });
  });

  group('a wide tablet keeps touch behaviour, not TV chrome', () {
    testWidgets('the option choosers stay radio groups', (tester) async {
      await atSize(
        tester,
        800,
        1280,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );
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
      await atSize(
        tester,
        800,
        1280,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );
      await tapRail(tester, 'Player');
      final row = find.text(l10n(tester, (l) => l.settingsKeepScreenOn));
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        row,
        findsOneWidget,
        reason: 'a tablet sleeps like a phone, so the row stays',
      );
    });

    testWidgets('no TV overscan inset on a tablet', (tester) async {
      await atSize(
        tester,
        800,
        1280,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );
      // TvOverscan passes its child through unchanged off TV, so the settings
      // content starts at the screen edge rather than 36px in.
      final rail = find.byType(Scrollable).first;
      expect(tester.getTopLeft(rail).dx, lessThan(36));
    });
  });

  group('the accordion keeps its expansion across the paywall toggle', () {
    // User report 2026-12-11: in portrait, expanding General and toggling
    // "simulate free user" inside it RETRACTED General, and toggling again
    // DROPPED Player open. The paywall rows are conditional on
    // effectivePaywallEnabled, so inserting/removing them at the top of the
    // list shifted the unkeyed ExpansionTile State objects by index - each
    // tile inherited the expansion state of whatever had sat at its slot.
    setUp(() async {
      await Entitlements.instance.setDebugFreeUser(false);
    });
    tearDown(() async {
      await Entitlements.instance.setDebugFreeUser(false);
    });

    /// Brings a debug switch (the rows sit at the bottom of General's long
    /// children list) into view and taps it.
    ///
    /// A manual drag loop rather than `scrollUntilVisible`: an ExpansionTile
    /// builds its children eagerly, so `ensureVisible` is asked to act on a
    /// row the outer lazy ListView has not laid out yet, which throws. Drag
    /// until the row is actually hit-testable, then tap.
    bool rowInViewport(WidgetTester tester, Finder finder) {
      if (finder.evaluate().isEmpty) return false;
      final viewportHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      try {
        final y = tester.getCenter(finder).dy;
        return y > 0 && y < viewportHeight;
      } catch (_) {
        // Not laid out yet (the lazy list has not reached the row).
        return false;
      }
    }

    Future<void> tapSwitch(WidgetTester tester, String label) async {
      final finder = find.text(label);
      for (var i = 0; i < 60 && !rowInViewport(tester, finder); i++) {
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -250),
        );
        await tester.pump();
      }
      await tester.tap(finder, warnIfMissed: false);
      await tester.pumpAndSettle();
    }

    testWidgets('General stays open and Player stays closed across toggles', (
      tester,
    ) async {
      await atSize(
        tester,
        393,
        866,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();

          // Expand General: a row that only exists inside it appears.
          await tester.tap(find.text('General'), warnIfMissed: false);
          await tester.pumpAndSettle();
          expect(find.text('Debug: simulate free user'), findsOneWidget);
          expect(
            find.text(l10n(tester, (l) => l.settingsSwipeGestures)),
            findsNothing,
            reason: 'Player is still collapsed',
          );

          // Toggle the paywall ON: the Premium row appears at the top of the
          // list (and Restore at the bottom) - General must stay expanded and
          // Player must stay collapsed.
          await tapSwitch(tester, 'Debug: simulate free user');
          // The settings screen rebuilds through a fresh pump (in the app the
          // per-frame cache-size refresh drives the same rebuild).
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
          const freeUser = 'Debug: simulate free user';
          await tester.pump();
          await tester.pumpAndSettle();
          expect(
            find.text(freeUser),
            findsOneWidget,
            reason: 'General stayed expanded - only visible when open',
          );
          expect(
            find.text(l10n(tester, (l) => l.settingsSwipeGestures)),
            findsNothing,
            reason: 'Player did NOT open',
          );
          // Back to the top: the Premium row leads the list now.
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, 4000),
          );
          await tester.pumpAndSettle();
          expect(find.text('DreamPlayer Premium'), findsOneWidget);

          // Toggle OFF again: same invariants, both ways round.
          await tapSwitch(tester, freeUser);
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
          await tester.pump();
          await tester.pumpAndSettle();
          expect(
            find.text(freeUser),
            findsOneWidget,
            reason: 'General stayed expanded after the paywall rows went away',
          );
          expect(
            find.text(l10n(tester, (l) => l.settingsSwipeGestures)),
            findsNothing,
            reason: 'Player did NOT open',
          );
          expect(find.text('DreamPlayer Premium'), findsNothing);
        },
      );
    });

    testWidgets('a fresh trial after the expired toggle reads 168h left', (
      tester,
    ) async {
      await atSize(
        tester,
        393,
        866,
        body: () async {
          await Entitlements.instance.setDebugFreeUser(true);
          await Entitlements.instance.startTrial();
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();

          await tester.tap(find.text('General'), warnIfMissed: false);
          await tester.pumpAndSettle();

          // ON: the trial is simulated expired, so no countdown is shown.
          await tapSwitch(tester, 'Debug: simulate trial expired');
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
          expect(find.textContaining('ON - trial expired'), findsOneWidget);

          // OFF: a FRESH 7-day trial from now - and the subtitle must say so
          // ("167h left" is what a fresh trial reads as when inHours
          // truncates, which made the reset look like it did nothing).
          await tapSwitch(tester, 'Debug: simulate trial expired');
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
          expect(
            find.textContaining('OFF - 7-day trial active, 168h left'),
            findsOneWidget,
          );
          await Entitlements.instance.setDebugFreeUser(false);
        },
      );
    });
  });

  group('Restore Purchases lives inside Premium', () {
    // User request 2026-12-12: on iOS the Restore Purchases button should be
    // inside Premium, not its own rail destination. Premium renders at the top
    // of the accordion (phone/tablet) and as a single rail destination
    // (two-pane/TV), and Restore Purchases is one of Premium's rows - so both
    // layouts agree: Premium contains Restore Purchases.
    //
    // The paywall is effective in a test build on Android only through the
    // debug free-user override, which is what makes Premium exist.
    setUp(() async {
      await Entitlements.instance.setDebugFreeUser(true);
    });
    tearDown(() async {
      await Entitlements.instance.setDebugFreeUser(false);
    });

    /// Opens Restore Purchases and proves the recovery sheet stays available
    /// even for an already-entitled customer. The sheet ticks a countdown every
    /// second, so pump explicit frames rather than waiting for a settle.
    Future<void> tapRestoreAndCheckSheet(WidgetTester tester) async {
      await tester.tap(find.text('Restore Purchases'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final sheet = tester.widget<PaywallSheet>(find.byType(PaywallSheet));
      expect(
        sheet.closeOnEntitlement,
        isFalse,
        reason: 'Restore must open the recovery sheet, not an auto-closing one',
      );
      Navigator.of(tester.element(find.byType(PaywallSheet))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(PaywallSheet), findsNothing);
    }

    testWidgets('in the accordion Restore Purchases opens from Premium', (
      tester,
    ) async {
      await atSize(
        tester,
        393,
        866,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );

      // Premium is not an ExpansionTile: its Premium and Restore rows are
      // spread directly into the top of the settings list.
      expect(find.text('DreamPlayer Premium'), findsOneWidget);
      expect(find.text('Restore Purchases'), findsOneWidget);
      await tapRestoreAndCheckSheet(tester);
    });

    testWidgets('in the two-pane Premium pane shows Restore Purchases', (
      tester,
    ) async {
      await atSize(
        tester,
        800,
        1280,
        body: () async {
          await tester.pumpWidget(wrap(const SettingsScreen()));
          await tester.pumpAndSettle();
        },
      );

      // Restore Purchases is NOT a rail destination - the rail only has
      // Premium as its paywall-related destination.
      await tester.scrollUntilVisible(
        find.text('Premium'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Restore Purchases'), findsNothing);

      // Tap Premium rail destination to open its pane.
      await tester.tap(find.text('Premium'));
      await tester.pumpAndSettle();

      // Restore Purchases is inside Premium's pane and its action works.
      expect(find.text('Restore Purchases'), findsOneWidget);
      await tapRestoreAndCheckSheet(tester);
    });
  });
}
