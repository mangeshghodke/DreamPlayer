import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/settings_screen.dart';

/// The Audio section's AC-3 volume block must line up with the section's other
/// rows (user report 2026-12-10: "below ac3 volume, texts are not aligned,
/// enable transcode audio to ac3 and below all channels and front(l/r)").
///
/// The switch rows carry a leading icon, so their titles start ~72 dp in; the
/// AC-3 controls sit flush left, so the labels look like a different column.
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

  Future<void> openAudioSection(WidgetTester tester) async {
    // TV width: the two-pane layout is where the AC-3 rows are flattened out
    // of the ExpansionTile and the misalignment shows.
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(wrap(const SettingsScreen()));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(AppLocalizations.of(tester.element(find.byType(SettingsScreen)))
          .settingsAudio),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
  }

  double leftOf(WidgetTester tester, Finder finder) {
    final rect = tester.getRect(finder.first);
    expect(finder.evaluate().length, 1, reason: '$finder not unique');
    return rect.left;
  }

  testWidgets('AC-3 labels align with the transcode switch row',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await openAudioSection(tester);

    final transcodeTitle =
        find.text('Transcode audio to AC3 (Dolby Digital)');
    await tester.scrollUntilVisible(
      transcodeTitle,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    // The settings list is lazy: capture this left edge before scrolling down,
    // which can evict the row from the tree.
    final transcodeLeft = leftOf(tester, transcodeTitle);

    // The AC-3 volume block is its own collapsed ExpansionTile; expand it so
    // its labels are in the tree before comparing left edges.
    final ac3VolumeTile = find.text(
      AppLocalizations.of(tester.element(find.byType(SettingsScreen)))
          .settingsAc3VolumeTitle,
    );
    await tester.scrollUntilVisible(
      ac3VolumeTile,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(ac3VolumeTile);
    await tester.pumpAndSettle();

    // A row ABOVE the AC-3 block and a label INSIDE it must share a left edge.
    final channelLabel = find.text('All Channels (Amplification)');
    await tester.scrollUntilVisible(
      channelLabel,
      200,
      scrollable: find.byType(Scrollable).last,
    );

    expect(
      leftOf(tester, channelLabel),
      closeTo(transcodeLeft, 1),
      reason: 'the AC-3 channel labels must align with the Audio section rows',
    );

    debugDefaultTargetPlatformOverride = null;
  });
}