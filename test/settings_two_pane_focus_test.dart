import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/settings_screen.dart';

/// D-pad focus flow on the TV two-pane Settings: focus lands on the selected
/// category, UP/DOWN moves inside a pane, and selecting a destination hands
/// focus to the settings so the next press acts on them.
void main() {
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

  /// True when the DEEPEST focused node's subtree contains [finder].
  ///
  /// `Focus.of(text)` is not a reliable probe here: a row owns more than one
  /// Focus in its subtree (the TvFocusWrap Focus plus inner ones), and the
  /// one `Focus.of` resolves can lag the leaf the app actually focused. So
  /// walk the focus manager down to the leaf and test that.
  bool leafFocusContains(WidgetTester tester, Finder finder) {
    FocusNode? leaf = tester.binding.focusManager.primaryFocus;
    if (leaf == null || !leaf.hasFocus) return false;
    var current = leaf;
    while (current.children.where((c) => c.hasFocus).isNotEmpty) {
      current = current.children.firstWhere((c) => c.hasFocus);
    }
    final leafContext = current.context;
    if (leafContext == null) return false;
    final isLeaf = find.byElementPredicate((e) => identical(e, leafContext));
    // Either direction: the leaf may wrap the finder (a row's Focus wraps its
    // text) or sit inside it (a NavigationDestination holds its own Focus).
    return find.ancestor(of: finder, matching: isLeaf).evaluate().isNotEmpty ||
        find
            .ancestor(of: find.byElementPredicate((e) => identical(e, leafContext)),
                      matching: finder)
            .evaluate()
            .isNotEmpty ||
        finder.evaluate().any((e) => identical(e, leafContext));
  }

  /// Pump the screen inside the app shell's shape: Settings in the body, the
  /// Library / Settings tabs below (where an escaped focus should land).
  Future<void> pumpTvShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: const SettingsScreen(),
          bottomNavigationBar: NavigationBar(
            destinations: const [
              NavigationDestination(icon: Icon(Icons.video_library), label: 'Library'),
              NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpTv(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(wrap(const SettingsScreen()));
    await tester.pumpAndSettle();
  }

  /// The rail entry that currently owns focus.
  ///
  /// Walks the focus manager down to the leaf focused node (primaryFocus may
  /// be an enclosing FocusScope, which "has focus" whenever anything inside
  /// does) and reports which rail label sits in that node's subtree. Checking
  /// `Focus.of(labelText)` is not enough: it returns the label's nearest
  /// Focus ANCESTOR, whose hasFocus can lag the leaf node the app focused.
  String? focusedRailLabel(WidgetTester tester) {
    FocusNode? leaf = tester.binding.focusManager.primaryFocus;
    if (leaf == null || !leaf.hasFocus) return null;
    while (true) {
      final next = leaf!.children.where((c) => c.hasFocus).toList();
      if (next.isEmpty) break;
      leaf = next.first;
    }
    final leafContext = leaf.context;
    if (leafContext == null) return null;
    for (final label in const [
      'Premium',
      'Support',
      'General',
      'Appearance',
      'Player',
      'Audio',
      'Subtitles',
      'Metadata',
      'SIMKL',
      'About',
      'Help',
    ]) {
      final finder = find.text(label);
      if (finder.evaluate().isEmpty) continue;
      final inside = find.ancestor(
        of: finder.first,
        matching: find.byElementPredicate((e) => identical(e, leafContext)),
      );
      if (inside.evaluate().isNotEmpty) return label;
    }
    return null;
  }

  testWidgets('the first rail destination holds focus on entry',
      (tester) async {
    await pumpTv(tester);
    expect(focusedRailLabel(tester), isNotNull,
        reason: 'no rail entry held focus - the first D-pad press would go '
            'nowhere useful');
  });

  testWidgets('DOWN moves focus to another rail destination', (tester) async {
    await pumpTv(tester);
    final first = focusedRailLabel(tester);
    expect(first, isNotNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    final second = focusedRailLabel(tester);
    expect(second, isNotNull);
    expect(second, isNot(first),
        reason: 'DOWN did not move focus within the rail');
  });

  testWidgets('selecting a destination moves focus into the right pane',
      (tester) async {
    await pumpTv(tester);

    final railRow = find.descendant(
      of: find.byType(ListTile),
      matching: find.text('Player'),
    );
    await tester.tap(railRow.first, warnIfMissed: false);
    await tester.pumpAndSettle();

    // Focus must no longer sit on the rail.
    expect(focusedRailLabel(tester), isNull,
        reason: 'focus stayed on the rail after selecting a destination');

    // The engine row is in the right pane and must be on screen.
    final engineRow = find.text(l10n(tester, (l) => l.settingsDefaultEngine));
    await tester.scrollUntilVisible(
      engineRow,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(engineRow, findsOneWidget);
  });

  testWidgets('LEFT from the right pane returns focus to the rail',
      (tester) async {
    await pumpTv(tester);

    final railRow = find.descendant(
      of: find.byType(ListTile),
      matching: find.text('Player'),
    );
    await tester.tap(railRow.first, warnIfMissed: false);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();

    // LEFT must land on the category the user is reading, not merely
    // somewhere on the rail (default traversal only knows geometry).
    expect(focusedRailLabel(tester), 'Player',
        reason: 'LEFT did not return focus to the selected rail entry');
  });

  testWidgets('selecting a destination focuses its first FOCUSABLE row',
      (tester) async {
    await pumpTv(tester);

    // Support opens with a plain (non-focusable) header, so the hand-off must
    // skip to its first real row rather than falling back to the rail.
    final railSupport = find.descendant(
      of: find.byType(ListView).first,
      matching: find.text('Support'),
    );
    await tester.scrollUntilVisible(
      railSupport,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(railSupport, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(focusedRailLabel(tester), isNull,
        reason: 'focus must not land on a rail row when the pane has rows');
    // And Support's first real row (the donations list) must hold focus.
    final firstSupportRow = find.text('Razorpay');
    expect(firstSupportRow, findsOneWidget);
    expect(leafFocusContains(tester, firstSupportRow), isTrue,
        reason: "Support's first row should hold focus");
  });

  testWidgets('DOWN past the last row escapes the pane, not back to the rail',
      (tester) async {
    // Mimic the app shell: Settings in the body, the Library/Settings tabs
    // below it. Landing there (instead of wrapping to the left rail) is the
    // behavior the D-pad should have at the end of a long category.
    await pumpTvShell(tester);

    await tester.tap(
      find.descendant(
          of: find.byType(ListView).first, matching: find.text('Player')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    // Walk focus down through the pane until it leaves the settings rows.
    for (var i = 0; i < 60; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      if (leafFocusContains(tester, find.byType(NavigationDestination))) break;
    }

    // Focus must be on the shell's bottom tabs, NOT back on the rail.
    expect(leafFocusContains(tester, find.byType(NavigationDestination)), isTrue,
        reason: 'DOWN at the bottom must hand focus to the bottom navigation');
    expect(focusedRailLabel(tester), isNull,
        reason: 'DOWN at the bottom wrapped focus back to the rail');
  });

  testWidgets('the escape lands on the tab below the pane it came from',
      (tester) async {
    await pumpTvShell(tester);

    // Left rail: DOWN past its end -> the Library tab (index 0).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      if (leafFocusContains(tester, find.byType(NavigationDestination))) break;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(leafFocusContains(tester, find.text('Library')), isTrue,
        reason: 'the rail escape must land on the Library tab');
    expect(leafFocusContains(tester, find.text('Settings')), isFalse);

    // Right pane: DOWN past its end -> the Settings tab (index 1).
    await tester.tap(
      find.descendant(
          of: find.byType(ListView).first, matching: find.text('Player')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 60; i++) {
      if (leafFocusContains(tester, find.text('Settings'))) break;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(leafFocusContains(tester, find.text('Settings')), isTrue,
        reason: 'the pane escape must land on the Settings tab');
  });

  testWidgets('the touch-only swipe row is absent on TV, present on phone',
      (tester) async {
    await pumpTv(tester);
    expect(find.text(l10n(tester, (l) => l.settingsSwipeGestures)),
        findsNothing);

    // Phone width: the accordion path renders it.
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(wrap(const SettingsScreen()));
    await tester.pumpAndSettle();
    // At 130dp wide the accordion is long - scroll the Player header into
    // view before tapping it (find.text only matches built rows).
    final playerHeader = find.text(l10n(tester, (l) => l.settingsPlayer));
    await tester.scrollUntilVisible(
      playerHeader,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(playerHeader);
    await tester.pumpAndSettle();
    final swipeRow = find.text(l10n(tester, (l) => l.settingsSwipeGestures));
    await tester.scrollUntilVisible(
      swipeRow,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(swipeRow, findsOneWidget);
  });
}