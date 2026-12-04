import 'fake_http_client.dart';

import 'package:dream_player/services/aniskip_store.dart';
import 'package:dream_player/services/introdb_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Cache semantics of theintrodb.org (issue #75): a 404 `no_submissions` is a
/// definitive "the community has nothing here" and may be cached as the
/// negative, but a rate limit (429) or a dead network is NOT an answer - it
/// used to write the same negative, which permanently disabled the skip pill
/// for every episode whose first lookup happened while offline or throttled.
void main() {
  group('mediaSegments caching (issue #75 poisoning fix)', () {
    test('404 no_submissions caches the negative', () async {
      SharedPreferences.setMockInitialValues({});
      final c = IntroDbClient(
          httpClient: FakeHttpClient(
              (m, u) => (status: 404, body: '{"code":"no_submissions"}')));
      expect(await c.mediaSegments(tmdbId: 1399, season: 2, episode: 3),
          isEmpty);
      final k = 'introdb:ep:tmdb:1399:S02E03';
      expect((await AniskipStore.cached(k))!.found, isFalse);
    });

    test('429 rate limit returns null and caches nothing', () async {
      SharedPreferences.setMockInitialValues({});
      final c = IntroDbClient(
          httpClient: FakeHttpClient(
              (m, u) => (status: 429, body: '{"error":"Rate limit exceeded"}')));
      expect(await c.mediaSegments(tmdbId: 1399, season: 2, episode: 3),
          isNull);
      expect(await AniskipStore.cached('introdb:ep:tmdb:1399:S02E03'),
          isNull);
    });

    test('500 server error returns null and caches nothing', () async {
      SharedPreferences.setMockInitialValues({});
      final c = IntroDbClient(
          httpClient:
              FakeHttpClient((m, u) => (status: 500, body: '{"error":"..."}')));
      expect(await c.mediaSegments(tmdbId: 1399, season: 2, episode: 3),
          isNull);
      expect(await AniskipStore.cached('introdb:ep:tmdb:1399:S02E03'),
          isNull);
    });

    test('transport failure returns null and caches nothing', () async {
      SharedPreferences.setMockInitialValues({});
      final c = IntroDbClient(httpClient: const ThrowingHttpClient());
      expect(await c.mediaSegments(tmdbId: 1399), isNull);
      expect(await AniskipStore.cached('introdb:movie:tmdb:1399'), isNull);
    });

    test('a 200 with data parses and caches', () async {
      // measured live 2026-11-05, Game of Thrones S01E01
      SharedPreferences.setMockInitialValues({});
      final c = IntroDbClient(
          httpClient: FakeHttpClient((m, u) => (
                status: 200,
                body:
                    '{"tvdb_id":121361,"type":"tv","season":1,"episode":1,"intro":[{"start_ms":446150,"end_ms":545184}],"credits":[{"start_ms":3630331,"end_ms":null}]}'
              )));
      final segs = await c.mediaSegments(tmdbId: 1399, season: 1, episode: 1);
      // intro + credits (a null credits end means "to the end of the file")
      expect(segs!.length, 2);
      expect(segs.first.startMs, 446150);
      expect(segs.first.endMs, 545184);
      expect(segs.last.kind.name, 'credits');
      expect(await AniskipStore.cached('introdb:ep:tmdb:1399:S01E01'),
          isNotNull);
    });
  });
}