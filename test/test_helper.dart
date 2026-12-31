import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/services/the_tvdb_client.dart';

/// Wraps a widget in a MaterialApp with the app's localization delegates so
/// that `AppLocalizations.of(context)` works in widget tests.
MaterialApp localizedApp(
  Widget child, {
  Key? key,
  Map<String, String>? builderOverrides,
}) {
  return MaterialApp(
    key: key,
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

/// Phone window for a widget test: 393x866dp at 2.75x, a mid-range Android
/// phone.
const Size kPhoneViewport = Size(393 * 2.75, 866 * 2.75);

/// Pins the test window to a phone size, so a Settings test exercises the
/// single-column accordion instead of the wide two-pane layout.
///
/// `flutter_test`'s default window is 800x600, which is ABOVE the app's
/// 760dp wide-screen line (`isWideScreen`) - so without this, every settings
/// test would silently run on the tablet/TV layout and phone-scenario
/// assertions would fail. Call it at the top of any `testWidgets` body that
/// is about a phone, and pair it with [resetViewport] in a tearDown.
///
/// A wide window needs no helper: set `tester.view` directly, the way
/// `test/settings_two_pane_tv_test.dart` does for TV.
void setPhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = kPhoneViewport;
  tester.view.devicePixelRatio = 2.75;
}

/// Restores the default test window after [setPhoneViewport].
void resetViewport(WidgetTester tester) {
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
}

/// The provider labels currently offered by the Settings metadata dropdown.
///
/// Only the selected label is in the tree while the dropdown is closed, so
/// open it first and read every [DropdownMenuItem] before returning.
Future<List<String>> metadataProviderMenuLabels(WidgetTester tester) async {
  final dropdown = find.byType(DropdownButton<MetadataProviderChoice>);
  await tester.scrollUntilVisible(
    dropdown,
    250,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  return find
      .descendant(
        of: find.byType(DropdownMenuItem<MetadataProviderChoice>),
        matching: find.byType(Text),
      )
      .evaluate()
      .map((element) => (element.widget as Text).data ?? '')
      .toList();
}

/// Opens the Settings metadata dropdown and selects the item labelled [label].
Future<void> selectMetadataProvider(WidgetTester tester, String label) async {
  await metadataProviderMenuLabels(tester);
  final item = find.descendant(
    of: find.byType(DropdownMenuItem<MetadataProviderChoice>),
    matching: find.text(label),
  );
  expect(
    item,
    findsOneWidget,
    reason: 'provider "$label" must be offered in the metadata dropdown',
  );
  await tester.tap(item);
  await tester.pumpAndSettle();
}
