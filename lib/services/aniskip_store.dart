import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../utils/skip_segments.dart';

/// How the player treats skip segments (issue #60): [off] never looks them
/// up, [prompt] shows a "Skip …" button, [auto] seeks past them by itself.
enum SkipMode { off, prompt, auto }

/// Local cache for community skip timestamps (AniSkip) and the skip mode
/// (issue #60). Everything lives in one JSON map under `dreamplayer.aniskip`
/// so a playback session works fully offline - including from SMB/USB -
/// once the title was resolved once online. Negative results are cached too
/// (`found: false`), so a show AniSkip doesn't know isn't re-queried per
/// episode.
class AniskipStore {
  AniskipStore._();

  static const String prefsKey = 'dreamplayer.aniskip';
  static const String modePrefsKey = 'dreamplayer.skipSegmentsMode';

  /// Collapse a burst of writes into ONE encode + ONE prefs write. The season
  /// prefetch (issue #75) saves up to three entries per episode, so without
  /// this a 20-episode season re-encoded and re-wrote the whole map up to 60
  /// times on the playback isolate - the documented iPad-freeze pattern
  /// (AGENTS.md, "TmdStore writes: why the iPad froze solid").
  static const Duration persistDebounce = Duration(milliseconds: 600);

  /// The decoded map, held in memory after the first read. Reads answer from
  /// here, so a cache check costs no JSON decode at all.
  static Map<String, dynamic>? _memo;

  /// True when [_memo] is ahead of what is on disk.
  static bool _dirty = false;

  static Timer? _persistTimer;

  static Future<Map<String, dynamic>> _loadAll() async {
    final memo = _memo;
    if (memo != null) return memo;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) return _memo = <String, dynamic>{};
    final decoded = jsonDecode(raw);
    return _memo =
        decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
  }

  /// Write [_memo] to disk now, and re-arm if something changed mid-encode.
  static Future<void> _persistNow() async {
    final memo = _memo ?? <String, dynamic>{};
    _dirty = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, jsonEncode(memo));
    if (_dirty) _schedulePersist();
  }

  static void _schedulePersist() {
    _dirty = true;
    _persistTimer?.cancel();
    _persistTimer = Timer(persistDebounce, () {
      _persistTimer = null;
      unawaited(_persistNow());
    });
  }

  /// Drop the in-memory state (memo + pending timer). Only for tests: the
  /// memo deliberately outlives a prefs reset, so a test file that resets
  /// `SharedPreferences.setMockInitialValues({})` between cases must also
  /// clear this, or one case's writes are visible to the next.
  static void resetForTest() {
    _persistTimer?.cancel();
    _persistTimer = null;
    _memo = null;
    _dirty = false;
  }

  /// Force the pending write, for callers that must not return before it is
  /// on disk (tests, app shutdown paths).
  static Future<void> flush() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (!_dirty) return;
    await _persistNow();
  }

  /// Persist lookup result. [segments] null means "looked, not found".
  static Future<void> save(String key, List<SkipSegment>? segments) async {
    final all = await _loadAll();
    all[key] = {
      'found': segments != null && segments.isNotEmpty,
      'segments': [for (final s in segments ?? const []) s.toJson()],
    };
    _schedulePersist();
  }

  static Future<void> saveMalId(String malKey, int malId) async {
    final all = await _loadAll();
    all[malKey] = malId;
    _schedulePersist();
  }

  /// Episode cache key for a TMDB TV show: `aniskip:ep:tmdb:tv:<id>:S<ss>E<ee>`.
  static String episodeKey(int tmdbTvId, int season, int episode) =>
      'aniskip:ep:tmdb:tv:$tmdbTvId:S${season.toString().padLeft(2, '0')}'
      'E${episode.toString().padLeft(2, '0')}';

  /// MAL-id cache key for a TMDB title: `aniskip:mal:<providerKey>`.
  static String malKey(String providerKey) => 'aniskip:mal:$providerKey';

  /// Episode cache key for api.introdb.app, which is keyed by the IMDb id:
  /// `introdbapp:ep:imdb:<id>:S<ss>E<ee>`.
  static String episodeKeyByImdb(String imdbId, int season, int episode) =>
      'introdbapp:ep:imdb:$imdbId:S${season.toString().padLeft(2, '0')}'
      'E${episode.toString().padLeft(2, '0')}';

  /// Movie cache key for api.introdb.app: `introdbapp:movie:imdb:<id>`.
  static String movieKeyByImdb(String imdbId) => 'introdbapp:movie:imdb:$imdbId';

  /// TMDB-id -> IMDb-id bridge cache key: `introdbapp:imdb:<providerKey>`.
  /// String-valued, unlike [malKey] - `tt0944947` is not a number.
  static String imdbBridgeKey(String providerKey) =>
      'introdbapp:imdb:$providerKey';

  /// Cached IMDb id for [bridgeKey], or null when the show has not been
  /// bridged yet. Null is also the answer when a previous bridge attempt
  /// failed, and a failed bridge is deliberately NOT cached - the next
  /// lookup re-asks (issue #75).
  static Future<String?> cachedImdbId(String bridgeKey) async {
    final all = await _loadAll();
    final v = all[bridgeKey];
    return v is String ? v : null;
  }

  static Future<void> saveImdbId(String bridgeKey, String imdbId) async {
    final all = await _loadAll();
    all[bridgeKey] = imdbId;
    _schedulePersist();
  }

  /// Cached segments for [key], or null when nothing is cached. A cached
  /// negative ([found] false with no segments) returns an empty list so the
  /// caller can tell "known absent" apart from "not looked up yet".
  static Future<({bool found, List<SkipSegment> segments})?> cached(
      String key) async {
    final all = await _loadAll();
    final entry = all[key];
    if (entry is! Map) return null;
    final segs = <SkipSegment>[];
    final rawSegs = entry['segments'];
    if (rawSegs is List) {
      for (final s in rawSegs) {
        if (s is Map) {
          final seg = SkipSegment.fromJson(s);
          if (seg != null) segs.add(seg);
        }
      }
    }
    return (found: entry['found'] == true, segments: segs);
  }

  static Future<int?> cachedMalId(String malKey) async {
    final all = await _loadAll();
    final v = all[malKey];
    return v is num ? v.toInt() : null;
  }

  static Future<SkipMode> loadMode() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(modePrefsKey);
    return SkipMode.values.where((m) => m.name == raw).firstOrNull ??
        SkipMode.prompt;
  }

  static Future<void> saveMode(SkipMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(modePrefsKey, mode.name);
  }
}
