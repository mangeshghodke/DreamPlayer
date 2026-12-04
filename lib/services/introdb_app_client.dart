import 'dart:convert';
import 'dart:io';

import '../utils/skip_segments.dart';
import 'aniskip_store.dart';
import 'tmdb_client.dart';

/// api.introdb.app - the second community skip-timestamp source (added
/// 2026-12-04 for issue #75).
///
/// Why a second source, when theintrodb.org already works (see
/// `IntroDbClient`):
///
/// - **Reads are not rate-limited here.** theintrodb.org answers ~30 requests
///   per window anonymously, which is what made a season-wide prefetch risky;
///   here "reads aren't metered per user, but keep them to what your player
///   needs" (api.introdb.app/errors-and-limits, read 2026-12-04).
/// - **The coverage is complementary per segment kind**, measured live the
///   same day: Game of Thrones S01E01's intro exists only on theintrodb.org
///   and its outro only here, Inception's outro only here, The Office S02E01
///   both here. The player merges the two per kind, so neither replaces the
///   other and .org's window stays intact (it is only asked for kinds this
///   source lacks).
///
/// The cost of the unmetered reads is the key: this API is **IMDb-keyed**
/// (`imdb_id=tt0944947&season=1&episode=1`, `is_movie=true` for movies) while
/// DreamPlayer resolves TMDB ids. The bridge is ONE TMDB
/// `/tv|/movie/{id}/external_ids` call per show, cached in [AniskipStore]
/// under [AniskipStore.imdbBridgeKey] - the same shape AniSkip uses for its
/// MAL id.
///
/// Response shape: flat `intro` / `recap` / `outro` / `post_credits` objects
/// with `start_ms` / `end_ms` (plus `confidence` / `submission_count`, which we
/// ignore), each null when nobody has timed it. **`/segments` never 404s** -
/// an all-null body IS the definitive "nothing to skip", so it is cached as
/// the negative; only a transport failure (offline, timeout, non-200) returns
/// null and writes nothing (issue #75).
class IntroDbAppClient {
  IntroDbAppClient({HttpClient? httpClient}) : _http = httpClient;

  static const String baseUrl = 'https://api.introdb.app';
  static const String tmdbBaseUrl = 'https://api.themoviedb.org/3';

  final HttpClient? _http;

  HttpClient get _client => _http ?? HttpClient();

  /// Segments from a measured-live body. Pure - unit-tested against the
  /// responses captured 2026-12-04 (Game of Thrones S01E01, The Office S02E01,
  /// Inception).
  ///
  /// Mapping: `intro -> intro`, `recap -> recap`, `outro -> credits`,
  /// `post_credits -> credits` (a scene after the credits is its own segment,
  /// not the outro). A segment with a null end is dropped - the API always
  /// reports a number in the responses measured, and a clip with no end has
  /// no "skip to here" target.
  static List<SkipSegment> parseSegmentsResponse(String body) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return const [];
    }
    if (decoded is! Map) return const [];
    final out = <SkipSegment>[];
    void add(String key, SkipSegmentKind kind) {
      final seg = decoded[key];
      if (seg is! Map) return;
      final start = seg['start_ms'];
      final end = seg['end_ms'];
      if (end is! num) return;
      // A null start means "from 0" (the same reading theintrodb.org's
      // parser applies); only a null END is unusable - there is no "skip to
      // here" target.
      final startMs = start is num ? start.toInt() : 0;
      final endMs = end.toInt();
      if (endMs <= startMs) return;
      out.add(SkipSegment(startMs: startMs, endMs: endMs, kind: kind));
    }

    add('intro', SkipSegmentKind.intro);
    add('recap', SkipSegmentKind.recap);
    add('outro', SkipSegmentKind.credits);
    add('post_credits', SkipSegmentKind.credits);
    return out;
  }

  /// TMDB id -> IMDb id (`tt0944947`), cached per show. Returns null when
  /// TMDB knows no IMDb id for the title OR when the request itself failed -
  /// and a failure caches nothing, so the next lookup re-asks (issue #75).
  Future<String?> resolveImdbId({
    required int tmdbId,
    required TmdKind kind,
  }) async {
    final bridgeKey = AniskipStore.imdbBridgeKey(
        'tmdb:${kind.name}:$tmdbId');
    final cached = await AniskipStore.cachedImdbId(bridgeKey);
    if (cached != null) return cached;
    // Same key the rest of the app uses (Settings-entered key first, then the
    // build-time define), so a user without a TMDB key simply gets null.
    final apiKey = await TmdApi().effectiveApiKey();
    if (apiKey.isEmpty) return null;
    final segment = kind == TmdKind.tv ? 'tv' : 'movie';
    final uri = Uri.parse('$tmdbBaseUrl/$segment/$tmdbId/external_ids')
        .replace(queryParameters: {'api_key': apiKey});
    try {
      final res = await _client
          .getUrl(uri)
          .timeout(const Duration(seconds: 6));
      final httpRes = await res.close().timeout(const Duration(seconds: 6));
      final body = await httpRes
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 6));
      if (httpRes.statusCode != 200) return null;
      final dynamic decoded;
      try {
        decoded = jsonDecode(body);
      } catch (_) {
        return null;
      }
      final imdbId = decoded is Map ? decoded['imdb_id'] as String? : null;
      if (imdbId == null || imdbId.isEmpty) return null;
      await AniskipStore.saveImdbId(bridgeKey, imdbId);
      return imdbId;
    } catch (_) {
      return null; // offline must never break playback
    } finally {
      if (_http == null) _client.close(force: true);
    }
  }

  /// Segments for a TMDB movie or TV episode. Cache first (incl. negatives),
  /// then network. Empty list = this source has nothing for it, null = the
  /// lookup could not run (offline, non-TMDB provider, bridge failure).
  ///
  /// [isMovie] (or season+episode) picks the request shape; [providerKey] is
  /// the TMDB/other-provider identity the rest of the app uses, and a
  /// non-TMDB provider (TheTVDB / AVDb / r18.dev) has no IMDb bridge, so the
  /// whole lookup is skipped for it.
  Future<List<SkipSegment>?> mediaSegments({
    required int tmdbTvId,
    required String providerKey,
    required TmdKind kind,
    int? season,
    int? episode,
    bool isMovie = false,
  }) async {
    if (!providerKey.startsWith('tmdb:')) return null;
    final isTv = !isMovie && season != null && episode != null;
    final imdbId = await resolveImdbId(
        tmdbId: tmdbTvId, kind: isTv ? TmdKind.tv : TmdKind.movie);
    if (imdbId == null) return null;
    // `isTv` already promoted both to non-null.
    final key = isTv
        ? AniskipStore.episodeKeyByImdb(imdbId, season, episode)
        : AniskipStore.movieKeyByImdb(imdbId);
    final cached = await AniskipStore.cached(key);
    if (cached != null) return cached.segments;

    final uri = Uri.parse('$baseUrl/segments').replace(queryParameters: {
      'imdb_id': imdbId,
      if (isTv) 'season': '$season',
      if (isTv) 'episode': '$episode',
      if (isMovie) 'is_movie': 'true',
    });
    try {
      final req = await _client
          .getUrl(uri)
          .timeout(const Duration(seconds: 6));
      final res = await req.close().timeout(const Duration(seconds: 6));
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;
      final segs = parseSegmentsResponse(body);
      // An all-null body is the definitive "nothing to skip" here (this API
      // never 404s), so it caches as the negative.
      await AniskipStore.save(key, segs.isEmpty ? null : segs);
      return segs;
    } catch (_) {
      return null;
    } finally {
      if (_http == null) _client.close(force: true);
    }
  }
}
