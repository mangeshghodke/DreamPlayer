import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

/// Settings → Audio → "Transcode audio to AC3 (Dolby Digital)" (issue #70).
///
/// For receivers/home theatres that only support plain Dolby Digital over
/// HDMI: any audio that is not already AC3 is decoded and re-encoded to AC3
/// (Android Media3 path; see Ac3TranscodeSink + libac3enc). Android-only -
/// hidden on iOS where the engine has no transcode path.
class AudioTranscodeStore {
  AudioTranscodeStore._();

  static const String prefsKey = 'dreamplayer.audioTranscodeAc3';

  static Future<bool> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefsKey) ?? false;
  }

  static Future<void> save(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefsKey, enabled);
  }
}

/// Optional sub-setting under "Transcode audio to AC3": when enabled alongside
/// AC3 transcoding, native AC-3 and DTS/DTS-HD are ALSO decoded to PCM and
/// re-encoded through Ac3TranscodeSink so Volume Amplification and per-channel
/// trims/mute apply to ALL media formats instead of passing AC-3/DTS through.
class AudioTranscodeAllStore {
  AudioTranscodeAllStore._();

  static const String prefsKey = 'dreamplayer.audioTranscodeAllFormats';

  static Future<bool> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefsKey) ?? false;
  }

  static Future<void> save(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefsKey, enabled);
  }
}

/// Persists volume amplification and individual channel trims (Front, Center,
/// Surround) + mutes for AC-3 transcoded surround audio (Android only).
///
/// Matches Kodi's Volume Amplification: applies only to decoded/transcoded audio
/// streams, never to native AC-3/DTS passthrough bitstreams.
class Ac3VolumeConfig {
  const Ac3VolumeConfig({
    this.allDb = 0.0,
    this.allMuted = false,
    this.frontDb = 0.0,
    this.frontMuted = false,
    this.centerDb = 0.0,
    this.centerMuted = false,
    this.surroundDb = 0.0,
    this.surroundMuted = false,
  });

  static const Ac3VolumeConfig defaults = Ac3VolumeConfig();

  static const double minAllDb = 0.0;
  static const double maxAllDb = 30.0;
  static const double minChannelDb = -12.0;
  static const double maxChannelDb = 12.0;

  /// All-channel amplification in dB (0.0 .. +30.0).
  final double allDb;
  final bool allMuted;

  /// Front L/R trim in dB (-12.0 .. +12.0).
  final double frontDb;
  final bool frontMuted;

  /// Center channel trim in dB (-12.0 .. +12.0).
  final double centerDb;
  final bool centerMuted;

  /// Surround L/R trim in dB (-12.0 .. +12.0).
  final double surroundDb;
  final bool surroundMuted;

  bool get isDefault =>
      allDb.abs() < 0.05 &&
      !allMuted &&
      frontDb.abs() < 0.05 &&
      !frontMuted &&
      centerDb.abs() < 0.05 &&
      !centerMuted &&
      surroundDb.abs() < 0.05 &&
      !surroundMuted;

  Ac3VolumeConfig clamped() => Ac3VolumeConfig(
        allDb: allDb.clamp(minAllDb, maxAllDb).toDouble(),
        allMuted: allMuted,
        frontDb: frontDb.clamp(minChannelDb, maxChannelDb).toDouble(),
        frontMuted: frontMuted,
        centerDb: centerDb.clamp(minChannelDb, maxChannelDb).toDouble(),
        centerMuted: centerMuted,
        surroundDb: surroundDb.clamp(minChannelDb, maxChannelDb).toDouble(),
        surroundMuted: surroundMuted,
      );

  Ac3VolumeConfig copyWith({
    double? allDb,
    bool? allMuted,
    double? frontDb,
    bool? frontMuted,
    double? centerDb,
    bool? centerMuted,
    double? surroundDb,
    bool? surroundMuted,
  }) =>
      Ac3VolumeConfig(
        allDb: allDb ?? this.allDb,
        allMuted: allMuted ?? this.allMuted,
        frontDb: frontDb ?? this.frontDb,
        frontMuted: frontMuted ?? this.frontMuted,
        centerDb: centerDb ?? this.centerDb,
        centerMuted: centerMuted ?? this.centerMuted,
        surroundDb: surroundDb ?? this.surroundDb,
        surroundMuted: surroundMuted ?? this.surroundMuted,
      );

  /// Linear multipliers [front, center, surround, lfe] matching ac3enc_jni.
  ({double front, double center, double surround, double lfe}) linearGains() {
    final c = clamped();
    final master = c.allMuted ? 0.0 : _dbToLinear(c.allDb);
    return (
      front: master * (c.frontMuted ? 0.0 : _dbToLinear(c.frontDb)),
      center: master * (c.centerMuted ? 0.0 : _dbToLinear(c.centerDb)),
      surround: master * (c.surroundMuted ? 0.0 : _dbToLinear(c.surroundDb)),
      lfe: master,
    );
  }

  String summaryLabel() {
    if (isDefault) return 'Default (0 dB)';
    if (allMuted) return 'All Muted';
    final parts = <String>[];
    if (allDb.abs() >= 0.05) parts.add('All ${_fmtDb(allDb)}');
    parts.add(_fmtCh('F', frontDb, frontMuted));
    parts.add(_fmtCh('C', centerDb, centerMuted));
    parts.add(_fmtCh('S', surroundDb, surroundMuted));
    return parts.where((p) => p.isNotEmpty).join(' · ');
  }

  static String _fmtDb(double db) {
    final rounded = db.round();
    return rounded > 0 ? '+$rounded dB' : '$rounded dB';
  }

  static String _fmtCh(String tag, double db, bool muted) {
    if (muted) return '$tag Mute';
    if (db.abs() < 0.05) return '';
    return '$tag ${_fmtDb(db)}';
  }

  static double _dbToLinear(double db) => math.pow(10.0, db / 20.0).toDouble();

  Map<String, dynamic> toChannelArgs() {
    final c = clamped();
    return <String, dynamic>{
      'allDb': c.allDb,
      'allMuted': c.allMuted,
      'frontDb': c.frontDb,
      'frontMuted': c.frontMuted,
      'centerDb': c.centerDb,
      'centerMuted': c.centerMuted,
      'surroundDb': c.surroundDb,
      'surroundMuted': c.surroundMuted,
    };
  }
}

class Ac3VolumeStore {
  Ac3VolumeStore._();

  static const String _kAllDb = 'dreamplayer.ac3VolAllDb';
  static const String _kAllMuted = 'dreamplayer.ac3VolAllMuted';
  static const String _kFrontDb = 'dreamplayer.ac3VolFrontDb';
  static const String _kFrontMuted = 'dreamplayer.ac3VolFrontMuted';
  static const String _kCenterDb = 'dreamplayer.ac3VolCenterDb';
  static const String _kCenterMuted = 'dreamplayer.ac3VolCenterMuted';
  static const String _kSurroundDb = 'dreamplayer.ac3VolSurroundDb';
  static const String _kSurroundMuted = 'dreamplayer.ac3VolSurroundMuted';

  static Future<Ac3VolumeConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    return Ac3VolumeConfig(
      allDb: prefs.getDouble(_kAllDb) ?? 0.0,
      allMuted: prefs.getBool(_kAllMuted) ?? false,
      frontDb: prefs.getDouble(_kFrontDb) ?? 0.0,
      frontMuted: prefs.getBool(_kFrontMuted) ?? false,
      centerDb: prefs.getDouble(_kCenterDb) ?? 0.0,
      centerMuted: prefs.getBool(_kCenterMuted) ?? false,
      surroundDb: prefs.getDouble(_kSurroundDb) ?? 0.0,
      surroundMuted: prefs.getBool(_kSurroundMuted) ?? false,
    ).clamped();
  }

  static Future<void> save(Ac3VolumeConfig config) async {
    final c = config.clamped();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kAllDb, c.allDb);
    await prefs.setBool(_kAllMuted, c.allMuted);
    await prefs.setDouble(_kFrontDb, c.frontDb);
    await prefs.setBool(_kFrontMuted, c.frontMuted);
    await prefs.setDouble(_kCenterDb, c.centerDb);
    await prefs.setBool(_kCenterMuted, c.centerMuted);
    await prefs.setDouble(_kSurroundDb, c.surroundDb);
    await prefs.setBool(_kSurroundMuted, c.surroundMuted);
  }
}
