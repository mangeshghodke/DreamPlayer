// The in-app browser screen's layout: the tab strip, the toolbar, and the ONE
// mounted web view.
//
// Two things this file exists to pin, because both are invisible in code
// review and expensive on a device:
//
//   1. EVERY window shape keeps the strip and the toolbar on screen. The
//      shapes are the ones this app is actually asked to survive: a phone in
//      portrait, a phone in landscape (873x393), the folded-cover window
//      (852x393), and a 2.0x text scale. A Strip/Toolbar/View Column that
//      looks fine at 393x866 throws a RenderFlex overflow on the short ones.
//   2. N tabs mount ONE BrowserView. Only the selected tab mounts a web view
//      (see lib/models/browser_tab.dart), and the view is keyed by the tab's
//      viewId - without that key Flutter would match the BrowserView by
//      position and just swap the controller, never recreating the platform
//      view. The tab-switch test pins the viewId under a remount.
//
// The viewport trap this repo has hit repeatedly: flutter_test's default
// window is 800x600, ABOVE the 760dp wide-screen line, so a test that forgets
// setPhoneViewport silently tests the tablet/TV shape. Every phone-shape test
// here sets it explicitly and says which shape it pinned.
//
// The native web view never exists in a widget test (no platform view is
// created without a device), which is fine: the screen's contract with it is
// the BrowserController channel, and the tabs/strip/toolbar are plain Flutter.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/browser_screen.dart';
import 'package:dream_player/theme/app_theme.dart';
import 'package:dream_player/widgets/browser_view.dart';
import 'package:dream_player/widgets/tv_text_field.dart';

import 'test_helper.dart';

/// Pushes the browser screen from a placeholder route, so a route pop
/// (closing the last tab) lands somewhere assertable.
Future<void> _openBrowser(WidgetTester tester) async {
  await tester.tap(find.text('open-browser'));
  await tester.pumpAndSettle();
}

Widget _app() {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: AppTheme.dark(),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: ElevatedButton(
            key: const ValueKey('open-browser'),
            onPressed: () => Navigator.of(context).push(
              BrowserScreen.route(initialUrl: 'https://example.com/'),
            ),
            child: const Text('open-browser'),
          ),
        ),
      ),
    ),
  );
}

/// The window's logical size, so "inside the window" assertions read the same
/// way at any devicePixelRatio.
Size _logicalSize(WidgetTester tester) =>
    tester.view.physicalSize / tester.view.devicePixelRatio;

/// Sets an exact logical window shape and restores it afterwards.
void _setLogicalViewport(WidgetTester tester, Size logical, {double dpr = 1.0}) {
  tester.view.physicalSize = Size(logical.width * dpr, logical.height * dpr);
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// The strip and the toolbar are both on screen, in that order, and the one
/// mounted web view fills what is left.
Finder get _chips => find.descendant(
      of: find.byKey(const ValueKey('browser_tab_strip')),
      matching: find.byType(InputChip),
    );

void _expectChromeFits(WidgetTester tester) {
  final strip = tester.getRect(find.byKey(const ValueKey('browser_tab_strip')));
  final toolbar =
      tester.getRect(find.byKey(const ValueKey('browser_toolbar')));
  final view = tester.getRect(find.byType(BrowserView));
  final window = _logicalSize(tester);

  expect(strip.height, greaterThan(0), reason: 'the tab strip is not laid out');
  expect(toolbar.height, greaterThan(0), reason: 'the toolbar is not laid out');
  expect(toolbar.top, greaterThanOrEqualTo(strip.bottom - 0.01),
      reason: 'the toolbar overlaps the tab strip');
  expect(toolbar.bottom, lessThanOrEqualTo(window.height + 0.01),
      reason: 'the toolbar fell off the bottom');
  expect(view.height, greaterThan(0), reason: 'the web view is not laid out');
  expect(view.top, greaterThanOrEqualTo(toolbar.bottom - 0.01),
      reason: 'the web view overlaps the toolbar');
  expect(view.bottom, lessThanOrEqualTo(window.height + 0.01),
      reason: 'the web view fell off the bottom');
}

void main() {
  group('window shapes (no overflow, strip + toolbar visible, one view)', () {
    testWidgets('phone portrait 393x866', (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      expect(tester.takeException(), isNull,
          reason: 'a RenderFlex overflow or other framework error');
      _expectChromeFits(tester);
      expect(find.byType(BrowserView), findsOneWidget);
    });

    testWidgets('phone landscape 873x393', (tester) async {
      _setLogicalViewport(tester, const Size(873, 393));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      expect(tester.takeException(), isNull,
          reason: 'a RenderFlex overflow or other framework error');
      _expectChromeFits(tester);
      expect(find.byType(BrowserView), findsOneWidget);
    });

    testWidgets('folded-cover window 852x393', (tester) async {
      _setLogicalViewport(tester, const Size(852, 393));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      expect(tester.takeException(), isNull,
          reason: 'a RenderFlex overflow or other framework error');
      _expectChromeFits(tester);
      expect(find.byType(BrowserView), findsOneWidget);
    });

    testWidgets('2.0x text scale at phone portrait 393x866', (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      expect(tester.takeException(), isNull,
          reason: 'a RenderFlex overflow or other framework error');
      _expectChromeFits(tester);
      expect(find.byType(BrowserView), findsOneWidget);
    });

    testWidgets('TV window 960x540 keeps the chrome and uses TvTextField',
        (tester) async {
      // 1920x1080 at 2.0x is 960dp wide, which is the width heuristic
      // isTvMode() falls back to before the native channel answers.
      _setLogicalViewport(tester, const Size(960, 540), dpr: 2.0);
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      expect(tester.takeException(), isNull,
          reason: 'a RenderFlex overflow or other framework error');
      _expectChromeFits(tester);
      // TV gets the skipTraversal field, and nothing auto-focuses: the
      // Leanback IME opening on entry is the "can't type in the SMB dialog"
      // bug, so the IME only opens when the user presses OK on the field.
      expect(find.byType(TvTextField), findsOneWidget);
      expect(
        tester
            .widgetList<TextField>(find.byType(TextField))
            .every((field) => !field.autofocus),
        isTrue,
      );
    });
  });

  group('the address field', () {
    testWidgets('touch is a plain TextField that never auto-focuses',
        (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      expect(find.byType(TvTextField), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester
            .widgetList<TextField>(find.byType(TextField))
            .every((field) => !field.autofocus),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('submitting a typed address normalizes it and loads the tab',
        (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      await tester.enterText(find.byType(TextField), '192.168.1.5:8096');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();

      // The field shows the address it actually navigated to, not what was
      // typed - the scheme was missing and the field says so before the page
      // loads and its own urlChanged lands.
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'https://192.168.1.5:8096',
      );
      // No title yet, so the tab strip shows the tab's url.
      expect(
        find.descendant(
          of: _chips,
          matching: find.text('https://192.168.1.5:8096'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('submitting something that is not an address is refused',
        (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      await tester.enterText(find.byType(TextField), 'cats');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();

      // The tab keeps its page and the user is told why nothing happened: a
      // word is not an address, and guessing a search engine is not a
      // decision this screen makes.
      expect(find.text('Enter a valid web address'), findsOneWidget);
      expect(
        find.descendant(
          of: _chips,
          matching: find.text('https://example.com/'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('tabs', () {
    testWidgets('N tabs mount exactly one BrowserView', (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      await tester.tap(find.byKey(const ValueKey('browser_new_tab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('browser_new_tab')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(_chips, findsNWidgets(3));
      // THREE tabs, ONE view: only the selected tab mounts its web view.
      expect(find.byType(BrowserView), findsOneWidget);
    });

    testWidgets('switching tabs remounts the selected tab\'s view',
        (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      // The view the first tab mounted, before anything else was opened.
      final firstViewId =
          tester.widget<BrowserView>(find.byType(BrowserView)).controller.viewId;

      await tester.tap(find.byKey(const ValueKey('browser_new_tab')));
      await tester.pumpAndSettle();
      final secondViewId =
          tester.widget<BrowserView>(find.byType(BrowserView)).controller.viewId;
      expect(secondViewId, isNot(equals(firstViewId)),
          reason: 'the new tab did not take over the view');

      // Back to the first tab: the platform view must be RECREATED for it,
      // which is why the view is keyed by the tab's viewId.
      await tester.tap(_chips.first);
      await tester.pumpAndSettle();
      expect(find.byType(BrowserView), findsOneWidget);
      expect(
        tester.widget<BrowserView>(find.byType(BrowserView)).controller.viewId,
        equals(firstViewId),
        reason: 'the first tab did not get its own view back',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('closing the last tab pops the route', (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);

      await tester.tap(find.descendant(
        of: _chips.first,
        matching: find.byIcon(Icons.close),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(BrowserScreen), findsNothing,
          reason: 'the route did not pop');
      expect(find.byKey(const ValueKey('open-browser')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('closing one of two tabs leaves one tab and one view',
        (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      await tester.pumpWidget(_app());
      await _openBrowser(tester);
      final firstViewId =
          tester.widget<BrowserView>(find.byType(BrowserView)).controller.viewId;

      await tester.tap(find.byKey(const ValueKey('browser_new_tab')));
      await tester.pumpAndSettle();

      // The new (active) tab's close button: the older tab survives, keeps
      // its state, and takes the view over.
      await tester.tap(find.descendant(
        of: _chips.last,
        matching: find.byIcon(Icons.close),
      ));
      await tester.pumpAndSettle();

      expect(_chips, findsOneWidget);
      expect(find.byType(BrowserView), findsOneWidget);
      expect(
        tester.widget<BrowserView>(find.byType(BrowserView)).controller.viewId,
        equals(firstViewId),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('the address normalizer', () {
    test('hosts and host:port get a scheme, urls are kept', () {
      expect(normalizeBrowserUrl('example.com/watch'), 'https://example.com/watch');
      // A LAN server: the most likely reason to open this browser at all.
      expect(normalizeBrowserUrl('192.168.1.5:8096'), 'https://192.168.1.5:8096');
      expect(normalizeBrowserUrl('http://example.com/a'),
          'http://example.com/a');
      expect(normalizeBrowserUrl('  https://example.com/a  '),
          'https://example.com/a');
    });

    test('anything that is not an address is refused, never guessed at', () {
      // No search engine decision is baked in: a word is not a host, so it is
      // refused instead of being sent somewhere invented.
      expect(normalizeBrowserUrl(''), isNull);
      expect(normalizeBrowserUrl('   '), isNull);
      expect(normalizeBrowserUrl('cats'), isNull);
      expect(normalizeBrowserUrl('a b'), isNull);
      expect(normalizeBrowserUrl('ftp://example.com/x'), isNull);
    });
  });

  group('the home + sheet row', () {
    final home = File('lib/screens/home_screen.dart').readAsStringSync();

    test('offers a Browser row that pops the browser action', () {
      expect(home, contains("pop('browser')"));
      expect(home, contains('BrowserScreen.route('));
    });

    test('the row is gated on !isTvMode(), and only the row', () {
      // The documented rule: gate the ROW, never the whole "+" sheet - a
      // blanket TV gate on a section silently takes every later row with it.
      final sheet = home.substring(
        home.indexOf('Future<void> _showAddMenu'),
      );
      expect(sheet, contains('isTvMode(context)'));
      expect(RegExp(r"if \(!isTvMode\(context\)\)\s*\n\s*ListTile\(")
          .hasMatch(sheet), isTrue);
    });

    test('the row sits after Internal storage and before WiFi file transfer',
        () {
      final internal = home.indexOf("pop('storage')");
      final browser = home.indexOf("pop('browser')");
      final wifi = home.indexOf("pop('wifi-transfer')");
      expect(internal, greaterThan(0));
      expect(browser, greaterThan(internal));
      expect(wifi, greaterThan(browser));
    });
  });

  group('tab teardown', () {
    final screen =
        File('lib/screens/browser_screen.dart').readAsStringSync();

    test('closing a tab disposes that tab\'s controller and drops the mapping',
        () {
      // The viewId-to-controller mapping is torn down HERE: the controller
      // leaves the map and is disposed (which tells the native view to close)
      // when the user closes the tab, so a closed tab's channel can never
      // serve a later command.
      final close = screen.substring(
        screen.indexOf('void _closeTab'),
      );
      expect(close, contains('_controllers.remove('));
      expect(close, contains('dispose()'));
    });

    test('the screen disposes every controller it still holds', () {
      final dispose = screen.substring(screen.indexOf('void dispose()'));
      expect(dispose, contains('_controllers.values'));
      expect(dispose, contains('dispose()'));
    });

    test('only the active tab\'s controller is mounted, keyed by viewId', () {
      expect(screen, contains('BrowserView('));
      // The key is what forces the platform view to be recreated on a tab
      // switch instead of Flutter swapping the controller in place.
      expect(screen.contains("ValueKey('browser_view_"), isTrue);
    });
  });
}