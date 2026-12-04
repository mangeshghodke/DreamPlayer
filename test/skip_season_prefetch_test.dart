import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Pins the wiring of the season skip-segment prefetch (issue #75): the player
/// must ask the three community sources in chain order (.app first - its reads
/// are not rate-limited - then theintrodb.org, then AniSkip), must start the
/// folder-scoped prefetch only once a source has actually ANSWERED (so an
/// offline play spends no timeouts on siblings), and that prefetch must be
/// scoped to the playing folder's siblings and latched per show+season.
///
/// The player screen needs a live platform view, so the contract is read out
/// of the source - the same pattern as skip_lookup_cold_cache_test.dart.
void main() {
  final source = File('lib/screens/player_screen.dart').readAsStringSync();

  String section(String startMarker, String endMarker) {
    final start = source.indexOf(startMarker);
    if (start < 0) fail('$startMarker moved');
    final end = source.indexOf(endMarker, start);
    if (end <= start) fail('$endMarker not found after $startMarker');
    return source.substring(start, end);
  }

  String codeOf(String text) => text
      .split('\n')
      .map((l) {
        final i = l.indexOf('//');
        return i >= 0 ? l.substring(0, i) : l;
      })
      .join('\n');

  test('the TV chain is .app, .org, then AniSkip', () {
    final chain = codeOf(section(
        'void _maybeRemoteSkipLookup()', 'Future<bool> _mergeRemoteSegments('));
    expect(chain.contains('IntroDbAppClient().mediaSegments'), isTrue);
    expect(chain.indexOf('IntroDbAppClient().mediaSegments'),
        lessThan(chain.indexOf('IntroDbClient().mediaSegments')));
    expect(chain.indexOf('IntroDbClient().mediaSegments'),
        lessThan(chain.indexOf('AniskipClient().segmentsForEpisode')));
  });

  test('the movie chain is .app, then .org (no AniSkip - no MAL bridge)', () {
    final movie = codeOf(section(
        '// Movie: api.introdb.app and TheIntroDB', 'Future<bool> _mergeRemoteSegments('));
    expect(movie.contains('IntroDbAppClient().mediaSegments'), isTrue);
    expect(movie.contains('AniskipClient().segmentsForEpisode'), isFalse);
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
}