import '../services/tmdb_client.dart';

/// One sibling file of the episode being played, as the folder listing sees
/// it. [seasonNumber]/[episodeNumber] carry the structured numbers a server
/// supplies (Jellyfin); they are null for a plain file listing, where the
/// numbers come from the name instead.
typedef SkipSibling = ({String name, int? seasonNumber, int? episodeNumber});

/// Episode numbers of [siblings] whose skip segments should be prefetched
/// while online, so an OFFLINE play of any of them still shows the pill
/// (issue #75).
///
/// Only the folder the user is actually playing from: an episode the folder
/// does not hold cannot be played offline, so fetching its timestamps would
/// spend the community APIs' budgets on nothing.
///
/// The season is taken from the structured number, else from the parsed name
/// with [folderSeason] as the fallback for anime folders whose files carry no
/// season tag (`[01]`). Siblings of another season, non-episode files (extras,
/// behind-the-scenes reels) and the episode currently playing are excluded;
/// duplicates collapse and the result is sorted.
List<int> episodeNumbersForPrefetch({
  required List<SkipSibling> siblings,
  required int currentSeason,
  required int currentEpisode,
  int? folderSeason,
}) {
  final numbers = <int>{};
  for (final sibling in siblings) {
    final int season;
    final int episode;
    final structuredSeason = sibling.seasonNumber;
    final structuredEpisode = sibling.episodeNumber;
    if (structuredSeason != null &&
        structuredSeason > 0 &&
        structuredEpisode != null &&
        structuredEpisode > 0) {
      season = structuredSeason;
      episode = structuredEpisode;
    } else {
      final parsed = ParsedFileName.parse(sibling.name);
      if (!parsed.isEpisode || parsed.episode <= 0) continue;
      season = parsed.seasonWithFallback(folderSeason);
      episode = parsed.episode;
    }
    if (season != currentSeason) continue;
    if (episode <= 0 || episode == currentEpisode) continue;
    numbers.add(episode);
  }
  final sorted = numbers.toList()..sort();
  return sorted;
}
