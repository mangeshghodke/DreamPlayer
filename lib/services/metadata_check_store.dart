import 'package:shared_preferences/shared_preferences.dart';

/// "Check online metadata before playback" (Settings -> Metadata).
///
/// Default ON: tapping a video file opens its details page, which resolves
/// TMDB/TheTVDB metadata (poster, title, overview, episode info) before Play.
/// When OFF, tapping a video file opens the player directly - no metadata
/// lookup, no waiting (Discord request 2026-11-30: "add an option to disable
/// the metadata check and allow direct playback of video files without
/// waiting"). Audio files already skip the details page regardless.
class MetadataCheckStore {
  MetadataCheckStore._();

  static const String prefsKey = 'dreamplayer.metadataCheck';

  /// Default true (current behaviour: metadata is checked before playback).
  static Future<bool> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefsKey) ?? true;
  }

  static Future<void> save(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefsKey, enabled);
  }
}
