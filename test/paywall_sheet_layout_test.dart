import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/screens/paywall_sheet.dart';
import 'package:dream_player/services/entitlements.dart';

/// The paywall sheet must fit (or scroll) on every window shape.
///
/// The sheet is a scroll-controlled modal bottom sheet holding a plain
/// `Column` - title, two-line blurb, the trial block, three product tiles, the
/// debug row, Restore Purchases, the legal line and the Terms/Privacy links.
/// That is ~600dp of fixed content, so a LANDSCAPE window (~393dp tall)
/// overflows it and the sheet throws (user report 2026-12-11: "paywall is open
/// which is 7 days free trial, it has overflowed by bottom error", "when in
/// landscape mode it shows error").
///
/// The sheet ticks a 1-second countdown timer, so `pumpAndSettle` never
/// settles while it is open - pump explicitly.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpAt(
    WidgetTester tester,
    double width,
    double height, {
    double dpr = 2.75,
  }) async {
    tester.view.physicalSize = Size(width * dpr, height * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showPaywall(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.text('open'));
    // The sheet's route transition plus a countdown tick.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  // One testWidgets per shape: a shared loop keeps a single framework error
  // state, which hid an overflow while the trial intro bug was investigated.
  for (final shape in const [
    ('phone portrait', 393.0, 866.0),
    ('phone landscape', 873.0, 393.0),
    ('folded Duo cover', 852.0, 393.0),
    ('small phone portrait', 360.0, 640.0),
    ('iPad Split View 1/3', 320.0, 1366.0),
    ('iPad landscape', 1194.0, 834.0),
  ]) {
    testWidgets('${shape.$1}: the sheet lays out without overflow',
        (tester) async {
      // The paywall only opens on Android when the debug free-user override is
      // on, which is exactly the debug build this test runs in.
      await Entitlements.instance.setDebugFreeUser(true);
      addTearDown(() => Entitlements.instance.setDebugFreeUser(false));

      await pumpAt(tester, shape.$2, shape.$3);

      expect(tester.takeException(), isNull,
          reason: 'the paywall sheet overflows on ${shape.$1} '
              '(${shape.$2}x${shape.$3}dp)');
      // The sheet did open, and its content is reachable.
      expect(find.text('Unlock DreamPlayer Premium'), findsOneWidget);
      expect(find.text('7-Day Free Trial'), findsOneWidget);

      // Restore Purchases is BELOW the content and near the BOTTOM of the
      // sheet - it used to float up directly under the premium title whenever
      // the store returned no products (user report 2026-12-11: "restore
      // purchase button should be at bottom ... its showing at top below
      // premium text").
      final restore = find.text('Restore Purchases');
      expect(tester.getTopLeft(restore).dy,
          greaterThan(tester.getTopLeft(find.text('7-Day Free Trial')).dy),
          reason: 'Restore Purchases must sit below the trial block');
      // Logical pixels: the window is shape.$3 dp tall.
      expect(tester.getBottomRight(restore).dy,
          greaterThan(shape.$3 * 0.7),
          reason: 'Restore Purchases must sit at the bottom of the sheet, not '
              'under the premium title');
    });
  }

  testWidgets('the feature list sheet lays out without overflow in landscape',
      (tester) async {
    await Entitlements.instance.setDebugFreeUser(true);
    addTearDown(() => Entitlements.instance.setDebugFreeUser(false));

    tester.view.physicalSize = const Size(873 * 2.75, 393 * 2.75);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showPaywall(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // The "What's included" sheet is opened from the info button.
    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(tester.takeException(), isNull,
        reason: "the What's included sheet overflows in landscape");
    expect(find.text("What's included"), findsOneWidget);
  });
}