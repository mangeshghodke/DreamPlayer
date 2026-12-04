# Skip segments: season prefetch, offline-safe caching, second IntroDB (issue #75)

Date: 2026-12-04
Status: shipped (2026-12-04, commits on main after 851dfe5)

## Intent

Offline, the skip intro/recap/credits pill only shows for the one episode that
was once played online. Every other episode of the same local series shows
nothing (issue #75). The cache is already global and per-episode, so the only
gap is *when* lookups happen: one episode, at playback time. This change
prefetches the rest of the folder's episodes while online, stops failed
lookups from poisoning the cache, and adds a second community source whose
reads are not rate-limited.

## Goals

- Playing any episode of a locally-stored series online makes every OTHER
  episode in that folder show the pill offline afterwards.
- A lookup that failed for connectivity reasons (offline, flaky network, a 429)
  never writes a cache entry; only a definitive "no data" answer is cached.
- Zero new Settings rows, zero new user-facing chrome: it just works.
- Prefetch never blocks, slows or changes playback; failures are silent.
- Coverage goes up: two community sources merged per segment kind.

## Non-goals

- Prefetching episodes TMDB lists but the user does not have locally.
- Movie path changes beyond adding the new source (no siblings to prefetch).
- Chapter-derived segments (already fully offline).
- Any cap/queue UI, any toggle. The introdb.app open-data bulk export (ODbL,
  daily) is noted as a future option, not built here.

## Constraints

- Two live services, complementary coverage, measured 2026-12-04:
  - `api.theintrodb.org/v4/media` - TMDB-keyed (zero id bridge), **~30 req per
    window anonymous**, GoT S01E01 intro + Inception intro.
  - `api.introdb.app/segments` - **IMDb-keyed** (show-level `imdb_id` +
    season/episode, `is_movie=true` for movies), reads **not metered**, never
    404s (null segments = nobody timed it, `no_*: true` = community confirmed
    absent), GoT S01E01 outro + Inception outro + The Office intro/outro.
    Bridge: TMDB `/tv/{id}/external_ids` or `/movie/{id}/external_ids` (movie
    details also carry `imdb_id`), one call per show, cached - verified live.
- Both cache clients already check `AniskipStore` first and return the cached
  value with zero network calls, so "skip anything already cached" is free.
- The player runs one open per file; the prefetch latches per (tmdbId, season)
  per player screen so re-opening does not re-run it.

## Approaches considered

| Approach | Trade-off | Verdict |
|---|---|---|
| A. Prefetch every episode TMDB lists for the season | Covers files added later; still spends the ~30/window .org budget on episodes the user may never own | rejected (user decision 2026-12-04) |
| B. Prefetch the episodes actually in the playing folder | ~12 reads for a 12-episode season; exactly the set playable offline; cached negatives make it free afterwards | **chosen** |
| C. Settings toggle, prefetch off by default | Nobody discovers it, the bug survives | rejected |
| D. Drop theintrodb.org, move to api.introdb.app only | Loses coverage per kind (GoT S01E01 intro exists only on .org) | rejected |
| E. Keep both, `.app` first in the per-kind merge | Coverage up, .org window preserved (only asked for kinds .app lacks), 1 cached TMDB call per show | **chosen** |

## The design

### 1. Stop poisoning the cache (every client)

Contract per source, and "answered" vs "failed" must be exact:

- `AniskipClient.segmentsForEpisode`: the AniList bridge returns null both on a
  genuine "not an anime" and on a transport failure. Give the failure a
  distinct internal signal so a negative is cached ONLY on a definitive
  absence; a transport failure returns null and writes nothing.
- `IntroDbClient.mediaSegments` (.org): 404 `no_submissions` keeps caching the
  negative; every other non-200 (429, 5xx) returns null WITHOUT caching; the
  existing transport-exception path caches nothing.
- New `IntroDbAppClient.mediaSegments` (.app): all-null segments with
  `no_*: true` confirm absence -> cache the negative; all-null with `no_*`
  false is the ordinary "nobody timed it" answer -> also a negative (the
  server is authoritative and reads are unmetered, so a re-ask costs nothing,
  but caching keeps the prefetch fast); transport failure -> null, no write.

### 2. New source: `IntroDbAppClient` (api.introdb.app)

- `Future<List<SkipSegment>?> mediaSegments({required int tmdbTvId, int? season,
  int? episode, bool isMovie})`.
  `isMovie` (or season+episode) picks the request shape; the IMDb id comes from
  `resolveImdbId(tmdbTvId:)` -> AniSkip-style bridge cache in `AniskipStore`
  (key `introdbapp:imdb:<providerKey>`), hitting TMDB `/tv|/movie/{id}/external_ids`
  with the key from `lib/config/tmdb_api_key.dart`.
- Pure parser (unit-tested on the real response bodies measured 2026-12-04):
  `intro -> intro`, `recap -> recap`, `outro -> credits`,
  `post_credits -> credits` (a second segment); `start_ms` null -> 0,
  `end_ms` null -> segment dropped (never observed live, defensive).
- Skipped for non-TMDB providers (TheTVDB/AVDb/r18.dev resolve has no IMDb id).

### 3. Prefetch, scoped to the folder

New `lib/utils/skip_segment_prefetch.dart` (pure, unit-tested):

- `episodeNumbersForPrefetch({siblings, currentSeason, currentEpisode, folderSeason})`
  - siblings are `(name, seasonNumber?, episodeNumber?)` records; structured
    fields win, `ParsedFileName.parse(name)` otherwise, `folderSeason` as the
    season fallback for `[01]`-style numbering.
  - returns the sorted unique episode numbers of the SAME season, excluding
    the one playing.

New `lib/services/skip_segment_prefetch.dart` (IO, no UI):

- `SkipSegmentPrefetch.season({tmdbTvId, providerKey, title, season, episodes})`
  - sequential, one episode at a time, calling all three sources in chain order;
    each caches its own result and no-ops on a cache hit.
  - stops the run when every source for an episode answers null (we are
    offline) - the only cheap, honest online signal.
  - no `durationMs` (the file is not open; AniSkip accepts `episodeLength=0`).

### 4. Wiring in the player

- `_maybeRemoteSkipLookup` TV chain becomes [.app, .org, AniSkip]; the movie
  chain becomes [.app, .org]. The existing per-kind first-wins merge stays.
- After the current episode resolves, fire-and-forget
  `_prefetchSeasonSkipSegments(meta, ep)`, started only once a source has
  answered (so an offline play spends no timeouts on siblings):
  `_mergeRemoteSegments` returns whether any source answered (result != null),
  and the prefetch starts on that signal.
- `_prefetchSeasonSkipSegments`: latch `skipPrefetch:$tmdbId:S$season` (per
  player screen, so a folder that gained episodes prefetches them next time),
  `_orderedSiblings()`, numbers via the pure helper with
  `folderSeason: ep.season`, then the service.
- One `AppDebugLog.mark` line when a season prefetch starts and one when it
  finishes, so "why no pill offline" is answerable from `app_debug.log`.

## Tests

- `test/skip_segment_prefetch_test.dart` - the pure helper: structured fields
  win, `[01]` fallback numbering, current episode excluded, other seasons
  excluded, duplicates collapsed, order stable.
- `test/aniskip_test.dart` (extended) - transport failure caches nothing;
  definitive absence caches the negative; cache hit makes zero requests.
- `test/introdb_client_test.dart` (new) - 404 caches the negative, 429/5xx and
  transport failure cache nothing.
- `test/introdb_app_client_test.dart` (new) - parser on the measured bodies
  (outro only, intro only, both, all-null), null end dropped; bridge cached;
  transport failure returns null and writes nothing.
- `test/skip_season_prefetch_test.dart` (new, source-reading) - the player's
  chain order (`.app`, `.org`, AniSkip), the answered-signal gate before the
  prefetch starts, the latch, and `_orderedSiblings` as the sibling source.
- `test/skip_segment_prefetch_service_test.dart` (new) - sequential run stops
  when every source is offline; an already-cached episode makes zero requests;
  a definitive negative does not stop the run.

## What is left to the builder

- Exact shape of the AniSkip failure signal (private record vs sentinel) - the
  public signature must not change.
- The fake HTTP client used by the client tests (one file, `implements
  HttpClient` + `noSuchMethod` for the untouched members) - builder's call.
