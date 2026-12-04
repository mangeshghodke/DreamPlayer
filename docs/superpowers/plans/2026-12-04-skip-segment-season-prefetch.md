# Skip Segment Season Prefetch + Offline-Safe Caching Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Offline playback of any episode in a locally-stored series shows the skip pill, not just the one episode once played online (issue #75).

**Architecture:** Three community sources per episode (new `api.introdb.app` first, the existing `api.theintrodb.org` second, AniSkip third) merged per segment kind with first-source-wins; a folder-scoped sequential prefetch runs when an episode resolves online; failed lookups never write cache entries.

**Tech Stack:** Flutter/Dart, shared_preferences cache (`AniskipStore`), dart:io HttpClient, TMDB external_ids bridge.

**Spec:** `docs/superpowers/specs/2026-12-04-skip-segment-season-prefetch-design.md`

## Global Constraints

- Single hyphens only in all prose (AGENTS.md writing conventions); no em-dashes.
- Every behavior change is pinned by a test; `flutter test` + `flutter analyze` green before each commit that changes product code.
- Android JVM tests (`./gradlew :app:testDebugUnitTest`) and `python3 tool/ios_native_check.py` green where they touch native code (this plan is Dart-only, so neither should change).
- `/segments` on api.introdb.app never 404s: an all-null segment set IS the negative answer; a transport failure is the only "no answer".
- No new Settings rows, no new user-facing chrome (user decision 2026-12-04).

## Review Focus

- Offline first play of an uncached episode: must not cache a negative and must not spend timeouts on siblings (Tasks 2, 3, 4, 6).
- A 429 from theintrodb.org mid-prefetch: no poisoning, the run continues, the pill still works from the other sources (Tasks 3, 6).
- A folder mixing seasons, extras and non-episode files: only same-season siblings prefetched (Task 1).
- Jellyfin siblings (structured season/episode numbers, titles without `SxxEyy`): structured fields win over name parsing (Task 1).
- Re-opening the same episode: zero network requests, latch + cache both no-op (Tasks 5, 6).

---

### Task 1: Pure sibling-episode selection helper

**Files:**
- Create: `lib/utils/skip_segment_prefetch.dart`
- Test: `test/skip_segment_prefetch_test.dart`

**Interfaces:**
- Consumes: `ParsedFileName.parse` / `seasonWithFallback` from `lib/services/tmdb_client.dart` (import it the way `lib/utils/episode_label.dart` does).
- Produces: `typedef SkipSibling = ({String name, int? seasonNumber, int? episodeNumber});` and `List<int> episodeNumbersForPrefetch({required List<SkipSibling> siblings, required int currentSeason, required int currentEpisode, int? folderSeason})`.

- [ ] **Step 1: Write the failing test**

```dart
// test/skip_segment_prefetch_test.dart
test('parses SxxEyy names, excludes the current episode, sorts', () {
  expect(
    episodeNumbersForPrefetch(
      siblings: [
        (name: 'Show S01E01.mkv', seasonNumber: null, episodeNumber: null),
        (name: 'Show S01E02.mkv', seasonNumber: null, episodeNumber: null),
        (name: 'Show S01E10.mkv', seasonNumber: null, episodeNumber: null),
      ],
      currentSeason: 1, currentEpisode: 1, folderSeason: 1,
    ),
    [2, 10],
  );
});
test('structured Jellyfin numbers win over the name', () {
  expect(
    episodeNumbersForPrefetch(
      siblings: [(name: 'Pilot', seasonNumber: 1, episodeNumber: 1),
                 (name: 'Deep Throat', seasonNumber: 1, episodeNumber: 2)],
      currentSeason: 1, currentEpisode: 1, folderSeason: null,
    ),
    [2],
  );
});
test('anime [01] folders use folderSeason as the season', () {
  expect(
    episodeNumbersForPrefetch(
      siblings: [(name: 'Show [01].mkv', seasonNumber: null, episodeNumber: null),
                 (name: 'Show [02].mkv', seasonNumber: null, episodeNumber: null)],
      currentSeason: 3, currentEpisode: 1, folderSeason: 3,
    ),
    [2],
  );
});
test('other seasons and non-episode files are excluded', () {
  expect(
    episodeNumbersForPrefetch(
      siblings: [(name: 'Show S02E01.mkv', seasonNumber: null, episodeNumber: null),
                 (name: 'Show S01E05.mkv', seasonNumber: null, episodeNumber: null),
                 (name: 'behind-the-scenes.mkv', seasonNumber: null, episodeNumber: null)],
      currentSeason: 1, currentEpisode: 5, folderSeason: 1,
    ),
    isEmpty,
  );
});
test('duplicates collapse and the current episode never appears twice', () {
  expect(
    episodeNumbersForPrefetch(
      siblings: [(name: 'Show S01E01.mkv', seasonNumber: null, episodeNumber: null),
                 (name: 'Show S01E01.mkv', seasonNumber: null, episodeNumber: null),
                 (name: 'Show S01E01 1080p.mkv', seasonNumber: null, episodeNumber: null)],
      currentSeason: 1, currentEpisode: 1, folderSeason: 1,
    ),
    isEmpty,
  );
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/skip_segment_prefetch_test.dart`
Expected: FAIL - `episodeNumbersForPrefetch` undefined.

- [ ] **Step 3: Implement the helper in `lib/utils/skip_segment_prefetch.dart`**

`episodeNumbersForPrefetch` iterates siblings: for each, take `seasonNumber`/`episodeNumber` when both are non-null and `> 0`, otherwise `ParsedFileName.parse(name)` and require `isEpisode && episode > 0`; the season is the structured `seasonNumber` else `parsed.seasonWithFallback(folderSeason)`. Keep only siblings whose season equals `currentSeason`, drop `currentEpisode`, drop `<= 0`. Return `((numbers..toSet().toList()..sort())`. No IO, no Flutter imports.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/skip_segment_prefetch_test.dart`
Expected: PASS (5 tests).

- [ ] **Step 5: Commit**

```bash
git add lib/utils/skip_segment_prefetch.dart test/skip_segment_prefetch_test.dart
git commit -m "feat(skip): pure sibling-episode selection for the season prefetch"
```

---

### Task 2: AniSkip transport failure must not poison the cache

**Files:**
- Create: `test/fake_http_client.dart`
- Modify: `lib/services/aniskip_client.dart` (`segmentsForEpisode`, `resolveMalId`)
- Test: `test/aniskip_test.dart`

**Interfaces:**
- Consumes: `AniskipStore.cached` / `.save` / `.saveMalId` / `.cachedMalId` (existing).
- Produces: `segmentsForEpisode` keeps its public signature; a private failure signal (private record `({int? id, bool failed})` returned by a private `_resolveMalId`, with the public `resolveMalId` delegating and returning just the id) so existing callers/tests are untouched.

- [ ] **Step 1: Write the failing tests**

```dart
// test/fake_http_client.dart - one stub for every client test in this plan.
// `implements HttpClient` + noSuchMethod covers the untouched members; only
// the members production code calls are implemented, which the three clients
// in this plan exercise exactly as: getUrl(Uri) -> HttpClientRequest,
// postUrl(Uri) -> HttpClientRequest, request.write(String),
// request.headers.set(...) / .contentType = ..., request.close() ->
// HttpClientResponse, response.statusCode, response.transform(utf8.decoder)
// -> Stream<String>, client.close(force: true).
// `respond` switches on method + url host so one stub can serve both
// api.introdb.app and api.themoviedb.org in the same call chain.
class FakeHttpClient implements HttpClient {
  FakeHttpClient(this.respond); // respond: (String method, Uri url) => ({int status, String body}) or throw
}
class ThrowingHttpClient implements HttpClient {
  // every method throws const SocketException('offline')
}
```

```dart
// test/aniskip_test.dart - new group at the end
group('segmentsForEpisode caching (issue #75 poisoning fix)', () {
  test('transport failure returns null and writes no cache entry', () async {
    SharedPreferences.setMockInitialValues({});
    final client = AniskipClient(httpClient: ThrowingHttpClient());
    final r = await client.segmentsForEpisode(
      tmdbTvId: 1399, providerKey: 'tmdb:tv:1399', title: 'Game of Thrones',
      season: 2, episode: 3);
    expect(r, isNull);
    expect(await AniskipStore.cached(AniskipStore.episodeKey(1399, 2, 3)), isNull);
  });

  test('definitive absence (not an anime) caches the negative', () async {
    SharedPreferences.setMockInitialValues({});
    final client = AniskipClient(httpClient: FakeHttpClient((m, u) =>
        (status: 200, body: '{"data":{"Page":{"media":[]}}}')));
    final r = await client.segmentsForEpisode(
      tmdbTvId: 1399, providerKey: 'tmdb:tv:1399', title: 'Game of Thrones',
      season: 2, episode: 3);
    expect(r, isEmpty);
    final c = await AniskipStore.cached(AniskipStore.episodeKey(1399, 2, 3));
    expect(c!.found, isFalse);
  });

  test('a cached episode performs no network request', () async {
    SharedPreferences.setMockInitialValues({});
    await AniskipStore.saveMalId(AniskipStore.malKey('tmdb:tv:21'), 21);
    await AniskipStore.save(AniskipStore.episodeKey(21, 1, 1),
        [SkipSegment(startMs: 0, endMs: 1000, kind: SkipSegmentKind.intro)]);
    final client = AniskipClient(httpClient: ThrowingHttpClient());
    final r = await client.segmentsForEpisode(
      tmdbTvId: 21, providerKey: 'tmdb:tv:21', title: 'One Piece',
      season: 1, episode: 1);
    expect(r!.single.kind, SkipSegmentKind.intro);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/aniskip_test.dart`
Expected: FAIL - first test fails because a transport failure currently writes the negative (the MAL bridge returns null and `segmentsForEpisode` saves it); `ThrowingHttpClient` undefined.

- [ ] **Step 3: Implement**

Add the private `_MalResult` record and `_resolveMalId`; `resolveMalId` delegates to it and returns `res.id`. In `segmentsForEpisode`: if `res.failed` return null with NO store write; if `res.id == null` keep `AniskipStore.save(key, null)` (definitive absence); otherwise `fetchSkipTimes` and save as today. Leave `fetchSkipTimes` and `parseAniListMalId` untouched.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/aniskip_test.dart`
Expected: PASS (all groups, existing ones unchanged).

- [ ] **Step 5: Commit**

```bash
git add test/fake_http_client.dart lib/services/aniskip_client.dart test/aniskip_test.dart
git commit -m "fix(skip): an offline AniSkip lookup no longer caches a false negative"
```

---

### Task 3: theintrodb.org non-200 must not poison the cache

**Files:**
- Modify: `lib/services/introdb_client.dart` (`mediaSegments`)
- Test: `test/introdb_client_test.dart` (new)

**Interfaces:**
- Consumes: `AniskipStore` (existing), `FakeHttpClient` / `ThrowingHttpClient` from Task 2.
- Produces: `IntroDbClient.mediaSegments` unchanged signature; 404 still caches the negative; any other non-200 and any transport failure return null with no write.

- [ ] **Step 1: Write the failing tests**

```dart
// test/introdb_client_test.dart
group('mediaSegments caching (issue #75 poisoning fix)', () {
  test('404 no_submissions caches the negative', () async {
    SharedPreferences.setMockInitialValues({});
    final c = IntroDbClient(httpClient: FakeHttpClient((m, u) =>
        (status: 404, body: '{"code":"no_submissions"}')));
    expect(await c.mediaSegments(tmdbId: 1399, season: 2, episode: 3), isEmpty);
    final k = 'introdb:ep:tmdb:1399:S02E03';
    expect((await AniskipStore.cached(k))!.found, isFalse);
  });

  test('429 rate limit returns null and caches nothing', () async {
    SharedPreferences.setMockInitialValues({});
    final c = IntroDbClient(httpClient: FakeHttpClient((m, u) =>
        (status: 429, body: '{"error":"Rate limit exceeded"}')));
    expect(await c.mediaSegments(tmdbId: 1399, season: 2, episode: 3), isNull);
    expect(await AniskipStore.cached('introdb:ep:tmdb:1399:S02E03'), isNull);
  });

  test('transport failure returns null and caches nothing', () async {
    SharedPreferences.setMockInitialValues({});
    final c = IntroDbClient(httpClient: ThrowingHttpClient());
    expect(await c.mediaSegments(tmdbId: 1399), isNull);
    expect(await AniskipStore.cached('introdb:movie:tmdb:1399'), isNull);
  });

  test('a 200 with data parses and caches', () async {
    // measured live 2026-11-05, GoT S01E01
    SharedPreferences.setMockInitialValues({});
    final c = IntroDbClient(httpClient: FakeHttpClient((m, u) =>
        (status: 200, body: '{"tvdb_id":121361,"type":"tv","season":1,"episode":1,'
            '"intro":[{"start_ms":446150,"end_ms":545184}],'
            '"credits":[{"start_ms":3630331,"end_ms":null}]}')));
    final segs = await c.mediaSegments(tmdbId: 1399, season: 1, episode: 1);
    expect(segs!.single.startMs, 446150);
    expect((await AniskipStore.cached('introdb:ep:tmdb:1399:S01E01'))!.segments, isNotEmpty);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/introdb_client_test.dart`
Expected: FAIL - the 429 and transport tests fail because those branches write a negative today.

- [ ] **Step 3: Implement**

In `mediaSegments`: the `res.statusCode != 200` branch returns null WITHOUT `AniskipStore.save`; the 404 branch keeps the negative write; the catch branch is unchanged. Everything else (key format, `IntroDbKeyStore` auth header, `parseMediaResponse`) stays.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/introdb_client_test.dart`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add lib/services/introdb_client.dart test/introdb_client_test.dart
git commit -m "fix(skip): a 429 from theintrodb.org no longer caches a false negative"
```

---

### Task 4: New source `IntroDbAppClient` (api.introdb.app)

**Files:**
- Create: `lib/services/introdb_app_client.dart`
- Modify: `lib/services/aniskip_store.dart` (add the two key helpers)
- Test: `test/introdb_app_client_test.dart`

**Interfaces:**
- Consumes: `AniskipStore` (this task adds `episodeKeyByImdb(String imdbId, int season, int episode)`, `movieKeyByImdb(String imdbId)`, `imdbBridgeKey(String providerKey)` producing `introdbapp:ep:imdb:<id>:S<ss>E<ee>`, `introdbapp:movie:imdb:<id>`, `introdbapp:imdb:<providerKey>`, plus the string-valued bridge pair `Future<String?> cachedImdbId(String bridgeKey)` / `Future<void> saveImdbId(String bridgeKey, String imdbId)` - the existing int-oriented `saveMalId` cannot hold `tt0944947`), the TMDB key from `lib/config/tmdb_api_key.dart`, `FakeHttpClient` from Task 2.
- Produces:
  - `class IntroDbAppClient { IntroDbAppClient({HttpClient? httpClient}); static const String baseUrl = 'https://api.introdb.app'; static List<SkipSegment> parseSegmentsResponse(String body); Future<String?> resolveImdbId({required int tmdbId, required TmdKind kind}); Future<List<SkipSegment>?> mediaSegments({required int tmdbTvId, required String providerKey, required TmdKind kind, int? season, int? episode, bool isMovie}); }`
  - Precedence: cache -> bridge (cached imdb id) -> network. A `providerKey` that does not start with `tmdb:` (TheTVDB / external providers) returns null immediately - no IMDb bridge exists for them.

- [ ] **Step 1: Write the failing tests**

Parser tests on the bodies measured live 2026-12-04:

```dart
// test/introdb_app_client_test.dart
test('outro maps to credits, intro and recap stay null', () {
  final segs = IntroDbAppClient.parseSegmentsResponse(
      '{"imdb_id":"tt0944947","outro":{"start_ms":3631500,"end_ms":3699500,'
      '"confidence":1},"intro":null,"recap":null,"post_credits":null}');
  expect(segs.single.kind, SkipSegmentKind.credits);
  expect(segs.single.startMs, 3631500);
});
test('intro with start_ms 0 maps to an intro segment', () {
  // The Office S02E01
  final segs = IntroDbAppClient.parseSegmentsResponse(
      '{"intro":{"start_ms":0,"end_ms":31000},"outro":{"start_ms":1228000,"end_ms":1268000}}');
  expect(segs.length, 2);
  expect(segs.first.kind, SkipSegmentKind.intro);
  expect(segs.last.kind, SkipSegmentKind.credits);
});
test('post_credits is a second credits segment', () {
  final segs = IntroDbAppClient.parseSegmentsResponse(
      '{"outro":{"start_ms":100,"end_ms":200},"post_credits":{"start_ms":300,"end_ms":400}}');
  expect(segs.where((s) => s.kind == SkipSegmentKind.credits).length, 2);
});
test('all-null body yields no segments', () {
  expect(IntroDbAppClient.parseSegmentsResponse(
      '{"intro":null,"recap":null,"outro":null,"post_credits":null}'), isEmpty);
});
test('a segment with a null end is dropped', () {
  expect(IntroDbAppClient.parseSegmentsResponse(
      '{"outro":{"start_ms":100,"end_ms":null}}'), isEmpty);
});
test('garbage yields no segments', () {
  expect(IntroDbAppClient.parseSegmentsResponse('not json'), isEmpty);
});

group('mediaSegments caching', () {
  test('all-null 200 is a cached negative', () async {
    SharedPreferences.setMockInitialValues({});
    final c = IntroDbAppClient(httpClient: FakeHttpClient((m, u) => switch (u.host) {
      'api.themoviedb.org' => (status: 200, body: '{"imdb_id":"tt0944947"}'),
      _ => (status: 200, body: '{"intro":null,"recap":null,"outro":null,"post_credits":null,"no_intro":false}'),
    }));
    final r = await c.mediaSegments(tmdbTvId: 1399, providerKey: 'tmdb:tv:1399',
        kind: TmdKind.tv, season: 2, episode: 3);
    expect(r, isEmpty);
    expect((await AniskipStore.cached('introdbapp:ep:imdb:tt0944947:S02E03'))!.found, isFalse);
    // the bridge id is cached, so the next lookup makes no TMDB call
    expect(await AniskipStore.cachedImdbId('introdbapp:imdb:tmdb:tv:1399'), 'tt0944947');
  });

  test('transport failure returns null and writes nothing', () async {
    SharedPreferences.setMockInitialValues({});
    await AniskipStore.saveImdbId('introdbapp:imdb:tmdb:tv:1399', 'tt0944947');
    final c = IntroDbAppClient(httpClient: ThrowingHttpClient());
    expect(await c.mediaSegments(tmdbTvId: 1399, providerKey: 'tmdb:tv:1399',
        kind: TmdKind.tv, season: 2, episode: 3), isNull);
    expect(await AniskipStore.cached('introdbapp:ep:imdb:tt0944947:S02E03'), isNull);
  });

  test('a cached episode makes no network request', () async {
    SharedPreferences.setMockInitialValues({});
    await AniskipStore.save('introdbapp:ep:imdb:tt0903746:S01E01',
        [SkipSegment(startMs: 0, endMs: 31000, kind: SkipSegmentKind.intro)]);
    final c = IntroDbAppClient(httpClient: ThrowingHttpClient());
    final r = await c.mediaSegments(tmdbTvId: 1399, providerKey: 'tmdb:tv:1399',
        kind: TmdKind.tv, season: 1, episode: 1);
    expect(r!.single.kind, SkipSegmentKind.intro);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/introdb_app_client_test.dart`
Expected: FAIL - `IntroDbAppClient` undefined.

- [ ] **Step 3: Implement**

Store first: add the three key helpers to `AniskipStore` and a string-valued bridge accessor pair (`cachedImdbId(String bridgeKey)` / `saveImdbId(String bridgeKey, String imdbId)` - the existing int-oriented `saveMalId` cannot hold `tt0944947`; keep the string helpers separate and name them `imdbId` explicitly). Client: `GET $baseUrl/segments?imdb_id=<id>&season=<s>&episode=<e>` (drop season/episode and add `is_movie=true` when `isMovie`); bridge `GET https://api.themoviedb.org/3/{tv|movie}/{id}/external_ids?api_key=<key from lib/config/tmdb_api_key.dart>` parsing `imdb_url`'s suffix or the `imdb_id` field; 6 s timeouts mirroring `IntroDbClient`; catch-all returns null (`offline must never break playback`) and never writes; an all-null body saves the negative via `AniskipStore.save(key, null)` and returns `const []`. Skip the whole lookup when `kind`'s provider is not TMDB - the caller passes `providerKey`, so accept it and return null when it does not start with `tmdb:`.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/introdb_app_client_test.dart`
Expected: PASS (9 tests).

- [ ] **Step 5: Commit**

```bash
git add lib/services/introdb_app_client.dart lib/services/aniskip_store.dart test/introdb_app_client_test.dart
git commit -m "feat(skip): second community source api.introdb.app (IMDb-keyed, unmetered reads)"
```

---

### Task 5: Season prefetch service

**Files:**
- Create: `lib/services/skip_segment_prefetch.dart`
- Test: `test/skip_segment_prefetch_service_test.dart`

**Interfaces:**
- Consumes: `episodeNumbersForPrefetch` (Task 1), `IntroDbAppClient` (Task 4), `IntroDbClient`, `AniskipClient`, `AniskipStore`.
- Produces: `static Future<void> SkipSegmentPrefetch.season({required int tmdbTvId, required String providerKey, required String title, required int season, required List<int> episodes, IntroDbAppClient? appClient, IntroDbClient? orgClient, AniskipClient? aniskipClient})` - the three client parameters default to fresh instances and exist only so the tests can inject `FakeHttpClient`-backed clients; sequential, caches per source, stops when every source answers null for an episode.

- [ ] **Step 1: Write the failing tests**

```dart
// test/skip_segment_prefetch_service_test.dart
test('an offline season stops after the first episode and writes nothing', () async {
  SharedPreferences.setMockInitialValues({});
  await SkipSegmentPrefetch.season(tmdbTvId: 1399, providerKey: 'tmdb:tv:1399',
      title: 'Game of Thrones', season: 1, episodes: [2, 3, 4]);
  // every client is offline by default here - see the injected-client note below
  expect(await AniskipStore.cached('introdb:ep:tmdb:1399:S01E02'), isNull);
});

test('a cached episode costs no network and the run continues', () async {
  SharedPreferences.setMockInitialValues({});
  await AniskipStore.save('introdb:ep:tmdb:1399:S01E02',
      [SkipSegment(startMs: 0, endMs: 1000, kind: SkipSegmentKind.intro)]);
  await SkipSegmentPrefetch.season(tmdbTvId: 1399, providerKey: 'tmdb:tv:1399',
      title: 'Game of Thrones', season: 1, episodes: [2, 3]);
  expect((await AniskipStore.cached('introdb:ep:tmdb:1399:S01E02'))!.found, isTrue);
});

test('a definitive negative does not stop the run', () async {
  // .app answers all-null for E02 (cached negative, an ANSWER) so the run
  // proceeds to E03 whose .org 200 carries an intro.
});
```

Note: the service never constructs a client itself when one is passed, so the
tests inject `FakeHttpClient`-backed clients through the three optional
parameters defined in the Interfaces block above.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/skip_segment_prefetch_service_test.dart`
Expected: FAIL - `SkipSegmentPrefetch` undefined.

- [ ] **Step 3: Implement**

`season` loops `episodes` in order; for each it awaits the three sources in chain order (`.app` then `.org` then AniSkip); when all three results are null it returns (offline). No `durationMs` is passed. `providerKey` and `title` feed the AniSkip and `.app` bridges. Wrap each episode in a try/catch that returns on throw (a client that throws is equivalent to offline).

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/skip_segment_prefetch_service_test.dart`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add lib/services/skip_segment_prefetch.dart test/skip_segment_prefetch_service_test.dart
git commit -m "feat(skip): folder-scoped sequential skip-segment prefetch service"
```

---

### Task 6: Player wiring - chain order, online gate, prefetch call

**Files:**
- Modify: `lib/screens/player_screen.dart` (`_maybeRemoteSkipLookup`, `_mergeRemoteSegments`, add `_prefetchSeasonSkipSegments`)
- Test: `test/skip_season_prefetch_test.dart` (new, source-reading)

**Interfaces:**
- Consumes: `episodeNumbersForPrefetch` (Task 1), `SkipSegmentPrefetch.season` (Task 5), `_orderedSiblings()` (existing), `_tmdbMeta` (`TmdMeta?`) / `TmdService.instance.metaWithSeasons` / `resolvedPlayerEpisode` (existing), `TmdMovie.tmdbId` (the `int?` getter that is null for non-TMDB providers - `_maybeRemoteSkipLookup` already requires it non-null).
- Produces: `Future<bool> _mergeRemoteSegments(List<Future<List<SkipSegment>?>> futures)` (true when at least one source answered), `void _prefetchSeasonSkipSegments({required TmdMeta meta, required int tmdbId, required ({int season, int episode}) ep})`, field `final Set<String> _skipPrefetchLatch = {}`.

- [ ] **Step 1: Write the failing source-reading test**

```dart
// test/skip_season_prefetch_test.dart - the player needs a live platform view,
// so the contract is read out of the source (same pattern as
// test/skip_lookup_cold_cache_test.dart).
test('the TV chain is .app, .org, then AniSkip', () {
  final chain = codeOf(section('void _maybeRemoteSkipLookup()',
                               'Future<bool> _mergeRemoteSegments('));
  expect(chain.indexOf('IntroDbAppClient().mediaSegments'),
      lessThan(chain.indexOf('IntroDbClient().mediaSegments')));
  expect(chain.indexOf('IntroDbClient().mediaSegments'),
      lessThan(chain.indexOf('AniskipClient().segmentsForEpisode')));
});

test('the prefetch starts only after a source answered', () {
  expect(source.contains('.then((answered)'), isTrue);
  expect(source.contains('if (answered)'), isTrue);
});

test('the prefetch is sibling-scoped and latched', () {
  expect(source.contains('episodeNumbersForPrefetch('), isTrue);
  expect(source.contains('_orderedSiblings()'), isTrue);
  expect(source.contains('SkipSegmentPrefetch.season('), isTrue);
  expect(source.contains('_skipPrefetchLatch'), isTrue);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/skip_season_prefetch_test.dart`
Expected: FAIL - no `IntroDbAppClient` / prefetch markers in the source.

- [ ] **Step 3: Implement**

`_mergeRemoteSegments` tracks `answered` (any non-null result), returns it in every path (false on throw and when unmounted), keeps the existing merge/setState/`_updateSkipPill` behavior. In `_maybeRemoteSkipLookup`'s TV branch, build the three-source list and `.then((answered) { if (answered) unawaited(_prefetchSeasonSkipSegments(meta: meta, tmdbId: tmdbId, ep: ep)); })` (that branch already proved `tmdbId != null`); the movie branch becomes [`.app`, `.org`] and keeps its plain `unawaited`. `_prefetchSeasonSkipSegments`: latch key `'skipPrefetch:$tmdbId:S${ep.season}'` (return early when already present, add it before the first await); `_orderedSiblings()` -> map to `SkipSibling(name: v.title, seasonNumber: v.seasonNumber, episodeNumber: v.episodeNumber)`; numbers via `episodeNumbersForPrefetch(currentSeason: ep.season, currentEpisode: ep.episode, folderSeason: ep.season)`; when empty return; call `SkipSegmentPrefetch.season(tmdbTvId: tmdbId, providerKey: meta.movie.providerKey, title: meta.movie.title, season: ep.season, episodes: numbers)`; bracket with `AppDebugLog.mark('skip prefetch: ...')` start/finish lines.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/skip_season_prefetch_test.dart`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add lib/screens/player_screen.dart test/skip_season_prefetch_test.dart
git commit -m "feat(skip): prefetch the folder's episode segments while online (issue #75)"
```

---

### Task 7: Verification, docs, issue close-out

**Files:**
- Modify: `CHANGELOG.md` (0.5.9 `### Fixed` - two short bullets), `AGENTS.md` (skip-segment section), `docs/superpowers/specs/2026-12-04-skip-segment-season-prefetch-design.md` (mark shipped)

- [ ] **Step 1: Full suite green**

Run: `flutter test && flutter analyze`
Expected: `All tests passed!` and `No issues found!`.

- [ ] **Step 2: Android JVM tests green (unchanged native code, cheap guard)**

Run: `cd android && ./gradlew :app:testDebugUnitTest`
Expected: `BUILD SUCCESSFUL`.

- [ ] **Step 3: Docs**

`CHANGELOG.md` - one bullet for the offline pill fix (issue #75) and one for the poisoning fix + new source. `AGENTS.md` - record: the `.app` source and its IMDb bridge, the cache contract per source, the poisoning trap, and that `introdb.dev` is dead but `theintrodb.org` and `introdb.app` are both live. Design doc gets a `Status: shipped` line.

- [ ] **Step 4: Close the issue**

```bash
gh issue close 75 --comment "..."
```
Comment: what was wrong (per-episode lookup at playback time + a false negative cached on any failed lookup), what now happens (folder-scoped prefetch while online, three sources, failures never cached), and that it ships on the next iOS build and an Android tag.

- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "docs: changelog + AGENTS.md for the issue #75 skip-segment work"
```