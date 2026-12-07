import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../utils/series_track_pref.dart';

/// Remembers the user's audio / subtitle track choice per SERIES, so every
/// episode after the first opens on the same language/codec.
///
/// Engine-agnostic: the preference is saved as language/codec/label and
/// matched against each file's own track list (indices and MPV track ids
/// differ per episode, so a stored index would be wrong). Per-file picks stay
/// in [AudioTrackStore] and still win.
class SeriesTrackStore {
  SeriesTrackStore._();

  static const _audioPrefix = 'dreamplayer.audioSeriesPref.';
  static const _subtitlePrefix = 'dreamplayer.subtitleSeriesPref.';

  static Future<void> saveAudio(
    String seriesKey,
    TrackPreference pref,
  ) =>
      _save(_audioPrefix, seriesKey, pref);

  static Future<TrackPreference?> loadAudio(String seriesKey) =>
      _load(_audioPrefix, seriesKey);

  static Future<void> clearAudio(String seriesKey) =>
      _clear(_audioPrefix, seriesKey);

  static Future<void> saveSubtitle(
    String seriesKey,
    TrackPreference pref,
  ) =>
      _save(_subtitlePrefix, seriesKey, pref);

  static Future<TrackPreference?> loadSubtitle(String seriesKey) =>
      _load(_subtitlePrefix, seriesKey);

  static Future<void> clearSubtitle(String seriesKey) =>
      _clear(_subtitlePrefix, seriesKey);

  static Future<void> _save(
    String prefix,
    String seriesKey,
    TrackPreference pref,
  ) async {
    if (seriesKey.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    final key = '$prefix$seriesKey';
    if (pref.isEmpty) {
      await p.remove(key);
      return;
    }
    await p.setString(key, jsonEncode(pref.toJson()));
  }

  static Future<TrackPreference?> _load(
    String prefix,
    String seriesKey,
  ) async {
    if (seriesKey.isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('$prefix$seriesKey');
    if (raw == null || raw.isEmpty) return null;
    try {
      final pref = TrackPreference.fromJson(jsonDecode(raw));
      return pref.isEmpty ? null : pref;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _clear(String prefix, String seriesKey) async {
    if (seriesKey.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.remove('$prefix$seriesKey');
  }
}