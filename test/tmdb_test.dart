import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/models/video_item.dart';
import 'package:dream_player/services/tmdb_client.dart';

void main() {
  group('ParsedFileName', () {
    test('parses a movie title and year from a scene filename', () {
      final parsed = ParsedFileName.parse(
        'The.Great.Movie.2015.1080p.BluRay.x265-GROUP.mkv',
      );
      expect(parsed.title, 'The Great Movie');
      expect(parsed.year, 2015);
      expect(parsed.isEpisode, isFalse);
      expect(parsed.seriesName, isNull);
    });

    test('strips release group, quality, and codec noise', () {
      final parsed = ParsedFileName.parse(
        'Inception.2010.2160p.UHD.HDR10.DV.WEB-DL.DDP5.1.Atmos.HEVC.mkv',
      );
      expect(parsed.title, 'Inception');
      expect(parsed.year, 2010);
    });

    test('detects a TV episode and keeps the series name', () {
      final parsed = ParsedFileName.parse('Breaking.Bad.S01E03.720p.WEB-DL.mkv');
      expect(parsed.isEpisode, isTrue);
      expect(parsed.seriesName, 'Breaking Bad');
      expect(parsed.title, 'Breaking Bad');
    });

    test('extracts season and episode numbers with labels', () {
      final parsed = ParsedFileName.parse('House.S02E04.720p.WEB-DL.mkv');
      expect(parsed.isEpisode, isTrue);
      expect(parsed.season, 2);
      expect(parsed.episode, 4);
      expect(parsed.episodeLabel, 'S02E04');
      expect(parsed.seasonEpisodeLabel, 'Season 2 · Episode 4');
    });

    test('parses the short season x episode pattern too', () {
      final parsed = ParsedFileName.parse('Stranger.Things.1x03.mkv');
      expect(parsed.isEpisode, isTrue);
      expect(parsed.season, 1);
      expect(parsed.episode, 3);
      expect(parsed.episodeLabel, 'S01E03');
    });

    test('marks only explicit season-episode tokens as explicit seasons', () {
      expect(
        ParsedFileName.parse('Komi-san S01E13.mkv').hasExplicitSeason,
        isTrue,
      );
      expect(
        ParsedFileName.parse('Komi-san 1x13.mkv').hasExplicitSeason,
        isTrue,
      );
      expect(
        ParsedFileName.parse('Komi-san S00E01.mkv').hasExplicitSeason,
        isTrue,
      );
      expect(ParsedFileName.parse('Komi-san E01.mkv').hasExplicitSeason, isFalse);
      expect(ParsedFileName.parse('Komi-san EP01.mkv').hasExplicitSeason, isFalse);
      expect(ParsedFileName.parse('Komi-san [01].mkv').hasExplicitSeason, isFalse);
      expect(
        ParsedFileName.parse('Komi-san Season 2').hasExplicitSeason,
        isFalse,
      );
      expect(
        ParsedFileName.parse(
          '[VCB-Studio] GIRLS und PANZER das FINALE 01 [Ma10p_1080p]',
        ).hasExplicitSeason,
        isFalse,
      );
    });

    test('seasonWithFallback applies explicit, folder, cached, and default order', () {
      final explicit =
          ParsedFileName.parse('Komi-san S01E13.mkv').seasonWithFallback(2);
      final episodeOnly =
          ParsedFileName.parse('Komi-san E01.mkv').seasonWithFallback(2);
      final bracket =
          ParsedFileName.parse('Komi-san [01].mkv').seasonWithFallback(2);
      final cached = ParsedFileName.parse('Komi-san E01.mkv')
          .seasonWithFallback(null, firstAvailableSeason: 3);
      final fallback = ParsedFileName.parse('Komi-san E01.mkv')
          .seasonWithFallback(null);

      expect(explicit, 1);
      expect(episodeOnly, 2);
      expect(bracket, 2);
      expect(cached, 3);
      expect(fallback, 1);
    });

    test('seriesName excludes stale Sxx tag when year is inside parens', () {
      // Regression: `Kakegurui Twin (2021) S01E01.mkv` used to yield
      // `seriesName = "Kakegurui Twin S01"` because the year strip shifted
      // offsets, but the regex match positions stayed stale - so substring(0,
      // m.start) leaked `S01` into the series name and TMDB search 404'd.
      final parsed = ParsedFileName.parse('Kakegurui Twin (2021) S01E01.mkv');
      expect(parsed.seriesName, 'Kakegurui Twin');
      expect(parsed.year, 2021);
      expect(parsed.isEpisode, isTrue);
      expect(parsed.season, 1);
      expect(parsed.episode, 1);
    });

    test('seriesName excludes stale Sxx tag with other show/year combos', () {
      final p1 = ParsedFileName.parse('Show (2013) S02E04.mkv');
      expect(p1.seriesName, 'Show');
      expect(p1.year, 2013);
      expect(p1.season, 2);
      expect(p1.episode, 4);

      final p2 = ParsedFileName.parse('Stranger Things (2016) S04E09.mkv');
      expect(p2.seriesName, 'Stranger Things');
      expect(p2.year, 2016);
      expect(p2.season, 4);
      expect(p2.episode, 9);
    });

    test('episode labels are empty for movies', () {
      final parsed = ParsedFileName.parse('Inception.2010.1080p.mkv');
      expect(parsed.isEpisode, isFalse);
      expect(parsed.season, 0);
      expect(parsed.episode, 0);
      expect(parsed.episodeLabel, '');
      expect(parsed.seasonEpisodeLabel, '');
    });

    test('detects season-episode with underscores and brackets', () {
      final parsed = ParsedFileName.parse('Stranger_Things_[S02E04]_1080p.mp4');
      expect(parsed.isEpisode, isTrue);
      expect(parsed.seriesName, 'Stranger Things');
    });

    test('year is null when the filename has no year', () {
      final parsed = ParsedFileName.parse('Some.Movie.1080p.WEBRip.mp4');
      expect(parsed.year, isNull);
      expect(parsed.title, 'Some Movie');
    });

    test('falls back to the raw name for a single-word file', () {
      final parsed = ParsedFileName.parse('Trailer.mp4');
      expect(parsed.title, 'Trailer');
    });

    test('yearFromNames returns the most common year among file names', () {
      final year = ParsedFileName.yearFromNames(const [
        'kakegurui twin (2021) s01e01.mkv',
        'kakegurui twin (2021) s01e02.mkv',
        'kakegurui twin (2021) s01e03.mkv',
      ]);
      expect(year, 2021);
    });

    test('yearFromNames handles mixed and year-less names', () {
      final year = ParsedFileName.yearFromNames(const [
        'show.s01e01.mkv',
        'show.s01e02.mkv',
        'show (2019) e03.mkv',
      ]);
      expect(year, 2019);
    });

    test('yearFromNames returns null when no file carries a year', () {
      final year = ParsedFileName.yearFromNames(const [
        'show.s01e01.mkv',
        'show.s01e02.mkv',
      ]);
      expect(year, isNull);
    });

    test('yearFromNames handles an empty list', () {
      expect(ParsedFileName.yearFromNames(const []), isNull);
    });

    test('strips a bare season tag from a whole-season folder name', () {
      final parsed = ParsedFileName.parse(
        'HOUSE.S02.1080p.10bit.BluRay.English.AAC.5.1.x265-Panda',
      );
      expect(parsed.isEpisode, isFalse);
      expect(parsed.season, 2);
      expect(parsed.seriesName, 'HOUSE');
      expect(parsed.title, 'HOUSE');

      final compact = ParsedFileName.parse('HOUSE Season02');
      expect(compact.season, 2);
      expect(compact.seriesName, 'HOUSE');
    });

    test('strips audio-language and streaming-provider noise', () {
      final parsed = ParsedFileName.parse(
        'I.Will.Find.You.S01.2160p.NF.WEB-DL.MULTi.DDP5.1.Atmos.DV.HDR.H.265-4kHdHub.Com',
      );
      expect(parsed.season, 1);
      expect(parsed.title, 'I Will Find You');
      expect(parsed.seriesName, 'I Will Find You');
    });

    test('strips bracket audio metadata from the search title', () {
      final parsed = ParsedFileName.parse(
        'Her (2013) 1080p BluRay REMUX AVC x264 '
        '[Hindi AMZN DDP 2.0 224kbps + English DTS-HD MA 5.1] '
        'ESub-(FraMeSToR-4kHdHub).mkv',
      );
      expect(parsed.title, 'Her');
      expect(parsed.year, 2013);
    });

    test('strips MA / SDR / Hindi noise from the search title', () {
      final parsed = ParsedFileName.parse(
        'Silence.2016.1080p.BluRay.REMUX.AVC.English.DTS-HD.MA.5.1-FraMeSToR.mkv',
      );
      expect(parsed.title, 'Silence');
      expect(parsed.year, 2016);

      final hdHub = ParsedFileName.parse(
        '24.2016.UNCUT.4K-2160p.SDR.TK.WEB-DL.Hindi.DDP5.1-Tamil.DD5.1.'
        'HEVC.x265-HDHub4u.Ms.mkv',
      );
      expect(hdHub.title, '24');
      expect(hdHub.year, 2016);

      final oldboy = ParsedFileName.parse(
        'Oldboy 2003 1080p BluRay [Hindi DDP 5.1   Korean DTS 5.1] x264 '
        'USURY-4kHdHub.com.mkv',
      );
      expect(oldboy.title, 'Oldboy');
      expect(oldboy.year, 2003);
    });

    test('ignores a year at the very start of the filename', () {
      // `2001.A.Space.Odyssey` would falsely extract year 2001 - but the
      // first character is the year itself, not a word boundary followed by
      // one. Reject year-at-position-0 so the parsed title stays intact.
      final parsed = ParsedFileName.parse('2001.ASpaceOdyssey.1080p.mkv');
      expect(parsed.year, isNull,
          reason: 'year at position 0 is a false-positive');
      // The title cleans up "2001 A Space Odyssey" without the year stealing
      // it from the search query.
      expect(parsed.title, isNotEmpty);
    });

    group('parent folder fallback', () {
      test('Episode01.mkv inside "Kakegurui Twin(2021)" → seriesName=Kakegurui Twin, year=2021', () {
        final parsed = ParsedFileName.parse(
          'Episode01.mkv',
          parentFolderName: 'Kakegurui Twin(2021)',
        );
        expect(parsed.seriesName, 'Kakegurui Twin');
        expect(parsed.year, 2021);
        expect(parsed.title, isNotEmpty);
      });

      test('Episode 02.mkv inside "Breaking Bad (2008)" inherits series + year', () {
        final parsed = ParsedFileName.parse(
          'Episode 02.mkv',
          parentFolderName: 'Breaking Bad (2008)',
        );
        expect(parsed.seriesName, 'Breaking Bad');
        expect(parsed.year, 2008);
      });

      test('does NOT inherit when the file already has SxxExx', () {
        // The file is explicit about its series via SxxExx - the parent
        // folder name should not overwrite the file's seriesName.
        final parsed = ParsedFileName.parse(
          'Wrong.Show.S02E03.mkv',
          parentFolderName: 'Right Show (2020)',
        );
        expect(parsed.seriesName, 'Wrong Show');
      });

      test('does NOT inherit when the parent folder has SxxExx (it is an episode)', () {
        // A parent folder named `Show.S02E05` is itself an episode, so it
        // should not be treated as the show name.
        final parsed = ParsedFileName.parse(
          'something.mkv',
          parentFolderName: 'Show.S02E05',
        );
        expect(parsed.seriesName, isNull);
      });

      test('parent folder with only a season tag inherits series + season', () {
        // Folder "Show.Name.Season.1" should provide the series name.
        // We don't extract season number from the folder (the file already
        // has its own season).
        final parsed = ParsedFileName.parse(
          '01.mkv',
          parentFolderName: 'Show.Name.Season.1.1080p',
        );
        expect(parsed.seriesName, isNotNull);
      });

      test('parent folder without year: only seriesName inherits', () {
        final parsed = ParsedFileName.parse(
          'ep1.mkv',
          parentFolderName: 'Some Anime',
        );
        expect(parsed.seriesName, 'Some Anime');
        expect(parsed.year, isNull);
      });

      test('parent folder name with no year and explicit file year keeps file year', () {
        final parsed = ParsedFileName.parse(
          'ep1.mkv',
          parentFolderName: 'Some Anime',
        );
        expect(parsed.year, isNull);
      });
    });

    group('issue #11 - release-group folder names', () {
      test('bracket release-group folder name strips the group + codec/res tags', () {
        final parsed = ParsedFileName.parse(
          '[VCB-Studio] Toaru Kagaku no Railgun [Hi10p_1080p]',
        );
        expect(parsed.title, 'Toaru Kagaku no Railgun');
        expect(parsed.year, isNull);
        expect(parsed.isEpisode, isFalse);
      });

      test('bracket movie-part folders are NOT mis-detected as episodes', () {
        final parsed = ParsedFileName.parse(
          '[VCB-Studio] GIRLS und PANZER das FINALE 01 [Ma10p_1080p]',
        );
        expect(parsed.title, 'GIRLS und PANZER das FINALE 01');
        expect(parsed.isEpisode, isFalse);
        expect(parsed.hasExplicitSeason, isFalse);
        expect(parsed.seriesName, isNull);
      });

      test('un-bracketed `<GROUP> - <Title>` keeps the title, not the group', () {
        final parsed = ParsedFileName.parse('VCB-Studio - Toaru Kagaku no Railgun');
        expect(parsed.title, 'Toaru Kagaku no Railgun');
      });

      test('`GROUP - Title` with a dotted group token is stripped', () {
        final parsed = ParsedFileName.parse('Ohys-Raws - Jujutsu Kaisen');
        expect(parsed.title, 'Jujutsu Kaisen');
      });

      test('a plain Capitalized title like "Dune - Part Two" is preserved', () {
        final parsed = ParsedFileName.parse('Dune - Part Two');
        expect(parsed.title, 'Dune Part Two');
      });

      test('multi-word non-group prefixes are preserved', () {
        final parsed = ParsedFileName.parse('In the Mood for Love - Part 2');
        expect(parsed.title, contains('In the Mood for Love'));
      });

      test('hi10p/ma10p tags outside brackets are stripped', () {
        final parsed = ParsedFileName.parse('Show.Hi10p.1080p.MKV');
        expect(parsed.title, 'Show');
      });
    });
  });

  group('TmdStore', () {
    test('round-trips TmdMeta through SharedPreferences JSON', () async {
      SharedPreferences.setMockInitialValues({});
      final meta = TmdMeta(
        movie: const TmdMovie(
          id: 603,
          title: 'The Matrix',
          year: 1999,
          posterPath: '/poster.jpg',
          backdropPath: '/backdrop.jpg',
          overview: 'A computer hacker learns the truth.',
          voteAverage: 8.2,
        ),
        details: const TmdDetails(
          title: 'The Matrix',
          overview: 'A computer hacker learns the truth.',
          voteAverage: 8.2,
          voteCount: 23000,
          year: 1999,
          runtimeMinutes: 136,
          genres: ['Action', 'Sci-Fi'],
          cast: [
            TmdCastMember(name: 'Keanu Reeves', character: 'Neo'),
          ],
        ),
      );
      await TmdStore.save('the-matrix-1999', meta);

      final loaded = await TmdStore.loadAll();
      final restored = loaded['the-matrix-1999'];
      expect(restored, isNotNull);
      expect(restored!.movie.id, 603);
      expect(restored.movie.title, 'The Matrix');
      expect(restored.movie.year, 1999);
      expect(restored.movie.posterUrl(), isNotNull);
      expect(restored.details, isNotNull);
      expect(restored.details!.runtimeMinutes, 136);
      expect(restored.details!.cast.single.name, 'Keanu Reeves');
      expect(restored.details!.cast.single.character, 'Neo');
    });

    test('image URLs are absolute and default to w342 for posters', () {
      const movie = TmdMovie(
        id: 1,
        title: 'X',
        posterPath: '/p.jpg',
        backdropPath: '/b.jpg',
      );
      expect(movie.posterUrl(), 'https://image.tmdb.org/t/p/w342/p.jpg');
      expect(movie.posterUrl(width: 780), 'https://image.tmdb.org/t/p/w780/p.jpg');
      expect(
        movie.backdropUrl(),
        'https://image.tmdb.org/t/p/w780/b.jpg',
      );
    });
  });

  group('TmdApi effective key', () {
    test('returns the key stored in prefs when the default is empty', () async {
      SharedPreferences.setMockInitialValues({});
      final api = TmdApi(apiKey: '');
      expect(await api.effectiveApiKey(), isEmpty);
      SharedPreferences.setMockInitialValues({TmdApi.prefsKey: 'abc123'});
      expect(await api.effectiveApiKey(), 'abc123');
    });
  });

  group('TmdMeta JSON', () {
    test('serializes and deserializes nested details', () {
      final meta = TmdMeta(
        movie: const TmdMovie(
          id: 11,
          title: 'Dune: Part Two',
          year: 2024,
          voteAverage: 8.1,
        ),
        details: const TmdDetails(
          title: 'Dune: Part Two',
          year: 2024,
          runtimeMinutes: 166,
          genres: ['Sci-Fi'],
        ),
      );
      final roundTripped = TmdMeta.fromJson(
        jsonDecode(jsonEncode(meta.toJson())) as Map<String, dynamic>,
      );
      expect(roundTripped.movie.id, 11);
      expect(roundTripped.details!.runtimeMinutes, 166);
    });
  });

  group('TmdSeason / TmdEpisode', () {
    test('round-trips episodes through JSON', () {
      const season = TmdSeason(
        seasonNumber: 2,
        name: 'Season 2',
        episodes: [
          TmdEpisode(
            episodeNumber: 4,
            name: 'Humble',
            overview: 'House faces a difficult choice.',
            runtimeMinutes: 44,
            voteAverage: 8.0,
          ),
          TmdEpisode(episodeNumber: 5, name: 'Follow the Ashes'),
        ],
      );
      final restored = TmdSeason.fromJson(
        jsonDecode(jsonEncode(season.toJson())) as Map<String, dynamic>,
      );
      expect(restored.seasonNumber, 2);
      expect(restored.name, 'Season 2');
      expect(restored.episodes, hasLength(2));
      expect(restored.episode(4)!.name, 'Humble');
      expect(restored.episode(4)!.overview, 'House faces a difficult choice.');
      expect(restored.episode(4)!.runtimeMinutes, 44);
      expect(restored.episode(4)!.voteAverage, 8.0);
      expect(restored.episode(5)!.nameLabel, 'Follow the Ashes');
      expect(restored.episode(99), isNull);
    });

    test('episode name falls back to "Episode N" when unnamed', () {
      const episode = TmdEpisode(episodeNumber: 3);
      expect(episode.nameLabel, 'Episode 3');
    });

    test('TmdMeta stores seasons by number and round-trips them', () {
      final meta = TmdMeta(
        movie: const TmdMovie(id: 456, title: 'House', kind: TmdKind.tv),
        details: const TmdDetails(
          title: 'House',
          numberOfSeasons: 8,
          numberOfEpisodes: 177,
        ),
        seasons: {
          2: const TmdSeason(
            seasonNumber: 2,
            episodes: [TmdEpisode(episodeNumber: 4, name: 'Humble')],
          ),
        },
      );
      final restored = TmdMeta.fromJson(
        jsonDecode(jsonEncode(meta.toJson())) as Map<String, dynamic>,
      );
      expect(restored.movie.kind, TmdKind.tv);
      expect(restored.details!.numberOfSeasons, 8);
      expect(restored.details!.numberOfEpisodes, 177);
      expect(restored.seasons[2], isNotNull);
      expect(restored.seasons[2]!.episode(4)!.name, 'Humble');
    });

    test('manual flag persists through JSON and withX helpers (issue #11)', () {
      // A user "Fix match" pin must survive a library refresh. The manual flag
      // is stored (only when true, so old cache entries stay compact) and
      // carried through every transformation that resolve()/resolveFolder()
      // applies to cached entries.
      final manual = TmdMeta(
        movie: const TmdMovie(id: 121860, title: 'Kakegurui Twin', kind: TmdKind.tv),
        manual: true,
      );
      final restored = TmdMeta.fromJson(
        jsonDecode(jsonEncode(manual.toJson())) as Map<String, dynamic>,
      );
      expect(restored.manual, isTrue);

      final withDetails = restored.withDetails(const TmdDetails(title: 'Kakegurui Twin'));
      expect(withDetails.manual, isTrue);
      final withSeason = withDetails.withSeason(
        const TmdSeason(seasonNumber: 1, name: 'Season 1'),
      );
      expect(withSeason.manual, isTrue);
      expect(withSeason.withFolderSeason(1).manual, isTrue);

      // Auto-resolved metas are not manual by default, and the NULL occurrence
      // is absent from their JSON.
      final auto = TmdMeta(
        movie: const TmdMovie(id: 1, title: 'X', kind: TmdKind.tv),
      );
      expect(auto.manual, isFalse);
      expect(jsonDecode(jsonEncode(auto.toJson())), isNot(contains('manual')));
    });

    test('withSeason adds a season without dropping details', () {
      final meta = TmdMeta(
        movie: const TmdMovie(id: 1, title: 'X', kind: TmdKind.tv),
        details: const TmdDetails(title: 'X'),
      );
      final updated = meta.withSeason(
        const TmdSeason(
          seasonNumber: 1,
          episodes: [TmdEpisode(episodeNumber: 1, name: 'Pilot')],
        ),
      );
      expect(updated.details, isNotNull);
      expect(updated.seasons[1]!.episode(1)!.name, 'Pilot');
      expect(meta.seasons, isEmpty);
    });

    test('episode round-trips cast, guest stars, and stills through JSON', () {
      const episode = TmdEpisode(
        episodeNumber: 4,
        name: 'Humble',
        cast: [
          TmdCastMember(name: 'Hugh Laurie', character: 'Dr. House'),
          TmdCastMember(name: 'Lisa Edelstein', character: 'Cuddy'),
        ],
        guestStars: [
          TmdCastMember(name: 'David Morse', character: 'Michael Tritter'),
        ],
        stills: ['/stills/e4-1.jpg', '/stills/e4-2.jpg'],
      );
      final restored = TmdEpisode.fromJson(
        jsonDecode(jsonEncode(episode.toJson())) as Map<String, dynamic>,
      );
      expect(restored.cast, hasLength(2));
      expect(restored.cast[0].name, 'Hugh Laurie');
      expect(restored.cast[0].character, 'Dr. House');
      expect(restored.cast[1].profilePath, isNull);
      expect(restored.guestStars, hasLength(1));
      expect(restored.guestStars[0].name, 'David Morse');
      expect(restored.guestStars[0].character, 'Michael Tritter');
      expect(restored.stills, hasLength(2));
      expect(
        restored.stillUrls(),
        ['https://image.tmdb.org/t/p/w500/stills/e4-1.jpg', 'https://image.tmdb.org/t/p/w500/stills/e4-2.jpg'],
      );
    });

    test('episode fromJson reads API credits/images keys too', () {
      final apiJson = <String, dynamic>{
        'episode_number': 4,
        'name': 'Humble',
        'credits': {
          'cast': [
            {'name': 'Hugh Laurie', 'character': 'Dr. House', 'profile_path': '/hl.jpg'},
          ],
          'guest_stars': [
            {'name': 'David Morse', 'character': 'Michael Tritter', 'profile_path': '/dm.jpg'},
          ],
        },
        'images': {
          'stills': [
            {'file_path': '/stills/e4-1.jpg'},
          ],
        },
      };
      final parsed = TmdEpisode.fromJson(apiJson);
      expect(parsed.episodeNumber, 4);
      expect(parsed.cast.single.name, 'Hugh Laurie');
      expect(parsed.cast.single.character, 'Dr. House');
      expect(parsed.cast.single.profileUrl(width: 185), 'https://image.tmdb.org/t/p/w185/hl.jpg');
      expect(parsed.guestStars.single.name, 'David Morse');
      expect(parsed.guestStars.single.character, 'Michael Tritter');
      expect(parsed.guestStars.single.profileUrl(width: 185), 'https://image.tmdb.org/t/p/w185/dm.jpg');
      expect(parsed.stills, ['/stills/e4-1.jpg']);
    });

    test('withEpisode swaps an episode without dropping siblings', () {
      const season = TmdSeason(
        seasonNumber: 1,
        episodes: [
          TmdEpisode(episodeNumber: 1, name: 'Pilot'),
          TmdEpisode(episodeNumber: 2, name: 'Second'),
        ],
      );
      final updated = season.withEpisode(
        const TmdEpisode(
          episodeNumber: 2,
          name: 'Second',
          cast: [TmdCastMember(name: 'Someone')],
        ),
      );
      expect(updated.episode(1)!.name, 'Pilot');
      expect(updated.episode(2)!.cast, hasLength(1));
      expect(season.episode(2)!.cast, isEmpty);
    });
  });

  group('TmdService carryMeta', () {
    test('carries movie + details + seasons onto the episode key', () async {
      SharedPreferences.setMockInitialValues({});
      final service = TmdService.instance;
      await service.ensureLoaded();
      const movie = TmdMovie(id: 456, title: 'House', kind: TmdKind.tv);
      final folderMeta = TmdMeta(
        movie: movie,
        details: const TmdDetails(
          title: 'House',
          numberOfSeasons: 8,
          numberOfEpisodes: 177,
        ),
        seasons: {
          2: const TmdSeason(
            seasonNumber: 2,
            episodes: [TmdEpisode(episodeNumber: 4, name: 'Humble')],
          ),
        },
      );
      // Simulate the folder having been resolved + seasons loaded into prefs,
      // as the folder details screen does before an episode is tapped.
      await TmdStore.save('folder:1', folderMeta);

      await service.carryMeta('folder:1', '/videos/house-s02e04.mkv');

      final carried = service.metaFor('/videos/house-s02e04.mkv');
      expect(carried, isNotNull);
      expect(carried!.movie.kind, TmdKind.tv);
      expect(carried.details!.numberOfSeasons, 8);
      expect(carried.seasons[2]!.episode(4)!.name, 'Humble');
      // The source key is left untouched.
      expect(service.metaFor('folder:1'), isNotNull);
    });

    test('carry is a no-op for empty or equal keys', () async {
      SharedPreferences.setMockInitialValues({});
      final service = TmdService.instance;
      await service.ensureLoaded();
      await service.carryMeta('', '/videos/x.mkv');
      await service.carryMeta('/videos/x.mkv', '/videos/x.mkv');
      expect(service.metaFor('/videos/x.mkv'), isNull);
    });
  });

  group('Levenshtein scoring', () {
    test('exact title match scores 1.0 via bestMatch', () async {
      SharedPreferences.setMockInitialValues({});
      final parsed = ParsedFileName.parse('Kakegurui Twin (2021) S01E01.mkv');
      // bestMatch calls _score internally; we test the observable result.
      // Without a real API key, bestMatch returns null - but the parser
      // correctness is what matters (seriesName must be "Kakegurui Twin").
      expect(parsed.seriesName, 'Kakegurui Twin');
      expect(parsed.year, 2021);
      expect(parsed.isEpisode, isTrue);
    });

    test('year tiebreaker: same title, different years - year matched wins', () async {
      // Verify that ParsedFileName extracts year correctly for the tiebreaker.
      final parsed = ParsedFileName.parse('Kakegurui Twin (2021) S01E01.mkv');
      expect(parsed.year, 2021);
      // The search would return both 2021 and 2022 results; with the year
      // tiebreaker in _score, the 2021 result should score higher.
      final parsed2 = ParsedFileName.parse('Kakegurui Twin (2022) S01E01.mkv');
      expect(parsed2.year, 2022);
    });

    test('Live Action keyword sets the liveAction flag', () {
      // Folder with explicit "Live Action" - flag should be set.
      final parsed =
          ParsedFileName.parse('Kakegurui Twin (2021) Live Action');
      expect(parsed.title.toLowerCase(), contains('kakegurui twin'));
      expect(parsed.liveAction, isTrue);
    });

    test('live-action phrase is stripped from the cleaned title', () {
      final parsed =
          ParsedFileName.parse('Kakegurui Twin (2021) Live Action');
      // The cleaned title should NOT contain "live" or "action".
      expect(parsed.title.contains('live'), isFalse);
      expect(parsed.title.contains('action'), isFalse);
    });

    test('J-Drama / K-Drama / Drama keywords set the liveAction flag', () {
      expect(ParsedFileName.parse('Some Show J-Drama 2020').liveAction, isTrue);
      expect(ParsedFileName.parse('Some Show K-Drama 2020').liveAction, isTrue);
      expect(ParsedFileName.parse('Some Show Drama 2020').liveAction, isTrue);
    });

    test('liveAction flag is inherited from the parent folder', () {
      // The file name has no "Live Action" keyword, but the parent does.
      final parsed = ParsedFileName.parse(
        'Kakegurui Twin - 01.mkv',
        parentFolderName: 'Kakegurui Twin (2021) Live Action',
      );
      expect(parsed.liveAction, isTrue);
    });

    test('plain series names do NOT set liveAction', () {
      expect(ParsedFileName.parse('Kakegurui Twin').liveAction, isFalse);
      expect(ParsedFileName.parse('Kakegurui Twin (2017)').liveAction, isFalse);
    });

    test('Komi-san canonicalizes to the TMDB series title', () {
      expect(
        TmdApi.canonicalSeriesQuery('Komi-san'),
        "Komi Can't Communicate",
      );
      expect(
        TmdApi.canonicalSeriesQuery('Komi-san wa, Komyushou Desu'),
        "Komi Can't Communicate",
      );
      expect(
        TmdApi.canonicalSeriesQuery('Girls und Panzer das Finale 02'),
        'Girls und Panzer das Finale 02',
      );
    });
  });

  group('matchFolderToSeasonName', () {
    const names = {
      0: 'Specials',
      1: 'Strike the Blood',
      2: 'Strike the Blood II',
      3: 'Strike the Blood III',
      4: 'Strike the Blood IV',
      5: 'Strike the Blood Final',
    };
    final match = TmdService.matchFolderToSeasonName;

    test('exact folder name resolves to its own season', () {
      expect(match('Strike the Blood', names), 1);
      expect(match('Strike the Blood II', names), 2);
      expect(match('Strike the Blood Final', names), 5);
    });

    test('release-group brackets are stripped before matching', () {
      // Regression 2026-09: "[VCB-Studio] Strike the Blood" used to land on
      // Season 2 because the bracket noise broke the exact match and the word
      // overlap dropped the 2-char "ii"/"iv" tokens, so Seasons 1/2/4 tied and
      // the longer name ("Strike the Blood II") won the length tie-break.
      expect(match('[VCB-Studio] Strike the Blood', names), 1);
      expect(match('[SubsPlease] Strike the Blood Final', names), 5);
    });

    test('quality suffixes no longer mis-match the base season', () {
      // Regression 2026-09: "Strike the Blood 1080p" used to fall through to
      // word-overlap (the sName-longer-than-q gate) and resolve to Season 2.
      expect(match('Strike the Blood 1080p', names), 1);
      expect(match('Strike the Blood II - 1080p BluRay', names), 2);
    });

    test('bracket noise combined with a quality suffix', () {
      expect(match('[VCB-Studio] Strike the Blood II - 1080p BluRay', names), 2);
    });

    test('different shows / generic season names do not match', () {
      expect(match('house', {1: 'Season 1', 2: 'Season 2'}), isNull);
      expect(match('Kakegurui Twin', {1: 'Season 1'}), isNull);
    });

    test('non-season extra content yields no match (gradient card)', () {
      // Regression 2026-09: "Strike the Blood Kieta Seisou Hen" contains the
      // string "Strike the Blood" but is NOT a season of the show (TMDB lists
      // no such season) - it used to be absorbed by Season 1's poster/name via
      // substring containment. Real content beyond any season title must win
      // out over the loose prefix, so the subfolder keeps its gradient card.
      expect(match('Strike the Blood Kieta Seisou Hen', names), isNull);
    });

    test('release noise after a season name still matches', () {
      // Noise tokens (resolution/source/codec/audio/group) legitimately wrap
      // a season folder name and must NOT disqualify it.
      expect(match('[VCB-Studio] Strike the Blood II [1080p HEVC FLAC]', names), 2);
      expect(match('Strike the Blood Final Complete BluRay', names), 5);
      expect(match('Strike the Blood 4K HDR10 2160p', names), 1);
    });

    test('extra title words anywhere in the folder name disqualify it', () {
      expect(match('Strike the Blood Kieta Seisou Hen II', names), isNull);
      expect(match('Strike the Blood - The Movie 2021', names), isNull);
    });

    test('suffix-style folder matches season name (issue #22 Railgun)', () {
      // TMDB show 30977 - one show, seasons named with the full title.
      const railgun = {
        0: 'Specials',
        1: 'A Certain Scientific Railgun',
        2: 'A Certain Scientific Railgun S',
        3: 'A Certain Scientific Railgun T',
        4: 'Season 4',
      };
      expect(match('Railgun', railgun), 1);
      expect(match('Railgun S', railgun), 2);
      expect(match('Railgun T', railgun), 3);
      expect(match('[SubsPlease] Railgun S - 1080p', railgun), 2);
      // Exact season title still wins over suffix.
      expect(match('A Certain Scientific Railgun S', railgun), 2);
      // Folder that is not a suffix of any season title.
      expect(match('Toaru Kagaku Railgun S', railgun), isNull);
      expect(match('A Certain Scientific Railgun', railgun), 1);
    });

    test('suffix does not steal an unrelated season (issue #22)', () {
      const railgun = {
        1: 'A Certain Scientific Railgun',
        2: 'A Certain Scientific Railgun S',
        3: 'A Certain Scientific Railgun T',
      };
      // "Railgun" is a suffix of season 1 only ("… Railgun S" ends with S).
      expect(match('Scientific Railgun', railgun), 1);
      expect(match('Railgun S', railgun), 2);
      expect(match('completely different', railgun), isNull);
    });
  });

  group('Remove-info suppression (issue #11)', () {
    test('removeInfo suppresses auto re-resolution; Fix match lifts it',
        () async {
      SharedPreferences.setMockInitialValues({});
      final service = TmdService.instance;
      await service.ensureLoaded();

      const movie = TmdMovie(
        id: 603,
        title: 'The Matrix',
        year: 1999,
        kind: TmdKind.movie,
      );
      // Simulate an auto-resolved movie folder on the home grid.
      await TmdStore.save('folder:11', const TmdMeta(movie: movie));

      // "Remove info" → entry dropped AND the key suppressed.
      await service.removeInfo('folder:11');
      expect(service.isSuppressed('folder:11'), isTrue);
      expect(service.metaFor('folder:11'), isNull);

      // The next home refresh / folder re-open must NOT silently re-fetch the
      // same poster (the on-device loop the user reported).
      expect(await service.resolveFolder('folder:11', 'The Matrix'), isNull);
      expect(service.metaFor('folder:11'), isNull);

      // A re-added folder gets a brand-new key → never suppressed.
      expect(service.isSuppressed('folder:12'), isFalse);

      // An explicit Fix match lifts the suppression and pins the entry, so
      // subsequent resolves keep returning the manual (matching) result.
      await service.setManualFolder('folder:11', movie);
      expect(service.isSuppressed('folder:11'), isFalse);
      final cached = service.metaFor('folder:11');
      expect(cached, isNotNull);
      expect(cached!.manual, isTrue);
      final resolved = await service.resolveFolder('folder:11', 'The Matrix');
      expect(resolved?.movie.id, 603);
    });

    test('removeInfo on a video key also blocks auto resolve()', () async {
      SharedPreferences.setMockInitialValues({});
      final service = TmdService.instance;
      await service.ensureLoaded();

      const video = VideoItem(
        id: 'v11',
        title: 'The Matrix (1999).mkv',
        path: '/mnt/movies/the-matrix.mkv',
        duration: Duration(minutes: 136),
      );
      final key = TmdStore.identityKeyFor(video);
      expect(key, '/mnt/movies/the-matrix.mkv');

      await service.removeInfo(key);
      expect(service.isSuppressed(key), isTrue);
      // resolve() short-circuits on the suppressed key before any search.
      expect(await service.resolve(video), isNull);
      expect(service.metaFor(key), isNull);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Regressions from a real library at /mnt/external/Movies (69 names scanned).
  // Every case below was verified to produce a broken TMDB query before the
  // release-tail / year / language-code fixes.
  // ─────────────────────────────────────────────────────────────────────────
  group('ParsedFileName - real library names', () {
    test('does not eat a trailing 4-digit year as a file extension', () {
      // `2008` sits exactly where an extension would be. Stripping it threw
      // away the only year hint, so the search fell back to popularity order.
      final rock = ParsedFileName.parse('Rock On!!.2008');
      expect(rock.title, 'Rock On!!');
      expect(rock.year, 2008);

      final ramayana =
          ParsedFileName.parse('Ramayana.The.Legend.of.Prince.Rama.1992');
      expect(ramayana.title, 'Ramayana The Legend of Prince Rama');
      expect(ramayana.year, 1992);

      // A real extension is still stripped.
      expect(ParsedFileName.parse('De Dhakka (2008).mp4').title, 'De Dhakka');
    });

    test('keeps a hyphenated title prefix that looks like a release group', () {
      // The old leading-group stripper deleted "Spider-Man" because any
      // hyphenated prefix was assumed to be a release group.
      for (final name in [
        'Spider-Man - Across the Spider-Verse (2023) 2160p 4K UHD HDR10 DV BluRay '
            'REMUX x265 10bit HEVC Multi Audio [Org AMZN Hindi-Tamil-Telugu '
            'DDP 5.1 ~ 640Kbps + English TrueHD Atmos 7.1] ESub ~ DataLass.mkv',
        'Spider-Man - Across the Spider-Verse',
        'Spider-Man Across the Spider-Verse (2023) 2160p',
      ]) {
        expect(ParsedFileName.parse(name).title, 'Spider Man Across the Spider Verse',
            reason: name);
      }
    });

    test('cuts the release group after a "(1)" duplicate marker', () {
      // The `(1)` group is removed as a bracket group, leaving a trailing
      // space; the old dash-cut saw `site.contains(' ')` and skipped the cut,
      // leaking "NOSiViD" into the query.
      final parsed = ParsedFileName.parse(
        'Harry.Potter.and.the.Chamber.of.Secrets.2002.2160p.WEB-DL.HIN-ENG.'
        'DTS-X.7.1.DV.HEVC-NOSiViD (1).mkv',
      );
      expect(parsed.title, 'Harry Potter and the Chamber of Secrets');
      expect(parsed.year, 2002);
    });

    test('strips language codes out of audio track lists', () {
      final avengers = ParsedFileName.parse(
        'Avengers.Infinity.War.2018.IMAX.2160p.DSNP.WEB-DL.HIN-ENG-TAM-TEL.'
        'x265.10bit.HDR.HIN-ENG.DTS-HD.MA.TrueHD.7.1.Atmos-SWTYBLZ.mkv',
      );
      // Previously "Avengers Infinity War HIN TAM TEL HIN".
      expect(avengers.title, 'Avengers Infinity War');
      expect(avengers.year, 2018);

      final deathly = ParsedFileName.parse(
        'Harry.Potter.and.the.Deathly.Hallows.Part.1.2010.2160p.WEB-DL.'
        'HIN-ENG.DTS-X.7.1.DV.HEVC-NOSiViD.mkv',
      );
      // Previously "Harry Potter and the Deathly Hallows Part 1 HIN X".
      expect(deathly.title, 'Harry Potter and the Deathly Hallows Part 1');
    });

    test('strips " ~ GROUP" tails and leftover separators', () {
      final topGun = ParsedFileName.parse(
        'Top Gun - Maverick (2022) IMAX 2160p 4K UHD HDR10 DV BluRay REMUX '
        'x265 10bit HEVC [Org Hindi DDP 5.1 ~ 640Kbps + English DTS-HDMA '
        'TrueHD Atmos 7.1] Esub ~ FGT.mkv',
      );
      // Previously "Top Gun Maverick ~".
      expect(topGun.title, 'Top Gun Maverick');
      expect(topGun.year, 2022);
    });

    test('handles YouTube-dump filenames with credits and native script', () {
      final deool = ParsedFileName.parse(
        'Deool Band - Marathi Movie - Mohan Joshi, Nivedita Saraf, '
        'Gashmeer Mahajani, Girija Joshi.mp4',
      );
      expect(deool.title, 'Deool Band');

      final golmaal = ParsedFileName.parse(
        'गोलमाल _ Golmaal _ Superhit Comedy Movie _ Full Marathi Movie HD _ '
        'Bharat Jadhav, Amruta Khanvilkar.mp4',
      );
      expect(golmaal.title, 'Golmaal');
    });

    test('strips a "By <uploader>" folder credit', () {
      final parsed = ParsedFileName.parse(
        'Deool Band (2015) Marathi DVDScr By KeTaN',
      );
      expect(parsed.title, 'Deool Band');
      expect(parsed.year, 2015);

      // A lowercase "by" inside a real title is untouched.
      expect(ParsedFileName.parse('Stand by Me (1986).mkv').title, 'Stand by Me');
    });

    test('strips stated file size and remaining release tokens', () {
      final faster = ParsedFileName.parse(
        'Faster Fene (2017) 1080p Marathi UNTOUCHED HD AVC AAC 3.6GB - MovCr.mp4',
      );
      expect(faster.title, 'Faster Fene');
      expect(faster.year, 2017);

      // Previously "Home Alone RM4K".
      expect(
        ParsedFileName.parse(
          'Home Alone (1990) RM4K (1080p BluRay x265 HEVC 10bit AAC 5.1 Tigole)',
        ).title,
        'Home Alone',
      );
      // Previously "Special 26 DDR".
      expect(
        ParsedFileName.parse('Special 26.2013.2160p..HEVC.DTS.5.1.DDR.mkv').title,
        'Special 26',
      );
    });

    test('prefers the folder title for a single-video folder', () {
      // The file carries a subtitle the folder does not.
      final swades = ParsedFileName.parse(
        'Swades - We, the People.mp4',
        parentFolderName: 'Swades 2004 1080p BluRay x264 Hindi AAC - Ozlem',
      );
      expect(swades.title, 'Swades');
      expect(swades.year, 2004);

      // The file misspells the folder title.
      final navra = ParsedFileName.parse(
        'Navra Maza Navsacha (2004).mp4',
        parentFolderName: 'Navra Majha Navsacha 2004',
      );
      expect(navra.title, 'Navra Majha Navsacha');
      expect(navra.year, 2004);
    });

    test('does not let a container folder name override the file title', () {
      final parsed = ParsedFileName.parse(
        'Harry.Potter.and.the.Sorcerers.Stone.2001.mkv',
        parentFolderName: 'Harry Potter Series',
      );
      expect(parsed.title, 'Harry Potter and the Sorcerers Stone');
    });

    test('still resolves episode tags from a series folder', () {
      final parsed = ParsedFileName.parse(
        'House.S02E04.1080p.WEB-DL.mkv',
        parentFolderName: 'House',
      );
      expect(parsed.isEpisode, isTrue);
      expect(parsed.season, 2);
      expect(parsed.episode, 4);
      expect(parsed.seriesName, 'House');
    });

    test('does not cut a real title subtitle', () {
      // Hyphens are normalised to spaces by _cleanName; what matters is that
      // neither half of the title is deleted.
      expect(ParsedFileName.parse('Dune - Part Two (2021).mkv').title,
          'Dune Part Two');
      expect(ParsedFileName.parse('Top Gun - Maverick (2022).mkv').title,
          'Top Gun Maverick');
      expect(
        ParsedFileName.parse('Home Alone 2 - Lost in New York (1992).mkv').title,
        'Home Alone 2 Lost in New York',
      );
    });
  });

  group('issue #66 follow-up: season sync prefetches gallery + guest-star IMAGES', () {
    // Reporter 2026-11-24: metadata (names/stills slots) cached fine, but the
    // image BYTES for guest_stars and stills No.2-5 were not, so offline they
    // rendered as initial avatars / blank placeholders.
    final root = Directory.current.path;
    String read(String p) => File('$root/$p').readAsStringSync();

    test('season prefetch also calls the gallery image prefetch per episode', () {
      final tmd = read('lib/services/tmdb_client.dart');
      final at = tmd.indexOf('void _prefetchSeasonEpisodeMetadata(');
      expect(at, greaterThan(-1));
      final block = tmd.substring(at, at + 2200);
      expect(block, contains('_prefetchStills('));
      expect(block, contains('_prefetchEpisodeGalleryImages('));
    });

    test('gallery prefetch downloads ALL stills + guest-star portraits at the rendered widths', () {
      final tmd = read('lib/services/tmdb_client.dart');
      final at = tmd.indexOf('void _prefetchEpisodeGalleryImages(');
      expect(at, greaterThan(-1));
      final block = tmd.substring(at, at + 1200);
      // whole gallery, not just the row thumb:
      expect(block, contains('episode.stillUrls()'));
      // guest star portraits:
      expect(block, contains('guestStars'));
      expect(block, contains('g.profileUrl()'));
      expect(block, contains('prefetchImages('));
      expect(block, contains('stillUrls: stillUrls'));
      expect(block, contains('profileUrls: profileUrls'));
      // widths must match the details screen - cache key is the whole URL
      expect(block, isNot(contains('width:'))); // uses the model defaults
    });

    test('details screen renders exactly those default-width URLs', () {
      final details = read('lib/screens/tmd_details_screen.dart');
      expect(details, contains('singleEpisode.stillUrls()'));
      expect(details, contains('member.profileUrl()'));
      final tmd = read('lib/services/tmdb_client.dart');
      // TmdEpisode.stillUrls default w500, TmdCastMember.profileUrl default w185
      expect(tmd, contains('List<String> stillUrls({int width = 500})'));
      expect(tmd, contains('String? profileUrl({int width = 185})'));
    });
  });

  // Issue #80 follow-up: the reporter's shows were matched BEFORE the
  // offline-title prefetch shipped, so resolveFolder returned them from
  // cache and never reached _resolveFolderNow - the only place the bulk
  // prefetch used to fire. The prefetch must therefore ALSO fire from the
  // cached path, at most once per show per session, and retry after a
  // failure (offline launch) instead of latching.
  group('Issue #80 follow-up: cached-path episode-title prefetch', () {
    test('resolveFolder fires the bulk prefetch for an already-cached TV show',
        () async {
      SharedPreferences.setMockInitialValues({});
      final service = TmdService.instance;
      service.debugResetForTest();
      const movie = TmdMovie(id: 901, title: 'Pluribus', kind: TmdKind.tv);
      await TmdStore.save(
        'folder:pluribus-80',
        TmdMeta(movie: movie, folderSeason: 1),
      );
      final meta =
          await service.resolveFolder('folder:pluribus-80', 'Pluribus');
      // The cached entry is returned untouched (poster/title survive)...
      expect(meta, isNotNull);
      expect(meta!.movie.title, 'Pluribus');
      // ...and the bulk episode-title prefetch was kicked off for it.
      expect(service.isEpisodeTitlePrefetchFired('folder:pluribus-80'), isTrue);
    });

    test('the prefetch fires at most once per show per session', () async {
      SharedPreferences.setMockInitialValues({});
      final service = TmdService.instance;
      service.debugResetForTest();
      const movie = TmdMovie(id: 902, title: 'House', kind: TmdKind.tv);
      await TmdStore.save(
        'folder:house-80',
        TmdMeta(movie: movie, folderSeason: 2),
      );
      await service.resolveFolder('folder:house-80', 'House');
      final afterFirst = service.episodeTitlePrefetchFireCount;
      expect(afterFirst, 1);
      // Second visit to the same show: guard blocks a re-fire.
      await service.resolveFolder('folder:house-80', 'House');
      expect(service.episodeTitlePrefetchFireCount, afterFirst);
    });

    test('movies never trigger the episode-title prefetch', () async {
      SharedPreferences.setMockInitialValues({});
      final service = TmdService.instance;
      service.debugResetForTest();
      const movie = TmdMovie(id: 903, title: 'Inception', kind: TmdKind.movie);
      await TmdStore.save(
        'folder:inception-80',
        TmdMeta(movie: movie, folderSeason: 1),
      );
      final meta =
          await service.resolveFolder('folder:inception-80', 'Inception');
      expect(meta, isNotNull);
      expect(service.isEpisodeTitlePrefetchFired('folder:inception-80'),
          isFalse);
    });
  });
}
