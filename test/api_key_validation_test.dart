import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/credential_dialogs.dart';
import 'package:dream_player/services/tmdb_client.dart';
import 'package:dream_player/widgets/api_key_status_icon.dart';

void main() {
  group('TmdApi.validateKey', () {
    test('200 returns true and calls /configuration with the key', () async {
      Uri? seen;
      final api = TmdApi(
        apiKey: 'test',
        transport: (uri) async {
          seen = uri;
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      expect(await api.validateKey('mykey'), isTrue);
      expect(seen!.path, '/3/configuration');
      expect(seen!.queryParameters['api_key'], 'mykey');
    });

    test('401 returns false', () async {
      final api = TmdApi(
        apiKey: 'test',
        transport: (uri) async =>
            const TmdTransportResponse(statusCode: 401, body: '{}'),
      );
      expect(await api.validateKey('bad-key'), isFalse);
    });

    test('500 throws TmdException', () async {
      final api = TmdApi(
        apiKey: 'test',
        transport: (uri) async =>
            const TmdTransportResponse(statusCode: 500, body: '{}'),
      );
      await expectLater(api.validateKey('any'), throwsA(isA<TmdException>()));
    });

    test('transport error propagates', () async {
      final api = TmdApi(
        apiKey: 'test',
        transport: (uri) async => throw Exception('offline'),
      );
      await expectLater(api.validateKey('any'), throwsException);
    });
  });

  group('ApiKeyStatusIcon', () {
    testWidgets('none renders nothing, loading a spinner, verified a green check',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: ApiKeyStatusIcon(ApiKeyStatus.none)),
      ));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(Icon), findsNothing);

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: ApiKeyStatusIcon(ApiKeyStatus.loading)),
      ));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: ApiKeyStatusIcon(ApiKeyStatus.verified)),
      ));
      final icon = tester.widget<Icon>(find.byType(Icon));
      expect(icon.icon, Icons.check_circle);
      expect(icon.color, Colors.greenAccent);
    });
  });

  group('TMDB key dialog validation', () {
    Future<void> openDialog(WidgetTester tester,
        {required TmdApi api, String currentKey = ''}) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => showTmdbApiKeyDialog(ctx, currentKey, api: api),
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
      final gate = Completer<void>();
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async {
          await gate.future;
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), 'a' * 32);
      await tester.tap(find.text('Save'));
      await tester.pump();

      // In flight: suffix spinner shown, Save disabled (no double-submit).
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final saveButton = tester.widget<TextButton>(find.ancestor(
          of: find.text('Save'), matching: find.byType(TextButton)));
      expect(saveButton.onPressed, isNull);

      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(TmdApi.prefsKey), 'a' * 32);

      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      // Flush the 400 ms controller-dispose delay (kept from the old dialog).
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('401 key: error shown, dialog stays, key not saved',
        (tester) async {
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async =>
            const TmdTransportResponse(statusCode: 401, body: '{}'),
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), 'b' * 32);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('Invalid API key'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(TmdApi.prefsKey), isNull);
    });

    testWidgets('network error shows the connection message, not invalid key',
        (tester) async {
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async => throw Exception('offline'),
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), 'e' * 32);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text("Couldn't verify - check your connection"),
          findsOneWidget);
      expect(find.text('Invalid API key'), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('empty/whitespace key clears and closes without calling TMDB',
        (tester) async {
      var calls = 0;
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async {
          calls++;
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      await openDialog(tester, api: api, currentKey: 'a' * 32);
      await tester.enterText(find.byType(TextField), '   ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(calls, 0);
      expect(find.byType(AlertDialog), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(TmdApi.prefsKey), isNull);
    });

    testWidgets('key is trimmed before validation and saving', (tester) async {
      String? sentKey;
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async {
          sentKey = uri.queryParameters['api_key'];
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), '  ${'c' * 32}  ');
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.pump();
      expect(sentKey, 'c' * 32);
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      // Flush the 400 ms controller-dispose delay (kept from the old dialog).
      await tester.pump(const Duration(milliseconds: 400));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(TmdApi.prefsKey), 'c' * 32);
    });

    testWidgets('dismissing the dialog mid-verification causes no error',
        (tester) async {
      final gate = Completer<void>();
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async {
          await gate.future;
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), 'd' * 32);
      await tester.tap(find.text('Save'));
      await tester.pump();
      // Tap the barrier while the check is in flight.
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      gate.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      // Flush the 400 ms controller-dispose delay (kept from the old dialog).
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
    });
  });
}
