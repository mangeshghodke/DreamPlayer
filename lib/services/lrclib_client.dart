import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Online lyrics lookup for audio playback, via **LRCLIB** (lrclib.net) -
/// free, keyless, anonymous-friendly (user request 2026-11-28, after
/// Mpv-infinity's `LyricsRepository`: embedded lyrics first, then LRCLIB).
///
/// - `GET https://lrclib.net/api/get?artist_name=&track_name=&album_name=&duration=`
///   returns one record with `syncedLyrics` (LRC text) and `plainLyrics`;
///   404 means no exact match.
/// - `GET https://lrclib.net/api/search?track_name=&artist_name=&album_name=`
///   returns a list; the first entry with non-empty `syncedLyrics` wins.
///
/// Results (including negatives) are cached in SharedPreferences under
/// `dreamplayer.onlineLyrics`, keyed by the track's resume key, so playback
/// from SMB/USB/offline reuses them without any network.
class LrclibClient {
  LrclibClient({HttpClient? httpClient}) : _http = httpClient;

  static const String baseUrl = 'https://lrclib.net';
  static const String cachePrefsKey = 'dreamplayer.onlineLyrics';

  static final LrclibClient instance = LrclibClient();

  final HttpClient? _http;
  HttpClient get _client => _http ?? HttpClient();

  /// One lookup result. [synced] is raw LRC (may be null), [plain] is the
  /// unsynced text. Both null = known "no lyrics" (negative-cached).
  Future<({String? synced, String? plain})?> fetchFor({
    required String track,
    String? artist,
    String? album,
    int? durationSeconds,
    String? cacheKey,
  }) async {
    final key = cacheKey?.isNotEmpty == true
        ? cacheKey!
        : '${artist ?? ''}|$track|${album ?? ''}';
    final cached = await _readCache(key);
    if (cached != null) return cached;

    ({String? synced, String? plain})? result;
    try {
      result = await _apiGet(track, artist, album, durationSeconds);
      if (result == null || (result.synced == null && result.plain == null)) {
        result = await _apiSearch(track, artist, album);
      }
    } catch (_) {
      return null; // offline / network error - not a negative
    }
    await _writeCache(key, result);
    return result;
  }

  Future<({String? synced, String? plain})?> _apiGet(
    String track,
    String? artist,
    String? album,
    int? durationSeconds,
  ) async {
    final q = <String, String>{'track_name': track};
    if (artist != null && artist.isNotEmpty) q['artist_name'] = artist;
    if (album != null && album.isNotEmpty) q['album_name'] = album;
    if (durationSeconds != null && durationSeconds > 0) {
      q['duration'] = durationSeconds.toString();
    }
    final uri = Uri.parse('$baseUrl/api/get').replace(queryParameters: q);
    final req = await _client.getUrl(uri);
    final resp = await req.close();
    if (resp.statusCode == 404) return null;
    if (resp.statusCode != 200) return null;
    final body = await resp.transform(utf8.decoder).join();
    return parseGetResponse(body);
  }

  /// Pure parser for a `/api/get` body (unit-tested): one record with
  /// `syncedLyrics` (LRC) and `plainLyrics`; blank fields become null.
  static ({String? synced, String? plain})? parseGetResponse(String body) {
    final m = jsonDecode(body);
    if (m is! Map) return null;
    return (
      synced: (m['syncedLyrics'] as String?)?.trim().isEmpty == true
          ? null
          : m['syncedLyrics'] as String?,
      plain: (m['plainLyrics'] as String?)?.trim().isEmpty == true
          ? null
          : m['plainLyrics'] as String?,
    );
  }

  Future<({String? synced, String? plain})?> _apiSearch(
    String track,
    String? artist,
    String? album,
  ) async {
    final q = <String, String>{'track_name': track};
    if (artist != null && artist.isNotEmpty) q['artist_name'] = artist;
    if (album != null && album.isNotEmpty) q['album_name'] = album;
    final uri = Uri.parse('$baseUrl/api/search').replace(queryParameters: q);
    final req = await _client.getUrl(uri);
    final resp = await req.close();
    if (resp.statusCode != 200) return null;
    final body = await resp.transform(utf8.decoder).join();
    return parseSearchResponse(body);
  }

  /// Pure parser for a `/api/search` body (unit-tested): the first entry
  /// with non-empty `syncedLyrics` wins; otherwise the first with plain
  /// lyrics; otherwise null.
  static ({String? synced, String? plain})? parseSearchResponse(String body) {
    final list = jsonDecode(body);
    if (list is! List) return null;
    for (final e in list) {
      if (e is! Map) continue;
      final synced = e['syncedLyrics'] as String?;
      if (synced != null && synced.trim().isNotEmpty) {
        return (
          synced: synced,
          plain: (e['plainLyrics'] as String?)?.trim().isEmpty == true
              ? null
              : e['plainLyrics'] as String?,
        );
      }
    }
    // No synced hit - keep plain lyrics from the first record that has any.
    for (final e in list) {
      if (e is! Map) continue;
      final plain = e['plainLyrics'] as String?;
      if (plain != null && plain.trim().isNotEmpty) {
        return (synced: null, plain: plain);
      }
    }
    return null;
  }

  Future<({String? synced, String? plain})?> _readCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cachePrefsKey);
      if (raw == null) return null;
      final map = jsonDecode(raw);
      if (map is! Map || !map.containsKey(key)) return null;
      final e = map[key];
      if (e is! Map) return null;
      return (synced: e['synced'] as String?, plain: e['plain'] as String?);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(
    String key,
    ({String? synced, String? plain})? result,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cachePrefsKey);
      final map = raw != null ? (jsonDecode(raw) as Map) : <String, dynamic>{};
      map[key] = {
        'synced': result?.synced,
        'plain': result?.plain,
      };
      await prefs.setString(cachePrefsKey, jsonEncode(map));
    } catch (_) {}
  }
}
