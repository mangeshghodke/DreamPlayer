import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/settings_screen.dart';

/// TV chooser dialogs must select on ACTIVATION (tap / OK), never on focus
/// move.
///
/// `RadioListTile` inside a `RadioGroup` selects as the D-pad moves focus
/// (radio-group keyboard semantics), so on TV every arrow press changed the
/// setting and closed the dialog - the user could not browse the options.
/// The chooser rows are therefore TvTile rows on TV and stay a RadioGroup on
/// touch, where a tap IS the selection.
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

  Future<void> pumpPhone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(wrap(const SettingsScreen()));
    await tester.pumpAndSettle();
  }

  /// Opens the Player category and taps the engine row.
  Future<void> openEngineChooser(WidgetTester tester) async {
    final rail = find.text(l10n(tester, (l) => l.settingsPlayer));
    await tester.tap(rail, warnIfMissed: false);
    await tester.pumpAndSettle();
    final engineRow = find.text(l10n(tester, (l) => l.settingsDefaultEngine));
    await tester.scrollUntilVisible(
      engineRow,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(engineRow, warnIfMissed: false);
    await tester.pumpAndSettle();
  }

  testWidgets('TV: moving focus between options never selects or closes',
      (tester) async {
    await pumpTv(tester);
    await openEngineChooser(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    // Tab moves focus INTO the option group (RadioGroup's documented
    // behavior), exactly like the first arrow press on a real TV remote.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    // Browse around the options - the remote must not pick anything.
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();

    expect(find.byType(AlertDialog), findsOneWidget,
        reason: 'an arrow press inside the chooser must never select/close');
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV: OK activates the focused option and closes the dialog',
      (tester) async {
    await pumpTv(tester);
    await openEngineChooser(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    // Walk the options (no selection yet - the first test pins that), then
    // activate with the remote's OK key.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    // The focused option got selected: the dialog closed and the row behind
    // it now shows a new engine label (the store default is `ask`).
    expect(find.byType(AlertDialog), findsNothing);
    final engineRow = find.text(l10n(tester, (l) => l.settingsDefaultEngine));
    expect(engineRow, findsOneWidget);
  });

  testWidgets('phone: tapping an option selects it (touch path unchanged)',
      (tester) async {
    await pumpPhone(tester);
    await openEngineChooser(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    final mpvRow = find.text(l10n(tester, (l) => l.settingsEngineMpvDesc));
    await tester.scrollUntilVisible(
      mpvRow,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(mpvRow, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}