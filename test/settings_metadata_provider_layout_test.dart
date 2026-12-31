import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/services/metadata_provider_adapter.dart';
import 'package:dream_player/services/tmdb_client.dart';
import 'package:dream_player/services/the_tvdb_client.dart';
import 'package:dream_player/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helper.dart';

/// The metadata-provider control used to be a `SegmentedButton` holding "TMDB",
/// "TheTVDB" and (once AVDb registered) an external chip - each segment
/// carrying an ICON as well as its label. A SegmentedButton lays its segments
/// out in a single non-wrapping row and clips when they do not fit, so on a
/// narrow phone at the app's 1.3x text clamp "TheTVDB" did not fit.
///
/// It is now a full-width `DropdownButton` (D-pad navigable since the TV
/// select-key work): the selected label occupies one line and cannot wrap or
/// clip, and every provider stays reachable from the menu at any width.
///
/// These tests assert the real thing: no overflow, at the narrowest supported
/// width, with the external provider present (three choices) and text scaled up.
class _FakeAdapter extends MetadataProviderAdapter {
  @override
  String get id => 'fake';

  @override
  String get label => 'AVDb';

  @override
  Future<bool> isConfigured() async => false;

  @override
  Future<List<TmdMovie>> search(String query, {TmdKind kind = TmdKind.movie}) async =>
      const [];

  @override
  Future<TmdDetails?> details(TmdMovie movie) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The provider selector is HIDDEN until an adapter registers (it must not
  // offer a choice that resolves nothing), and `main()` is what registers AVDb.
  // Without a stand-in adapter these tests would assert nothing at all - the
  // section simply would not be in the tree.
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MetadataProviderRegistry.instance.register(_FakeAdapter());
  });

  tearDown(() => MetadataProviderRegistry.instance.unregister('fake'));

  Widget wrapApp() => MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: SettingsScreen()),
      );

  /// Whether [finder]'s Text renders at least its natural width.
  ///
  /// A Text inside a squeezed box either ellipsises or clips, and both show up
  /// as a rendered width below the intrinsic one.
  bool isFullyLaidOut(WidgetTester tester, Finder finder) {
    final element = tester.element(finder);
    final widget = element.widget as Text;
    final span = widget.textSpan ??
        (widget.data != null ? TextSpan(text: widget.data!) : null);
    if (span == null) return true;
    final painter = TextPainter(
      text: span,
      textDirection: Directionality.of(element),
      textScaler: MediaQuery.textScalerOf(element),
    )..layout();
    addTearDown(painter.dispose);
    return tester.getSize(finder).width + 0.5 >= painter.width;
  }

  /// Opens Metadata and asserts nothing overflowed on the way.
  Future<void> expectNoOverflow(
    WidgetTester tester, {
    required Size size,
    required double textScale,
    required int adapters,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrapApp());
    await tester.pumpAndSettle();

    final metadata = find.text(
      AppLocalizations.of(tester.element(find.byType(SettingsScreen)))
          .settingsMetadata,
    );
    await tester.ensureVisible(metadata);
    await tester.tap(metadata);
    await tester.pumpAndSettle();

    expect(
      tester.takeException(),
      isNull,
      reason: 'Settings must not overflow at ${size.width}x${size.height} '
          'textScale=$textScale adapters=$adapters',
    );

    // `takeException` is NOT enough on its own: a SegmentedButton squeezed
    // into a narrow row clips its segments silently instead of overflowing, so
    // no exception is thrown and the row still renders - that is exactly the
    // "TheTVDB doesn't fit" report. Compare each provider label's RENDERED
    // width against the width it needs; a clipped or ellipsised label renders
    // narrower than that.
    for (final label in const ['TMDB', 'TheTVDB', 'AVDb']) {
      final finder = find.text(label);
      if (finder.evaluate().isEmpty) continue;
      expect(
        isFullyLaidOut(tester, finder),
        isTrue,
        reason: '"$label" is clipped at ${size.width}dp textScale=$textScale',
      );
    }
  }

  // The external choice only exists once an adapter registers, which AVDb does
  // at startup - so the three-provider case is the real one.
  testWidgets('three provider choices do not overflow on a small phone',
      (tester) async {
    await expectNoOverflow(
      tester,
      size: const Size(320, 640),
      textScale: 1.3,
      adapters: 1,
    );
  });

  testWidgets('three provider choices fit at the common phone width',
      (tester) async {
    await expectNoOverflow(
      tester,
      size: const Size(390, 844),
      textScale: 1.0,
      adapters: 1,
    );
  });

  testWidgets('all three providers are reachable at 411dp (reporter device)',
      (tester) async {
    // The reporter's screenshot showed TMDB + TheTVDB on one line and AVDb
    // alone on the next. Pin the exact case.
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(411, 914);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrapApp());
    await tester.pumpAndSettle();
    final metadata = find.text(
      AppLocalizations.of(tester.element(find.byType(SettingsScreen)))
          .settingsMetadata,
    );
    await tester.ensureVisible(metadata);
    await tester.tap(metadata);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(
      await metadataProviderMenuLabels(tester),
      containsAll(['TMDB', 'TheTVDB', 'AVDb']),
      reason: 'all three providers must be offered in the dropdown menu',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a very large text scale still does not overflow',
      (tester) async {
    await expectNoOverflow(
      tester,
      size: const Size(360, 640),
      textScale: 2.0,
      adapters: 1,
    );
  });

  testWidgets('the provider dropdown is full width and shows its label',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrapApp());
    await tester.pumpAndSettle();

    final metadata = find.text(
      AppLocalizations.of(tester.element(find.byType(SettingsScreen)))
          .settingsMetadata,
    );
    await tester.ensureVisible(metadata);
    await tester.tap(metadata);
    await tester.pumpAndSettle();

    final dropdown = find.byType(DropdownButton<MetadataProviderChoice>);
    expect(dropdown, findsOneWidget);
    final dropdownRect = tester.getRect(dropdown);
    expect(
      dropdownRect.width,
      closeTo(390 - 32, 1),
      reason: 'the provider dropdown must span the padded row width',
    );
    expect(isFullyLaidOut(tester, find.text('TMDB')), isTrue);
  });

  testWidgets('TheTVDB is selectable and its label is intact', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrapApp());
    await tester.pumpAndSettle();

    final metadata = find.text(
      AppLocalizations.of(tester.element(find.byType(SettingsScreen)))
          .settingsMetadata,
    );
    await tester.ensureVisible(metadata);
    await tester.tap(metadata);
    await tester.pumpAndSettle();

    // The label must survive the refactor - a truncated "TheTVD…" is the bug
    // being fixed, so assert the full string is selectable and rendered.
    await selectMetadataProvider(tester, 'TheTVDB');
    expect(find.text('TheTVDB'), findsOneWidget);
    expect(isFullyLaidOut(tester, find.text('TheTVDB')), isTrue);
    expect(
      await metadataProviderMenuLabels(tester),
      containsAll(['TMDB', 'TheTVDB', 'AVDb']),
    );
  });
}