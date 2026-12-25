import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'test_helper.dart';

import 'package:dream_player/app.dart';
import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/credential_dialogs.dart';
import 'package:dream_player/widgets/tv_text_field.dart';

/// Issue #78 (Google TV bugs):
///  1. hardcoded English strings that never reached the ARB files,
///  2. text-entry dialogs (TMDB API key) using bare TextField, which the
///     Leanback IME traps on TV - every screen input must use TvTextField,
///  3. the Back button exiting the app while a Drawer is open instead of
///     closing it (root PopScope(canPop:false) wins over local history).
void main() {
  Future<void> systemBack(WidgetTester tester) async {
    final ByteData message =
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      message,
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  group('Google TV back button (issue #78)', () {
    testWidgets('back closes the open home drawer instead of exiting',
        (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      SharedPreferences.setMockInitialValues({
        'dreamplayer.tmdbHintShown': true,
        'dreamplayer.trialIntroShown': true,
      });
      await tester.pumpWidget(const DreamPlayerApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      expect(find.text('No downloads yet'), findsOneWidget,
          reason: 'drawer did not open');

      await systemBack(tester);

      expect(find.text('No downloads yet'), findsNothing,
          reason: 'back must close the drawer');
      expect(find.text('Exit DreamPlayer?'), findsNothing,
          reason: 'closing the drawer is not an exit press');
    });

    testWidgets('back leaves Library multi-select mode without the exit prompt',
        (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      SharedPreferences.setMockInitialValues({
        'dreamplayer.trialIntroShown': true,
        'dreamplayer.libraryFolders': jsonEncode([
          {
            'id': 'show',
            'name': 'Dark.S01',
            'path': '/tv/Dark.S01',
            'addedAtMs': 1000,
            'source': 'files',
          },
        ]),
      });
      await tester.pumpWidget(const DreamPlayerApp());
      await tester.pumpAndSettle();

      // Long-press the folder card to enter multi-select mode.
      await tester.longPress(find.text('Dark.S01').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('selected'), findsOneWidget);

      await systemBack(tester);

      expect(find.textContaining('selected'), findsNothing,
          reason: 'back must leave the selection');
      expect(find.text('Exit DreamPlayer?'), findsNothing,
          reason: 'leaving the selection is not an exit press');
    });

    testWidgets('back on the root shows an exit confirmation popup',
        (tester) async {
      setPhoneViewport(tester);
      addTearDown(() => resetViewport(tester));
      SharedPreferences.setMockInitialValues({
        'dreamplayer.tmdbHintShown': true,
        'dreamplayer.trialIntroShown': true,
      });
      await tester.pumpWidget(const DreamPlayerApp());
      await tester.pumpAndSettle();

      await systemBack(tester);
      expect(find.text('Exit DreamPlayer?'), findsOneWidget);
      expect(
        find.text('Are you sure you want to exit the app?'),
        findsOneWidget,
      );

      // Cancel closes the dialog and keeps the app open.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Exit DreamPlayer?'), findsNothing);

      // Confirm exits through SystemNavigator.pop.
      var popCalls = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemNavigator.pop') popCalls++;
          return null;
        },
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await systemBack(tester);
      await tester.tap(find.text('Exit'));
      await tester.pumpAndSettle();
      expect(popCalls, 1);
    });
  });

  group('text entry on TV (issue #78)', () {
    testWidgets('the TMDB API key dialog fields use TvTextField', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showTmdbApiKeyDialog(ctx, ''),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(TvTextField), findsOneWidget);
    });

    test('every settings/credential dialog input uses TvTextField', () {
      final cred = File('lib/screens/credential_dialogs.dart').readAsStringSync();
      // No bare TextField anywhere in the credential dialogs (TMDB, IntroDB,
      // OpenSubtitles).
      expect(RegExp(r'(?<!Tv)TextField\(').hasMatch(cred), isFalse);
      expect(RegExp(r'TvTextField\(').allMatches(cred).length, greaterThanOrEqualTo(4));

      final settings =
          File('lib/screens/settings_screen.dart').readAsStringSync();
      for (final method in [
        'Future<void> _editTheTvdbCredentials()',
        'Future<void> _editExternalAdapter(',
        'Future<void> _pickDownloadDir()',
      ]) {
        final start = settings.indexOf(method);
        expect(start, greaterThan(-1), reason: '$method moved');
        final body = settings.substring(start, start + 5200);
        expect(body.contains('TvTextField('), isTrue,
            reason: '$method must use TvTextField for TV input');
      }

      final home = File('lib/screens/home_screen.dart').readAsStringSync();
      final groupStart = home.indexOf('Future<String?> _promptGroupNameDialog(');
      expect(groupStart, greaterThan(-1));
      expect(home.substring(groupStart, groupStart + 600), contains('TvTextField('));

      final fileBrowser =
          File('lib/screens/file_browser_screen.dart').readAsStringSync();
      expect(RegExp(r'(?<!Tv)TextField\(').hasMatch(fileBrowser), isFalse,
          reason: 'rename / new-folder dialogs must use TvTextField');

      expect(
        File('lib/widgets/tmdb_fix_match_dialog.dart').readAsStringSync(),
        contains('TvTextField('),
      );
      expect(
        File('lib/widgets/group_poster_dialog.dart').readAsStringSync(),
        contains('TvTextField('),
      );
      expect(
        File('lib/widgets/crash_report_dialog.dart').readAsStringSync(),
        contains('TvTextField('),
      );
      final player = File('lib/screens/player_screen.dart').readAsStringSync();
      final profileStart = player.indexOf('Future<void> _saveCurrentPictureProfile()');
      expect(profileStart, greaterThan(-1));
      expect(player.substring(profileStart, profileStart + 700), contains('TvTextField('));
    });
  });

  group('translations (issue #78)', () {
    test('new General-settings keys exist in all five locales', () {
      const keys = [
        'settingsAutoExpandFolders',
        'settingsAutoExpandFoldersDesc',
        'settingsOtherVideosSection',
        'settingsOtherVideosSectionDesc',
        'settingsScanDepth',
        'settingsScanDepthLevels',
        'settingsOfflineImageCache',
        'settingsOfflineImageCacheDesc',
        'settingsCacheSizeImages',
        'settingsCacheSizeTemp',
        'settingsCacheSizeMemory',
        'settingsCacheSizeEmpty',
        'settingsClearCacheBody',
        'tmdbKeyHelp',
        'tmdbKeyHint',
        'tmdbKeyInvalid',
        'introDbKeyTitle',
        'introDbKeyDesc',
        'introDbKeyHint',
        'apiKeyLabel',
        'settingsTvdbDialogDesc',
        'settingsTvdbPinLabel',
        'settingsTvdbTestConnection',
        'settingsTvdbConnected',
        'settingsTvdbSaveError',
        'settingsDownloadFolderPathHelp',
        'settingsResetToDefault',
        'commonDefault',
      ];
      for (final locale in ['en', 'es', 'zh', 'ru', 'fr']) {
        final arb = File('lib/l10n/app_$locale.arb').readAsStringSync();
        for (final key in keys) {
          expect(arb, contains('"$key"'), reason: '$key missing in $locale');
        }
      }
    });

    test('the General settings rows read from AppLocalizations', () {
      final settings =
          File('lib/screens/settings_screen.dart').readAsStringSync();
      for (final literal in [
        "const Text('Offline image cache')",
        "const Text('Save posters for offline use')",
        "const Text('Auto-expand folders')",
        "const Text('Each subfolder gets its own card')",
        "const Text('Other videos section')",
        "'Scan depth'",
      ]) {
        expect(settings.contains(literal), isFalse,
            reason: 'hardcoded English still in settings: $literal');
      }
      for (final key in [
        'settingsOfflineImageCache',
        'settingsAutoExpandFolders',
        'settingsScanDepth',
      ]) {
        expect(settings.contains('.$key'), isTrue, reason: '$key not used');
      }
      // The cache size label localizes its units too.
      expect(settings.contains("' temp'"), isFalse);
      // Language names are native (Français, not French) and System default
      // is localized.
      expect(settings.contains("'fr': 'Français'"), isTrue);
    });

    test('the home empty state uses the existing homeNoVideos key', () {
      final home = File('lib/screens/home_screen.dart').readAsStringSync();
      expect(home.contains('Videos you play will appear here.'), isFalse);
      expect(home.contains('.homeNoVideos'), isTrue);
    });
  });
}
