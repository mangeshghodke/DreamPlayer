import 'fake_http_client.dart';

import 'package:dream_player/services/aniskip_store.dart';
import 'package:dream_player/services/introdb_app_client.dart';
import 'package:dream_player/services/tmdb_client.dart';
import 'package:dream_player/utils/skip_segments.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// api.introdb.app (measured live 2026-12-04): a second community skip-timestamp
/// source whose READS are not rate-limited, keyed by IMDb id. It never 404s -
/// an all-null segment set is its "nobody timed this" answer - and its
/// coverage complements theintrodb.org per segment kind (Game of Thrones S01E01
/// has its intro only on .org and its outro only here), so the two are merged
/// per kind rather than replacing each other.
///
/// The IMDb id is bridged from the TMDB id with ONE
/// `/tv|/movie/{id}/external_ids` call per show, cached like AniSkip's MAL id.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // the store memo outlives a prefs reset, so each case starts clean
    AniskipStore.resetForTest();
  });

  group('parseSegmentsResponse (live bodies, 2026-12-04)', () {
    test('outro maps to credits, intro and recap stay null', () {
      final segs = IntroDbAppClient.parseSegmentsResponse(
          '{"imdb_id":"tt0944947","outro":{"start_ms":3631500,"end_ms":3699500,'
          '"confidence":1},"intro":null,"recap":null,"post_credits":null}');
      expect(segs.single.kind, SkipSegmentKind.credits);
      expect(segs.single.startMs, 3631500);
      expect(segs.single.endMs, 3699500);
    });

    test('intro with start_ms 0 maps to an intro segment', () {
      // The Office S02E01
      final segs = IntroDbAppClient.parseSegmentsResponse(
          '{"intro":{"start_ms":0,"end_ms":31000},'
          '"outro":{"start_ms":1228000,"end_ms":1268000}}');
      expect(segs.length, 2);
      expect(segs.first.kind, SkipSegmentKind.intro);
      expect(segs.first.startMs, 0);
      expect(segs.last.kind, SkipSegmentKind.credits);
    });

    test('recap maps to recap', () {
      final segs = IntroDbAppClient.parseSegmentsResponse(
          '{"recap":{"start_ms":1000,"end_ms":45000}}');
      expect(segs.single.kind, SkipSegmentKind.recap);
    });

    test('post_credits is a second credits segment', () {
      final segs = IntroDbAppClient.parseSegmentsResponse(
          '{"outro":{"start_ms":100,"end_ms":200},'
          '"post_credits":{"start_ms":300,"end_ms":400}}');
      expect(segs.where((s) => s.kind == SkipSegmentKind.credits).length, 2);
    });

    test('all-null body yields no segments', () {
      expect(
          IntroDbAppClient.parseSegmentsResponse(
              '{"intro":null,"recap":null,"outro":null,"post_credits":null}'),
          isEmpty);
    });

    test('a segment with a null end is dropped', () {
      expect(
          IntroDbAppClient.parseSegmentsResponse(
              '{"outro":{"start_ms":100,"end_ms":null}}'),
          isEmpty);
    });

    test('a null start_ms defaults to 0 (like theintrodb.org)', () {
      final segs = IntroDbAppClient.parseSegmentsResponse(
          '{"intro":{"start_ms":null,"end_ms":30000}}');
      expect(segs.single.startMs, 0);
      expect(segs.single.endMs, 30000);
    });

    test('garbage yields no segments', () {
      expect(IntroDbAppClient.parseSegmentsResponse('not json'), isEmpty);
    });
  });

  group('mediaSegments caching', () {
    test('all-null 200 is a cached negative and the bridge id is cached',
        () async {
      // a TMDB key entered in Settings - the bridge resolves exactly like the
      // rest of the app does (prefs first, then the build-time define)
      SharedPreferences.setMockInitialValues(
          {'dreamplayer.tmdbApiKey': 'test-key'});
      final c = IntroDbAppClient(
          httpClient: FakeHttpClient((m, u) => switch (u.host) {
                'api.themoviedb.org' =>
                  (status: 200, body: '{"imdb_id":"tt0944947"}'),
                _ => (
                    status: 200,
                    body:
                        '{"intro":null,"recap":null,"outro":null,"post_credits":null,"no_intro":false}'
                  )
              }));
      final r = await c.mediaSegments(
          tmdbTvId: 1399,
          providerKey: 'tmdb:tv:1399',
          kind: TmdKind.tv,
          season: 2,
          episode: 3);
      expect(r, isEmpty);
      expect(
          (await AniskipStore.cached('introdbapp:ep:imdb:tt0944947:S02E03'))!
              .found,
          isFalse);
      // the bridge id is cached, so the next lookup makes no TMDB call
      expect(await AniskipStore.cachedImdbId('introdbapp:imdb:tmdb:tv:1399'),
          'tt0944947');
    });

    test('transport failure returns null and writes nothing', () async {
      SharedPreferences.setMockInitialValues({});
      await AniskipStore.saveImdbId('introdbapp:imdb:tmdb:tv:1399',
          'tt0944947');
      final c = IntroDbAppClient(httpClient: const ThrowingHttpClient());
      expect(
          await c.mediaSegments(
              tmdbTvId: 1399,
              providerKey: 'tmdb:tv:1399',
              kind: TmdKind.tv,
              season: 2,
              episode: 3),
          isNull);
      expect(await AniskipStore.cached('introdbapp:ep:imdb:tt0944947:S02E03'),
          isNull);
    });

    test('a cached episode makes no network request', () async {
      SharedPreferences.setMockInitialValues({});
      // both caches warm: the bridged IMDb id and the episode segments, so no
      // request of any kind is needed
      await AniskipStore.saveImdbId(
          'introdbapp:imdb:tmdb:tv:1399', 'tt0903746');
      await AniskipStore.save(
          'introdbapp:ep:imdb:tt0903746:S01E01',
          [
            SkipSegment(startMs: 0, endMs: 31000, kind: SkipSegmentKind.intro)
          ]);
      final c = IntroDbAppClient(httpClient: const ThrowingHttpClient());
      final r = await c.mediaSegments(
          tmdbTvId: 1399,
          providerKey: 'tmdb:tv:1399',
          kind: TmdKind.tv,
          season: 1,
          episode: 1);
      expect(r!.single.kind, SkipSegmentKind.intro);
    });

    test('a non-TMDB provider has no IMDb bridge and is skipped', () async {
      SharedPreferences.setMockInitialValues({});
      final c = IntroDbAppClient(httpClient: const ThrowingHttpClient());
      expect(
          await c.mediaSegments(
              tmdbTvId: 604629,
              providerKey: 'external:movie:avdb:604629',
              kind: TmdKind.movie),
          isNull);
    });
  });
}
