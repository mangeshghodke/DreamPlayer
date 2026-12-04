import 'dart:io';

import 'fake_http_client.dart';

import 'package:dream_player/services/aniskip_client.dart';
import 'package:dream_player/services/aniskip_store.dart';
import 'package:dream_player/services/introdb_client.dart';
import 'package:dream_player/services/introdb_app_client.dart';
import 'package:dream_player/services/skip_segment_prefetch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The folder-scoped prefetch (issue #75): after an episode resolves online,
/// the rest of the folder's episodes have their skip segments fetched too, so
/// an OFFLINE play of any of them still shows the pill.
///
/// The service is sequential and source-ordered (.app, .org, AniSkip - the
/// same chain the player merges), and the only signal available for "we are
/// offline" is every source answering null, which is also when it must stop.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // the store memo outlives a prefs reset (that is the point of it), so a
    // case that starts from an empty cache must clear it explicitly
    AniskipStore.resetForTest();
  });

  const providerKey = 'tmdb:tv:1399';
  const bridgeKey = 'introdbapp:imdb:$providerKey';

  /// Seeds every cache a lookup needs: the bridged IMDb id, the .app episode
  /// key, the .org episode key, the AniSkip MAL id and the AniSkip episode
  /// key - all as negatives, which are ANSWERS (a definitive "nothing to
  /// skip"), not failures.
  Future<void> seedEpisode(int episode, {String imdbId = 'tt1399'}) async {
    await AniskipStore.saveImdbId(bridgeKey, imdbId);
    await AniskipStore.save('introdbapp:ep:imdb:$imdbId:S01E${_pad(episode)}',
        null);
    await AniskipStore.save('introdb:ep:tmdb:1399:S01E${_pad(episode)}', null);
    await AniskipStore.saveMalId(AniskipStore.malKey(providerKey), 21);
    await AniskipStore.save(AniskipStore.episodeKey(1399, 1, episode), null);
  }

  test('every source cached: zero network requests, both episodes done',
      () async {
    SharedPreferences.setMockInitialValues({});
    await seedEpisode(2);
    await seedEpisode(3);
    var calls = 0;
    FakeHttpClient counting() => FakeHttpClient((m, u) {
          calls++;
          throw const SocketException('should never be called');
        });
    await SkipSegmentPrefetch.season(
      tmdbTvId: 1399,
      providerKey: providerKey,
      title: 'Game of Thrones',
      season: 1,
      episodes: const [2, 3],
      appClient: IntroDbAppClient(httpClient: counting()),
      orgClient: IntroDbClient(httpClient: counting()),
      aniskipClient: AniskipClient(httpClient: counting()),
    );
    expect(calls, 0);
  });

  test('offline stops the run after the first unanswered episode', () async {
    SharedPreferences.setMockInitialValues({});
    // the IMDb bridge is warm, so episode 2 really reaches the network
    await AniskipStore.saveImdbId(bridgeKey, 'tt1399');
    var appCalls = 0;
    final app = IntroDbAppClient(
        httpClient: FakeHttpClient((m, u) {
      appCalls++;
      throw const SocketException('offline');
    }));
    await SkipSegmentPrefetch.season(
      tmdbTvId: 1399,
      providerKey: providerKey,
      title: 'Game of Thrones',
      season: 1,
      episodes: const [2, 3, 4],
      appClient: app,
      orgClient: IntroDbClient(httpClient: const ThrowingHttpClient()),
      aniskipClient: AniskipClient(httpClient: const ThrowingHttpClient()),
    );
    // one episode attempted, one request - episode 3 was never asked
    expect(appCalls, 1);
    expect(await AniskipStore.cached('introdb:ep:tmdb:1399:S01E03'), isNull);
  });

  test('a 429 mid-run does not poison and does not stop the run', () async {
    SharedPreferences.setMockInitialValues({});
    await AniskipStore.saveImdbId(bridgeKey, 'tt1399');
    // TheIntroDB rate-limits episode 2 (the ~30/window anonymous budget) and
    // answers episode 3 normally: no negative may be written for 2, and the
    // run must continue to 3.
    final org = IntroDbClient(
        httpClient: FakeHttpClient((m, u) {
      final episode = u.queryParameters['episode'];
      if (episode == '2') {
        return (status: 429, body: '{"error":"Rate limit exceeded"}');
      }
      return (
        status: 200,
        body:
            '{"type":"tv","season":1,"episode":3,"intro":[{"start_ms":1000,"end_ms":50000}]}'
      );
    }));
    await SkipSegmentPrefetch.season(
      tmdbTvId: 1399,
      providerKey: providerKey,
      title: 'Game of Thrones',
      season: 1,
      episodes: const [2, 3],
      // .app answers episode 2 ("nobody timed this"), then goes offline -
      // so episode 2 has one answering source and the run continues.
      appClient: IntroDbAppClient(
          httpClient: FakeHttpClient((m, u) {
        if (u.queryParameters['episode'] == '2') {
          return (
            status: 200,
            body:
                '{"intro":null,"recap":null,"outro":null,"post_credits":null}'
          );
        }
        throw const SocketException('offline');
      })),
      orgClient: org,
      aniskipClient: AniskipClient(httpClient: const ThrowingHttpClient()),
    );
    // episode 2: rate-limited on .org, nothing cached - a later play re-asks
    expect(await AniskipStore.cached('introdb:ep:tmdb:1399:S01E02'), isNull);
    // episode 3: the answer landed
    expect(
        (await AniskipStore.cached('introdb:ep:tmdb:1399:S01E03'))!.found,
        isTrue);
  });

  test('a definitive negative keeps the run going to the next episode',
      () async {
    SharedPreferences.setMockInitialValues({});
    await AniskipStore.saveImdbId(bridgeKey, 'tt1399');
    // api.introdb.app answers "nobody timed this" for episode 2 (a cached
    // ANSWER), then the network dies - episode 3 must never be asked, but
    // episode 2 must not have stopped the run either.
    final app = IntroDbAppClient(
        httpClient: FakeHttpClient((m, u) {
      final episode = u.queryParameters['episode'];
      if (episode == '2') {
        return (
          status: 200,
          body:
              '{"intro":null,"recap":null,"outro":null,"post_credits":null,"no_intro":false}'
        );
      }
      throw const SocketException('offline');
    }));
    await SkipSegmentPrefetch.season(
      tmdbTvId: 1399,
      providerKey: providerKey,
      title: 'Game of Thrones',
      season: 1,
      episodes: const [2, 3],
      appClient: app,
      orgClient: IntroDbClient(httpClient: const ThrowingHttpClient()),
      aniskipClient: AniskipClient(httpClient: const ThrowingHttpClient()),
    );
    // episode 2's "nothing to skip" is cached - the run continued past it
    expect(
        (await AniskipStore.cached('introdbapp:ep:imdb:tt1399:S01E02'))!.found,
        isFalse);
    // episode 3 was attempted and left the cache untouched
    expect(await AniskipStore.cached('introdbapp:ep:imdb:tt1399:S01E03'),
        isNull);
  });
}

String _pad(int episode) => episode.toString().padLeft(2, '0');
