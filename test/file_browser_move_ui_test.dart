import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/widgets/move_dest_banner.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Center(child: child)),
      );

  testWidgets('the banner shows the count and its two actions', (tester) async {
    var moved = false;
    var cancelled = false;
    await tester.pumpWidget(host(
      MoveDestBanner(
        count: 3,
        onMove: () async {
          moved = true;
        },
        onCancel: () {
          cancelled = true;
        },
      ),
    ));
    expect(find.textContaining('Move 3 items'), findsOneWidget);
    expect(find.text('Move here'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    await tester.tap(find.text('Move here'));
    await tester.pumpAndSettle();
    expect(moved, isTrue);

    await tester.tap(find.text('Cancel'));
    expect(cancelled, isTrue);
  });

  testWidgets('the banner reads singular for one item', (tester) async {
    await tester.pumpWidget(host(
      MoveDestBanner(
        count: 1,
        onMove: () async {},
        onCancel: () {},
      ),
    ));
    expect(find.textContaining('Move 1 item'), findsOneWidget);
  });

  group('file browser wiring (source pins)', () {
    late String screen;

    setUpAll(() {
      screen =
          File('lib/screens/file_browser_screen.dart').readAsStringSync();
    });

    test('the selection menu gains Rename and Move to folder', () {
      expect(screen, contains('_renameSelection()'));
      expect(screen, contains('_moveSelection()'));
      expect(screen, contains("value: 'rename'"));
      expect(screen, contains("value: 'move'"));
      expect(screen, contains('_canManageFiles'));
    });

    test('folders are never offered rename/move (files only)', () {
      // Reviewer finding: _canManageFiles only checked network paths, so a
      // selected folder was offered the actions and then refused by native.
      // The UI must filter on isDirectory too.
      final start = screen.indexOf('bool get _canManageFiles');
      expect(start, greaterThan(0));
      final body = screen.substring(start, start + 400);
      expect(body, contains('isDirectory'));
    });

    test('Move arms the pending-move state instead of navigating', () {
      expect(screen, contains('_pendingMove = '));
    });

    test('the banner shows above the body while a move is armed', () {
      expect(screen, contains('MoveDestBanner('));
      expect(screen, contains('_confirmPendingMove()'));
    });

    test('the app bar has a New folder action', () {
      expect(screen, contains('_createFolderHere()'));
      expect(screen, contains('_canCreateFolder'));
    });

    test('rename validates the name before calling native', () {
      expect(screen, contains('fileNameError('));
      expect(screen, contains('renameFile('));
      expect(screen, contains('moveFiles('));
    });
  });
}