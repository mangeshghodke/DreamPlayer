# Skip segments: season prefetch + offline-safe caching (issue #75)

Date: 2026-12-04
Status: approved approach, pending doc sign-off

## Intent

Offline, the skip intro/recap/credits pill only shows for the one episode that
was once played online. Every other episode of the same local series shows
nothing (issue #75). The cache is already global and per-episode, so the only
gap is *when* lookups happen: one episode, at playback time. This change
prefetches the rest of the folder's episodes while online, and stops failed
lookups from poisoning the cache.

## Goals

- Playing any episode of a locally-stored series online makes every OTHER
  episode in that folder show the pill offline afterwards.
- A lookup that failed for connectivity reasons (offline, flaky network) never
  writes a cache entry; only a definitive "no data" answer is cached.
- Zero new Settings rows, zero new user-facing chrome: it just works.
- Prefetch never blocks, slows or changes playback; failures are silent.

## Non-goals

- Prefetching episodes TMDB lists but the user does not have locally (quota).
- Movie path changes (no siblings to prefetch).
- Chapter-derived segments (already fully offline).
- Any cap/queue UI, any toggle.

## Constraints

- TheIntroDB anonymous tier is ~30 requests per window; AniSkip/AniList are
  keyless. Negatives are cached, so repeat plays never re-request.
- Both clients (`IntroDbClient.mediaSegments`, `AniskipClient.segmentsForEpisode`)
  already check `AniskipStore` first and return the cached value with zero
  network calls, so "skip anything already cached" comes for free.
- The player runs on one open per file; the prefetch must latch per
  (tmdbId, season) so re-opening an episode does not re-run it.

## Approaches considered

| Approach | Trade-off | Verdict |
|---|---|---|
| A. Prefetch every episode TMDB lists for the season | Covers files added later; burns the ~30/window TheIntroDB budget on episodes the user may never own | rejected (user decision 2026-12-04) |
| B. Prefetch the episodes actually in the playing folder | ~12 requests for a 12-episode season; exactly the set playable offline; cached negatives make it free afterwards | **chosen** |
| C. Settings toggle, prefetch off by default | Nobody discovers it, the bug survives | rejected |

## The design

### 1. Stop poisoning the cache (both clients)

- `AniskipClient.resolveMalId` returns null both when AniList genuinely has no
  anime and when the request failed. Give the failure a distinct signal (an
  internal result type or sentinel the public signature keeps stable) so
  `segmentsForEpisode` caches a negative ONLY on a definitive absence and
  returns null (cache untouched) on a network failure.
- `IntroDbClient.mediaSegments`: keep 404 `no_submissions` as the cached
  negative; any other non-200 (429 rate limit, 5xx) returns null WITHOUT
  caching. The transport exception path (offline) already caches nothing.
- Consequence: a season that exceeds the anonymous TheIntroDB window simply
  retries per episode on the next play; the pill still appears live for the
  episode being watched.

### 2. Season prefetch, scoped to the folder

New `lib/utils/skip_segment_prefetch.dart` (pure, unit-tested):

- `episodeNumbersForPrefetch({siblings, currentEpisode, folderSeason})` -
  siblings are `(name, seasonNumber?, episodeNumber?)` records; structured
  fields win, `ParsedFileName.parse(name)` otherwise, `folderSeason` as the
  season fallback for `[01]`-style numbering. Returns the sorted unique
  episode numbers EXCLUDING the one playing, in the same season only.

New `lib/services/skip_segment_prefetch.dart` (IO, no UI):

- `SkipSegmentPrefetch.season({tmdbTvId, providerKey, title, season, episodes})`
  - sequential, one episode at a time (TheIntroDB window), calling
    `IntroDbClient().mediaSegments` then `AniskipClient().segmentsForEpisode`;
    both persist through `AniskipStore` and both no-op on a cache hit.
  - aborts the whole run on the first thrown request (we went offline).
  - `durationMs` is omitted for prefetched episodes (the file is not open);
    AniSkip's `episodeLength=0` path is already accepted.

### 3. Wiring in the player

- `_maybeRemoteSkipLookup` (player_screen.dart), TV branch, after the current
  episode resolves: `unawaited(_prefetchSeasonSkipSegments(meta, ep))`.
- `_prefetchSeasonSkipSegments`:
  1. latch check `skipPrefetch:$tmdbTvId:S$season` (per process; also reset on
     player dispose is unnecessary - a new session may legitimately re-check,
     but the latch keeps one run per app run),
  2. `_orderedSiblings()` (already used by auto-play / the audio transport row),
  3. numbers via the pure helper with `folderSeason: ep.season`,
  4. empty result or all-cached -> return,
  5. `SkipSegmentPrefetch.season(...)` fire-and-forget.
- Start only when we are actually online: `_mergeRemoteSegments` reports
  whether any source answered (result != null), and the prefetch starts on
  that signal - so an offline play does not spend timeouts on N siblings.
  One failed request mid-run aborts the rest anyway.

## Tests

- `test/skip_segment_prefetch_test.dart` - the pure helper: structured fields
  win, `[01]` fallback numbering, current episode excluded, other seasons
  excluded, duplicates collapsed, order stable.
- `test/aniskip_client_test.dart` (extended) - network failure caches nothing;
  definitive absence caches the negative; cache hit makes zero requests.
- `test/introdb_client_test.dart` (extended) - 404 caches negative, 429/5xx
  caches nothing, offline caches nothing.
- `test/skip_segments_test.dart` (extended, source-reading) - the player wires
  the prefetch on the TV branch with the sibling list and the latch, and the
  prefetch is sequential with early abort.

## What is left to the builder

- Exact failure-signal shape in `AniskipClient` (internal result record vs a
  nullable out-param) - builder's call, public signature must not change.
- The latch's lifetime (per app run vs per player screen) - per app run.
- Logging: one `AppDebugLog.mark` line when a season prefetch starts and one
  when it finishes, so the next "why no pill offline" is answerable from
  `app_debug.log`.