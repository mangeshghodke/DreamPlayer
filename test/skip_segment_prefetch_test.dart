import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/utils/skip_segment_prefetch.dart';

/// The pure sibling-selection half of the season skip-segment prefetch
/// (issue #75): which episodes of the folder the user is playing from get
/// their skip segments fetched while online, so an OFFLINE play of any of
/// them still shows the pill.
void main() {
  group('episodeNumbersForPrefetch', () {
    test('parses SxxEyy names, excludes the current episode, sorts', () {
      expect(
        episodeNumbersForPrefetch(
          siblings: [
            (name: 'Show S01E01.mkv', seasonNumber: null, episodeNumber: null),
            (name: 'Show S01E02.mkv', seasonNumber: null, episodeNumber: null),
            (name: 'Show S01E10.mkv', seasonNumber: null, episodeNumber: null),
          ],
          currentSeason: 1,
          currentEpisode: 1,
          folderSeason: 1,
        ),
        [2, 10],
      );
    });

    test('structured Jellyfin numbers win over the name', () {
      expect(
        episodeNumbersForPrefetch(
          siblings: [
            (name: 'Pilot', seasonNumber: 1, episodeNumber: 1),
            (name: 'Deep Throat', seasonNumber: 1, episodeNumber: 2),
          ],
          currentSeason: 1,
          currentEpisode: 1,
          folderSeason: null,
        ),
        [2],
      );
    });

    test('anime [01] folders use folderSeason as the season', () {
      expect(
        episodeNumbersForPrefetch(
          siblings: [
            (name: 'Show [01].mkv', seasonNumber: null, episodeNumber: null),
            (name: 'Show [02].mkv', seasonNumber: null, episodeNumber: null),
          ],
          currentSeason: 3,
          currentEpisode: 1,
          folderSeason: 3,
        ),
        [2],
      );
    });

    test('other seasons and non-episode files are excluded', () {
      expect(
        episodeNumbersForPrefetch(
          siblings: [
            (name: 'Show S02E01.mkv', seasonNumber: null, episodeNumber: null),
            (name: 'Show S01E05.mkv', seasonNumber: null, episodeNumber: null),
            (
              name: 'behind-the-scenes.mkv',
              seasonNumber: null,
              episodeNumber: null
            ),
          ],
          currentSeason: 1,
          currentEpisode: 5,
          folderSeason: 1,
        ),
        isEmpty,
      );
    });

    test('duplicates collapse and the current episode never appears twice', () {
      expect(
        episodeNumbersForPrefetch(
          siblings: [
            (name: 'Show S01E01.mkv', seasonNumber: null, episodeNumber: null),
            (name: 'Show S01E01.mkv', seasonNumber: null, episodeNumber: null),
            (
              name: 'Show S01E01 1080p.mkv',
              seasonNumber: null,
              episodeNumber: null
            ),
          ],
          currentSeason: 1,
          currentEpisode: 1,
          folderSeason: 1,
        ),
        isEmpty,
      );
    });
  });
}
