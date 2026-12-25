import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'test_helper.dart';

import 'package:dream_player/app.dart';
import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/models/video_item.dart';
import 'package:dream_player/screens/file_browser_screen.dart';
import 'package:dream_player/screens/player_screen.dart';
import 'package:dream_player/services/entitlements.dart';
import 'package:dream_player/widgets/format_chip.dart';

void main() {
  testWidgets('App shows library and settings shell', (tester) async {
    // Phone window: this test is about the single-column accordion.
    setPhoneViewport(tester);
    addTearDown(() => resetViewport(tester));
    await tester.pumpWidget(const DreamPlayerApp());

    expect(find.text('DreamPlayer'), findsOneWidget);
    expect(find.textContaining('Continue watching'), findsOneWidget);
    expect(find.textContaining('No videos yet'), findsOneWidget);
    // Bottom tabs were removed (2026-12-25): the header + the + FAB and the
    // settings gear FAB below it are the shell's entry points.
    expect(find.byKey(const ValueKey('home_add_fab')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_settings_fab')), findsOneWidget);
  });

  testWidgets('Switching to settings tab shows settings', (tester) async {
    // Phone window: this test is about the single-column accordion.
    setPhoneViewport(tester);
    addTearDown(() => resetViewport(tester));
    await tester.pumpWidget(const DreamPlayerApp());

    // Open Settings from the gear button below the + FAB (bottom tabs were
    // removed 2026-12-25).
    await tester.tap(find.byKey(const ValueKey('home_settings_fab')));
    await tester.pumpAndSettle();

    // "Support" is a flat section header on Android, visible without expanding.
    expect(find.text('Support'), findsOneWidget);
    // "About" is the title of an ExpansionTile - visible without expanding.
    await tester.scrollUntilVisible(
      find.text('About'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('About'), findsOneWidget);
    // "Version" is inside the collapsed About section - tap to expand first.
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Version'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Version'), findsOneWidget);
  });

  testWidgets('Settings shows Buy section at top when paywall is active', (
    tester,
  ) async {
    // Phone window: this test is about the single-column accordion.
    setPhoneViewport(tester);
    addTearDown(() => resetViewport(tester));
    // The debug setters persist through SharedPreferences; provide a mock
    // store so getInstance() resolves without a platform channel. Also mark
    // the TMDB hint + trial intro as shown so neither dialog covers Settings.
    SharedPreferences.setMockInitialValues({
      'dreamplayer.tmdbHintShown': true,
      'dreamplayer.trialIntroShown': true,
    });
    // The debug "simulate free user" override makes isAdvanced false
    // so the Buy tile surfaces (not "Active").
    await Entitlements.instance.setDebugFreeUser(true);
    await Entitlements.instance.setDebugTrialExpired(true);
    addTearDown(() => Entitlements.instance.resetForTest());

    await tester.pumpWidget(const DreamPlayerApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('home_settings_fab')));
    await tester.pumpAndSettle();

    // The "Buy" section header was removed - the tile sits at the top.
    expect(find.text('DreamPlayer Premium'), findsOneWidget);
    expect(find.text('Unlock all premium features'), findsOneWidget);
  });

  testWidgets('About lists open-source licenses', (tester) async {
    // Phone window: this test is about the single-column accordion.
    setPhoneViewport(tester);
    addTearDown(() => resetViewport(tester));
    await tester.pumpWidget(const DreamPlayerApp());

    // Open Settings from the gear button below the + FAB (bottom tabs were
    // removed 2026-12-25).
    await tester.tap(find.byKey(const ValueKey('home_settings_fab')));
    await tester.pumpAndSettle();

    // Expand the About section first.
    await tester.scrollUntilVisible(
      find.text('About'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Open-source licenses'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open-source licenses'));
    await tester.pumpAndSettle();

    expect(find.text('GNU GPL v3.0 and third-party notices'), findsNothing);
    expect(
      find.text('nextlib-media3ext (Android FFmpeg extension)'),
      findsOneWidget,
    );
    expect(find.text('AetherEngine (iOS engine)'), findsOneWidget);
    expect(
      find.textContaining(
        'DreamPlayer is free software released under the GNU General',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Clear cache shows a confirmation and confirms', (tester) async {
    // Phone window: this test is about the single-column accordion.
    setPhoneViewport(tester);
    addTearDown(() => resetViewport(tester));
    // The dreamplayer/cache channel is only registered natively; in the test
    // binding an unhandled channel never completes, so mock it to return 0.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dreamplayer/cache'),
      (call) async => 0,
    );
    await tester.pumpWidget(const DreamPlayerApp());

    // Open Settings from the gear button below the + FAB (bottom tabs were
    // removed 2026-12-25).
    await tester.tap(find.byKey(const ValueKey('home_settings_fab')));
    await tester.pumpAndSettle();

    // Expand the General section first (Clear cache is inside it now).
    await tester.scrollUntilVisible(
      find.text('General'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('General'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Clear cache'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear cache'));
    await tester.pumpAndSettle();

    expect(find.text('Clear cache?'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();

    expect(find.text('Cache cleared'), findsOneWidget);
    expect(
      find.text('Cached images and temporary files cleared'),
      findsOneWidget,
    );
  });

  testWidgets('Tapping a video opens the player with codec chips', (
    tester,
  ) async {
    // Phone window: this test is about the single-column accordion.
    setPhoneViewport(tester);
    addTearDown(() => resetViewport(tester));
    const video = VideoItem(
      id: '1',
      title: 'Sonic Anthem (IMAX)',
      path: '/storage/emulated/0/Download/video/test.mkv',
      duration: Duration(seconds: 50),
      videoCodec: 'h264',
      audioCodec: 'dts_hd',
      audioProfile: 'MA',
      audioChannels: '5.1',
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PlayerScreen(video: video),
      ),
    );

    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byType(FormatChip), findsWidgets);
    expect(find.text('DTS-HD MA 5.1'), findsOneWidget);
  });

  testWidgets('No overflow on small phone screen', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const DreamPlayerApp());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('No overflow on tablet screen', (tester) async {
    tester.view.physicalSize = const Size(1024 * 2, 1366 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const DreamPlayerApp());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('No overflow on landscape phone', (tester) async {
    tester.view.physicalSize = const Size(640 * 2, 360 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const DreamPlayerApp());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('+ menu shows every entry in phone landscape', (tester) async {
    // Default modal bottom sheets cap at 9/16 of screen height; in phone
    // landscape that clipped the tail of the + menu (regression: the sheet
    // used a non-scrollable Wrap). The sheet is now scroll-controlled.
    tester.view.physicalSize = const Size(800 * 2, 360 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const DreamPlayerApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('home_add_fab')));
    await tester.pumpAndSettle();

    // Top-level entries are always visible.
    expect(find.text('Add folder to library'), findsOneWidget);
    expect(find.text('Internal storage'), findsOneWidget);

    // Network entries live inside a collapsed ExpansionTile - expand it.
    await tester.tap(find.text('Network sources'));
    await tester.pumpAndSettle();

    expect(find.text('WebDAV'), findsOneWidget);
    expect(find.text('FTP / SFTP'), findsOneWidget);
    expect(find.text('Jellyfin'), findsOneWidget);
    expect(find.text('SMB / NAS'), findsOneWidget);
    expect(find.text('DLNA'), findsOneWidget);
    expect(find.text('Play URL'), findsOneWidget);
  });

  testWidgets('No overflow with large text scale', (tester) async {
    // Phone window: this test is about the single-column accordion.
    setPhoneViewport(tester);
    addTearDown(() => resetViewport(tester));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(const DreamPlayerApp());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('File browser back button goes up one folder at a time', (
    tester,
  ) async {
    // Phone window: this test is about the single-column accordion.
    setPhoneViewport(tester);
    addTearDown(() => resetViewport(tester));
    const channel = MethodChannel('dreamplayer/files');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      switch (call.method) {
        case 'hasAllFilesAccess':
          return true;
        case 'getStorageRoots':
          return [
            {
              'name': 'Internal storage',
              'path': '/storage/emulated/0',
              'isDirectory': true,
              'size': 0,
            },
          ];
        case 'listDirectory':
          Map<String, dynamic> dir(String name, String path) => {
            'name': name,
            'path': path,
            'isDirectory': true,
            'size': 0,
          };
          return switch (call.arguments['path'] as String) {
            '/storage/emulated/0' => [
              dir('Download', '/storage/emulated/0/Download'),
            ],
            '/storage/emulated/0/Download' => [
              dir('Movies', '/storage/emulated/0/Download/Movies'),
            ],
            _ => <Map<String, dynamic>>[],
          };
        default:
          return null;
      }
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    // Localization delegates: the file browser's app bar and menus resolve
    // localized strings (quick win #20's New folder tooltip, rename/move
    // rows), so the test host must provide them like the real app does.
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const FileBrowserScreen(),
      ),
    );
    await tester.pumpAndSettle();

    // Roots list.
    expect(find.text('Browse files'), findsOneWidget);
    expect(find.text('Internal storage'), findsOneWidget);

    // Enter internal storage -> Download listing.
    await tester.tap(find.text('Internal storage'));
    await tester.pumpAndSettle();
    expect(find.text('Download'), findsOneWidget);

    // Enter Download -> Movies listing.
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(find.text('Movies'), findsOneWidget);

    // Enter Movies -> empty folder.
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();

    // Back -> Download listing (parent of Movies is a plain folder).
    await tester.tap(find.byTooltip('Up'));
    await tester.pumpAndSettle();
    expect(find.text('Movies'), findsOneWidget);

    // Back -> internal storage contents (parent of Download IS the root):
    // must NOT skip to the 'Browse files' roots list.
    await tester.tap(find.byTooltip('Up'));
    await tester.pumpAndSettle();
    expect(find.text('Browse files'), findsNothing);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Internal storage'), findsNothing);

    // Back -> roots list.
    await tester.tap(find.byTooltip('Up'));
    await tester.pumpAndSettle();
    expect(find.text('Browse files'), findsOneWidget);
  });
}
