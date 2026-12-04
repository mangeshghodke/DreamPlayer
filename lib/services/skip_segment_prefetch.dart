import 'aniskip_client.dart';
import 'introdb_client.dart';
import 'introdb_app_client.dart';
import 'tmdb_client.dart';

/// Fetches the skip segments of a whole season's worth of LOCAL episodes while
/// the user is online, so an offline play of any of them still shows the pill
/// (issue #75).
///
/// Scope is the folder the user is playing from (see
/// `episodeNumbersForPrefetch`): an episode the folder does not hold cannot be
/// played offline, and the community APIs' budgets should not be spent on it.
///
/// Sequential, one episode at a time, and the sources are asked in the same
/// order the player merges them (`IntroDbAppClient` first - its reads are not
/// rate-limited - then `IntroDbClient`, then `AniskipClient`). Each source
/// caches its own result and returns it with zero network calls afterwards, so
/// a re-run costs nothing.
///
/// "We are offline" has exactly one honest signal here: every source answering
/// null for an episode (a transport failure, a rate limit, no IMDb bridge).
/// A definitive "nothing to skip" is an answer and the run continues past it.
class SkipSegmentPrefetch {
  SkipSegmentPrefetch._();

  static Future<void> season({
    required int tmdbTvId,
    required String providerKey,
    required String title,
    required int season,
    required List<int> episodes,
    IntroDbAppClient? appClient,
    IntroDbClient? orgClient,
    AniskipClient? aniskipClient,
  }) async {
    if (episodes.isEmpty) return;
    final app = appClient ?? IntroDbAppClient();
    final org = orgClient ?? IntroDbClient();
    final aniskip = aniskipClient ?? AniskipClient();
    for (final episode in episodes) {
      try {
        final results = await Future.wait([
          app.mediaSegments(
            tmdbTvId: tmdbTvId,
            providerKey: providerKey,
            kind: TmdKind.tv,
            season: season,
            episode: episode,
          ),
          org.mediaSegments(tmdbId: tmdbTvId, season: season, episode: episode),
          aniskip.segmentsForEpisode(
            tmdbTvId: tmdbTvId,
            providerKey: providerKey,
            title: title,
            season: season,
            episode: episode,
          ),
        ]);
        if (results.every((r) => r == null)) return;
      } catch (_) {
        // A client that throws is equivalent to offline: stop rather than
        // spend a timeout per sibling on a dead network.
        return;
      }
    }
  }
}
