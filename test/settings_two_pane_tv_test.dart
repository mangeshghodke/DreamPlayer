import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/services/entitlements.dart';
import 'package:dream_player/screens/settings_screen.dart';
import 'package:dream_player/widgets/tv_tile.dart';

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
    return pick(
      AppLocalizations.of(tester.element(find.byType(SettingsScreen))),
    );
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
      expect(
        find.text(label),
        findsOneWidget,
        reason: 'the $label destination is missing from the rail',
      );
    }
    // Appearance is its own destination, not buried in a column.
    expect(find.text('Appearance'), findsOneWidget);
  });

  testWidgets('selecting a rail row shows that section in the right pane', (
    tester,
  ) async {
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
      final engineRow = find.text(l10n(tester, (l) => l.settingsDefaultEngine));
      await scrollUntilVisible(tester, engineRow);
      expect(
        find.text(l10n(tester, (l) => l.settingsSwipeGestures)),
        findsNothing,
      );
    }
  });

  testWidgets('the badge options rows show without an expand press on TV', (
    tester,
  ) async {
    await pumpTv(tester);

    // Default badge prefs turn the badges ON, so "Badge options" is rendered.
    await tapRail(tester, 'Player');

    final badgeSwitch = find.text(
      l10n(tester, (l) => l.settingsOnScreenBadges),
    );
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

  testWidgets('a category with no visible rows still renders a stable pane', (
    tester,
  ) async {
    await pumpTv(tester);

    // Help has no content on a platform where nothing renders - the pane must
    // not throw or collapse. Scrollables: the rail + the right pane.
    await tapRail(tester, 'Help');

    expect(tester.takeException(), isNull);
    expect(find.byType(ListView), findsWidgets);
  });

  testWidgets('the touch-only keep-screen-on row is absent on TV', (
    tester,
  ) async {
    await pumpTv(tester);
    await tapRail(tester, 'Player');
    // A TV never sleeps the way a phone's display does, so the row is noise
    // with a remote (user report 2026-12-10).
    expect(
      find.text(l10n(tester, (l) => l.settingsKeepScreenOn)),
      findsNothing,
    );
  });

  testWidgets('the attribution footer appears only under About', (
    tester,
  ) async {
    await pumpTv(tester);
    const footer = 'Made with ❤️ by Mangesh Ghodke';

    // About: present.
    await tapRail(tester, 'About');
    expect(find.text(footer), findsOneWidget);

    // Every other category: absent (it repeated at the bottom of every pane).
    for (final category in const ['Player', 'Help', 'Support', 'Subtitles']) {
      await tapRail(tester, category);
      expect(
        find.text(footer),
        findsNothing,
        reason: 'the footer must not repeat under $category',
      );
    }
  });

  group('the premium subscription state is in the Premium pane', () {
    // The Premium rail row no longer carries the badge (user request
    // 2026-12-12: remove the pill from the rail since the pane already shows
    // it). Instead the Premium pane - reached by tapping the Premium rail
    // destination - renders the state as the green pill beside its Unlock
    // button, exactly like the accordion's Premium section.
    //
    // The paywall is effective in a test build on Android only when the debug
    // "simulate free user" override lights it, so that state is what makes the
    // Premium pane render its state.
    setUp(() async {
      await Entitlements.instance.setDebugFreeUser(true);
    });
    tearDown(() async {
      await Entitlements.instance.setDebugFreeUser(false);
    });

    Future<void> selectPremium(WidgetTester tester) async {
      await tapRail(tester, 'Premium');
      // Give the pane a frame to render its rows.
      await tester.pumpAndSettle();
    }

    /// Asserts the real pill decoration and text style, not just its label.
    void expectGreenPill(WidgetTester tester, String label) {
      final containers = find
          .ancestor(
            of: find.text(label),
            matching: find.byType(Container),
          )
          .evaluate()
          .map((element) => element.widget as Container)
          .where((container) {
        final decoration = container.decoration;
        return decoration is BoxDecoration &&
            decoration.borderRadius == BorderRadius.circular(10);
      }).toList();
      expect(containers, hasLength(1));
      final pill = containers.single;
      expect(
        pill.padding,
        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      );
      final decoration = pill.decoration! as BoxDecoration;
      expect(decoration.color, Colors.greenAccent.withValues(alpha: 0.16));
      final text = tester.widget<Text>(find.text(label));
      expect(text.style?.color, Colors.greenAccent);
      expect(text.style?.fontSize, 11);
      expect(text.style?.fontWeight, FontWeight.w700);
    }

    testWidgets('a free user sees Unlock in the Premium pane', (tester) async {
      await pumpTv(tester);
      await selectPremium(tester);
      expect(find.text('Unlock'), findsOneWidget);
    });

    testWidgets('a trial user sees Trial in the Premium pane', (
      tester,
    ) async {
      await pumpTv(tester);
      await selectPremium(tester);
      expect(find.text('Unlock'), findsOneWidget);

      // Running the trial flips the pane label without a reopen.
      await Entitlements.instance.startTrial();
      await tester.pumpAndSettle();
      expect(find.text('Trial'), findsOneWidget);
      expectGreenPill(tester, 'Trial');
      expect(find.text('Unlock'), findsOneWidget);

      // Expiring the trial drops back to Unlock: on Android the platform
      // default is "free", so there is no entitled state to land in.
      await Entitlements.instance.setDebugTrialExpired(true);
      await tester.pumpAndSettle();
      expect(find.text('Trial'), findsNothing);
      expect(find.text('Unlock'), findsOneWidget);
    });

    testWidgets('a paying user sees Active as a green pill, with no Unlock', (
      tester,
    ) async {
      // The group's debug override forces a free user, so clear it. With the
      // signed build's PAYWALL_ENABLED define the Premium destination remains
      // visible and Android's always-advanced rule supplies the paying state.
      await Entitlements.instance.setDebugFreeUser(false);
      await pumpTv(tester);
      await selectPremium(tester);
      expect(find.text('Active'), findsOneWidget);
      expectGreenPill(tester, 'Active');
      expect(find.text('Unlock'), findsNothing);
    }, skip: !paywallEnabled);

    testWidgets('the state does not leak onto the Premium rail row', (
      tester,
    ) async {
      await pumpTv(tester);
      await selectPremium(tester);
      // The rail's Premium tile shows just its label and icon - the pill is
      // in the pane, not on the row. Inspect the actual tile's trailing.
      final railRow = tester.widget<TvTile>(
        find.byWidgetPredicate(
          (widget) =>
              widget is TvTile &&
              widget.title is Text &&
              (widget.title! as Text).data == 'Premium',
        ),
      );
      expect(
        railRow.trailing,
        isNull,
        reason: 'Premium rail row must not repeat the pane badge',
      );
    });

    testWidgets('the premium pane state is not on other rail rows', (
      tester,
    ) async {
      await pumpTv(tester);
      await selectPremium(tester);
      // Selecting Premium does not put "Unlock" on General, Player, etc.
      await tapRail(tester, 'Player');
      await tester.pumpAndSettle();
      expect(
        find.text('Unlock'),
        findsNothing,
        reason: 'Unlock belongs to the Premium pane, not the rail',
      );
    });
  });
}

Future<void> scrollUntilVisible(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).last,
  );
}
