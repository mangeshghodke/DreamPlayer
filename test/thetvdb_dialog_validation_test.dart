import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/credential_dialogs.dart';
import 'package:dream_player/services/the_tvdb_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('dreamplayer/the_tvdb_credentials');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'read':
          return <String, dynamic>{'apiKey': null, 'pin': null};
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> openDialog(
    WidgetTester tester, {
    required TheTvdbClient Function() clientFactory,
  }) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            onPressed: () => showTheTvdbCredentialsDialog(
              ctx,
              currentKey: '',
              currentPin: '',
              clientFactory: clientFactory,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('valid key: spinner, green check, saved, dialog closes',
      (tester) async {
    var logins = 0;
    final gate = Completer<void>();
    TheTvdbClient clientFactory() => TheTvdbClient(
          transport: (request) async {
            logins++;
            expect(request.uri.path, endsWith('/login'));
            final body = jsonDecode(request.body ?? '{}') as Map<String, dynamic>;
            expect(body['apikey'], 'my-key');
            expect(body['pin'], '1234');
            await gate.future;
            return const TheTvdbResponse(
              statusCode: 200,
              body: '{"data":{"token":"tok"}}',
            );
          },
        );
    await openDialog(tester, clientFactory: clientFactory);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'my-key');
    await tester.enterText(fields.at(1), '1234');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(logins, 1);
    // The default store is the singleton that owns the saved credentials -
    // assert through it (its getters are not affected by the per-instance
    // SharedPreferences cache going stale across setMockInitialValues).
    expect(TheTvdbClient.defaultCredentialStore.apiKey, 'my-key');
    expect(TheTvdbClient.defaultCredentialStore.pin, '1234');

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    // Flush the 400 ms controller-dispose delay (kept from the old dialog).
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('invalid key: dialog stays open and nothing is saved',
      (tester) async {
    await TheTvdbClient.defaultCredentialStore
        .save(apiKey: 'seed-key', pin: '0000');
    TheTvdbClient clientFactory() => TheTvdbClient(
          transport: (request) async => const TheTvdbResponse(
            statusCode: 401,
            body: '{"status":"failure"}',
          ),
        );
    await openDialog(tester, clientFactory: clientFactory);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'bad-key');
    await tester.enterText(fields.at(1), '1234');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    // The rejected credentials were not saved - the store still holds the seed.
    expect(TheTvdbClient.defaultCredentialStore.apiKey, 'seed-key');
  });

  testWidgets('empty key saves and closes without a login call',
      (tester) async {
    var logins = 0;
    await TheTvdbClient.defaultCredentialStore
        .save(apiKey: 'old-key', pin: '1111');
    expect(TheTvdbClient.defaultCredentialStore.isConfigured, isTrue);
    TheTvdbClient clientFactory() => TheTvdbClient(
          transport: (request) async {
            logins++;
            return const TheTvdbResponse(statusCode: 200, body: '{}');
          },
        );
    await openDialog(tester, clientFactory: clientFactory);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), '9999');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(logins, 0);
    expect(find.byType(AlertDialog), findsNothing);
    // An empty key clears the stored credentials (save short-circuits to
    // clear when the key is empty).
    expect(TheTvdbClient.defaultCredentialStore.isConfigured, isFalse);
    expect(TheTvdbClient.defaultCredentialStore.apiKey, isNull);
    // Flush the 400 ms controller-dispose delay (kept from the old dialog).
    await tester.pump(const Duration(milliseconds: 400));
  });
}
