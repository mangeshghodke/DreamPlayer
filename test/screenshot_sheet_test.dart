import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/widgets/screenshot_sheet.dart';

void main() {
  // A real (1x1) PNG - the preview decodes it, so fake bytes would throw
  // inside the image stream and fail the frame instead of the assertion.
  Uint8List fakePng() => base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

  Widget host(Widget child) => MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Center(child: child)),
      );

  Future<void> openSheet(
    WidgetTester tester, {
    required Uint8List? bytes,
    required Future<bool> Function() onSave,
    required Future<bool> Function() onShare,
  }) async {
    await tester.pumpWidget(host(
      Builder(
        builder: (context) => ElevatedButton(
          onPressed: () => ScreenshotSheet.show(
            context,
            bytes: bytes,
            onSave: onSave,
            onShare: onShare,
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a captured frame shows the preview, Save and Share',
      (tester) async {
    await openSheet(
      tester,
      bytes: fakePng(),
      onSave: () async => true,
      onShare: () async => true,
    );
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Save to Photos'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
  });

  testWidgets('Save pops the sheet when it succeeds', (tester) async {
    var saved = false;
    await openSheet(
      tester,
      bytes: fakePng(),
      onSave: () async {
        saved = true;
        return true;
      },
      onShare: () async => true,
    );
    await tester.tap(find.text('Save to Photos'));
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(find.text('Save to Photos'), findsNothing);
  });

  testWidgets('a failed Save keeps the sheet open and says so',
      (tester) async {
    await openSheet(
      tester,
      bytes: fakePng(),
      onSave: () async => false,
      onShare: () async => true,
    );
    await tester.tap(find.text('Save to Photos'));
    await tester.pumpAndSettle();
    // The sheet stays so a retry is possible.
    expect(find.text('Save to Photos'), findsOneWidget);
    expect(find.textContaining('Could not save'), findsOneWidget);
  });

  testWidgets('Share pops the sheet when it succeeds', (tester) async {
    var shared = false;
    await openSheet(
      tester,
      bytes: fakePng(),
      onSave: () async => true,
      onShare: () async {
        shared = true;
        return true;
      },
    );
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(shared, isTrue);
    expect(find.text('Share'), findsNothing);
  });

  testWidgets('a failed Share keeps the sheet open and says so',
      (tester) async {
    // Reviewer finding: a failed share left the sheet open with NO error,
    // so the button looked dead. Same failure line as Save.
    await openSheet(
      tester,
      bytes: fakePng(),
      onSave: () async => true,
      onShare: () async => false,
    );
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(find.text('Share'), findsOneWidget);
    expect(find.textContaining('Could not'), findsOneWidget);
  });

  testWidgets('an unavailable capture explains why, with no Save/Share',
      (tester) async {
    await openSheet(
      tester,
      bytes: null,
      onSave: () async => true,
      onShare: () async => true,
    );
    expect(find.byType(Image), findsNothing);
    expect(find.text('Save to Photos'), findsNothing);
    expect(find.text('Share'), findsNothing);
    expect(find.textContaining("Can't capture"), findsOneWidget);
  });

  group('player wiring (source pins)', () {
    late String player;

    setUpAll(() {
      player = File('lib/screens/player_screen.dart').readAsStringSync();
    });

    test('the sheet grows a Screenshot row gated on not-in-PiP', () {
      // Row exists, is guarded on not-in-PiP, and its tap takes the shot.
      expect(player, contains('Future<void> _takeScreenshot()'));
      expect(player, contains('!_inPip && ScreenshotCapture.isSupported'));
      expect(player, contains('unawaited(_takeScreenshot())'));
    });

    test('the capture dispatches by engine', () {
      expect(player, contains('_mpvSurface?.captureFrame()'));
      expect(player, contains('_exo?.captureFrame()'));
      expect(player, contains('_mpvSurface?.saveFrame('));
      expect(player, contains('_exo?.saveFrame('));
    });

    test('the captured sheet opens with the cached PNG', () {
      expect(player, contains('ScreenshotCapture.cachePng('));
      expect(player, contains('ScreenshotSheet.show('));
      expect(player, contains('ScreenshotCapture.sharePng('));
    });
  });
}