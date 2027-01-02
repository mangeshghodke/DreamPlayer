import 'package:flutter_test/flutter_test.dart';
import 'package:dream_player/services/tmdb_client.dart';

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
}
