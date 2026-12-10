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

    // LEFT must land somewhere on the rail (directional traversal picks the
    // geometrically nearest row, which is not necessarily the selected one).
    expect(focusedRailLabel(tester), isNotNull,
        reason: 'LEFT did not return focus to the rail');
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