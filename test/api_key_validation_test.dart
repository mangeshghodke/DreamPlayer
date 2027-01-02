import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
