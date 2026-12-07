import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/services/series_track_store.dart';
import 'package:dream_player/utils/series_track_pref.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('seriesKeyFor', () {
    test('prefers the TMDB provider key when metadata resolved', () {
      expect(
        seriesKeyFor(
          providerKey: 'tmdb:1399',
          seriesName: 'Game of Thrones',
          fileTitle: 'Game.of.Thrones.S01E02.mkv',
        ),
        'tmdb:1399',
      );
    });

    test('falls back to the series name (Jellyfin) then the parsed title', () {
      expect(
        seriesKeyFor(providerKey: null, seriesName: 'Dark', fileTitle: 's.mkv'),
        'name:dark',
      );
      expect(
        seriesKeyFor(
          providerKey: null,
          seriesName: null,
          fileTitle: 'Dark.S01E05.mkv',
        ),
        'name:dark',
      );
    });

    test('returns null for a movie or an unparseable title', () {
      expect(
        seriesKeyFor(providerKey: null, seriesName: null, fileTitle: 'Inception.mkv'),
        isNull,
      );
    });

    test('normalizes case and padding in the fallback key', () {
      expect(
        seriesKeyFor(providerKey: '', seriesName: '  The Office ', fileTitle: 'x.mkv'),
        'name:the office',
      );
    });
  });

  group('TrackPreference', () {
    test('round-trips through JSON, keeping nulls', () {
      const pref = TrackPreference(language: 'eng', codecs: 'dts-hd', label: null);
      final back = TrackPreference.fromJson(pref.toJson());
      expect(back.language, 'eng');
      expect(back.codecs, 'dts-hd');
      expect(back.label, isNull);
    });

    test('isEmpty when nothing is set', () {
      expect(const TrackPreference().isEmpty, isTrue);
      expect(const TrackPreference(language: 'eng').isEmpty, isFalse);
    });

    test('fromJson tolerates junk', () {
      expect(TrackPreference.fromJson(null).isEmpty, isTrue);
      expect(TrackPreference.fromJson('nope').isEmpty, isTrue);
    });
  });

  group('matchTrackIndex', () {
    const tracks = <TrackInfo>[
      TrackInfo(index: 0, language: 'jpn', codecs: 'flac', label: 'Japanese'),
      TrackInfo(index: 1, language: 'eng', codecs: 'dts-hd', label: 'DTS-HD MA 5.1'),
      TrackInfo(index: 2, language: 'eng', codecs: 'truehd', label: 'TrueHD Atmos'),
    ];

    test('picks the language match', () {
      expect(
        matchTrackIndex(tracks, const TrackPreference(language: 'jpn')),
        0,
      );
    });

    test('codecs breaks ties inside one language', () {
      expect(
        matchTrackIndex(
          tracks,
          const TrackPreference(language: 'eng', codecs: 'truehd'),
        ),
        2,
      );
      expect(
        matchTrackIndex(
          tracks,
          const TrackPreference(language: 'eng', codecs: 'DTS-HD MA'),
        ),
        1,
      );
    });

    test('label contains is the next tie-break', () {
      expect(
        matchTrackIndex(tracks, const TrackPreference(language: 'eng', label: 'atmos')),
        2,
      );
    });

    test('the default flag breaks remaining ties', () {
      const withDefault = <TrackInfo>[
        TrackInfo(index: 0, language: 'eng', codecs: 'aac'),
        TrackInfo(index: 1, language: 'eng', codecs: 'aac', isDefault: true),
      ];
      expect(matchTrackIndex(withDefault, const TrackPreference(language: 'eng')), 1);
    });

    test('returns null when the language is not available (never guesses)', () {
      expect(
        matchTrackIndex(tracks, const TrackPreference(language: 'ger')),
        isNull,
      );
    });

    test('a preference without a language matches the first track', () {
      expect(matchTrackIndex(tracks, const TrackPreference(label: 'zzz')), 0);
    });
  });

  group('SeriesTrackStore', () {
    test('audio preference round-trips per series key', () async {
      await SeriesTrackStore.saveAudio(
        'tmdb:1399',
        const TrackPreference(language: 'eng', codecs: 'truehd'),
      );
      expect(
        (await SeriesTrackStore.loadAudio('tmdb:1399'))?.language,
        'eng',
      );
      expect(await SeriesTrackStore.loadAudio('tmdb:27205'), isNull);
    });

    test('subtitle preferences are stored separately from audio', () async {
      await SeriesTrackStore.saveAudio('k', const TrackPreference(language: 'eng'));
      await SeriesTrackStore.saveSubtitle('k', const TrackPreference(language: 'fre'));
      expect((await SeriesTrackStore.loadAudio('k'))?.language, 'eng');
      expect((await SeriesTrackStore.loadSubtitle('k'))?.language, 'fre');
    });

    test('saving twice keeps the latest', () async {
      await SeriesTrackStore.saveAudio('k', const TrackPreference(language: 'jpn'));
      await SeriesTrackStore.saveAudio('k', const TrackPreference(language: 'ger'));
      expect((await SeriesTrackStore.loadAudio('k'))?.language, 'ger');
    });

    test('an empty preference is not stored and clears the old value', () async {
      await SeriesTrackStore.saveAudio('k', const TrackPreference(language: 'jpn'));
      await SeriesTrackStore.saveAudio('k', const TrackPreference());
      expect(await SeriesTrackStore.loadAudio('k'), isNull);
    });

    test('clear removes the entry', () async {
      await SeriesTrackStore.saveSubtitle('k', const TrackPreference(language: 'eng'));
      await SeriesTrackStore.clearSubtitle('k');
      expect(await SeriesTrackStore.loadSubtitle('k'), isNull);
    });

    test('an empty key is a no-op', () async {
      await SeriesTrackStore.saveAudio('', const TrackPreference(language: 'eng'));
      expect(await SeriesTrackStore.loadAudio(''), isNull);
    });
  });

  group('player_screen wiring (source-reading)', () {
    late String src;

    setUpAll(() {
      src = File('lib/screens/player_screen.dart').readAsStringSync();
    });

    test('a user audio pick on either engine saves the series preference', () {
      expect(
        src.contains(
          "AudioTrackStore.save(_resumeKey, engine: 'media3', trackIndex: choice);\n      final pickedAudio",
        ),
        isTrue,
        reason: 'media3 pick must record the series preference',
      );
      expect(
        src.contains(
          "AudioTrackStore.save(_resumeKey, engine: 'mpv', trackIndex: choice.id);\n        _saveSeriesAudioPref(",
        ),
        isTrue,
        reason: 'mpv pick must record the series preference',
      );
    });

    test('subtitle picks save a language-only series preference', () {
      expect(src.contains('_saveSeriesSubtitlePref(language:'), isTrue);
      // A bare label must never be saved (it would match the wrong track).
      expect(
        src.contains("_saveSeriesSubtitlePref(language: sub?.language);"),
        isTrue,
      );
    });

    test('series preferences load only without a per-file pick', () {
      expect(
        src.contains('await _loadSeriesTrackPrefs(video);'),
        isTrue,
      );
      expect(
        src.contains(
          'if (_pendingAudioTrackRestore != null || widget.startFromBeginning) return;',
        ),
        isTrue,
        reason: 'per-file pick and Watch from beginning must win',
      );
    });

    test('the series audio restore applies the matched track on both engines', () {
      expect(
        src.contains('if (!_seriesAudioRestoreTried && _audioTracks.isNotEmpty)'),
        isTrue,
        reason: 'media3 restore site',
      );
      expect(
        src.contains('} else if (!_seriesAudioRestoreTried) {'),
        isTrue,
        reason: 'mpv restore site runs before the container-default pin',
      );
      // The mpv site must keep the default pin as fallback.
      expect(
        src.contains('if (!_mpvAudioDefaultApplied) {\n            unawaited(_pinMpvDefaultAudio(player, real));\n          }\n        } else if (!_mpvAudioDefaultApplied) {'),
        isTrue,
      );
    });

    test('the series subtitle restore runs before the reading-language pick', () {
      final restore = src.indexOf('_seriesSubtitleRestoreTried = true;');
      final reading = src.indexOf('Future.microtask(() => _maybeAutoSelectReading(e.subtitleTracks));');
      expect(restore, greaterThan(-1));
      expect(reading, greaterThan(restore),
          reason: 'the series preference must be consulted first');
    });

    test('a preference without language/codec is never saved', () {
      expect(
        src.contains(
          'if ((lang == null || lang.isEmpty) && (codec == null || codec.isEmpty)) return;',
        ),
        isTrue,
      );
    });
  });
}