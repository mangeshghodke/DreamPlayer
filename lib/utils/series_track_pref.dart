import '../services/tmdb_client.dart' show ParsedFileName;

/// Identity of the series a file belongs to, used to remember the user's
/// audio/subtitle choice across every episode of the same show.
///
/// The TMDB provider key wins when metadata resolved (it is the only identity
/// that survives renames and different hosts); otherwise the series name
/// (Jellyfin) or the show title parsed from the file name. Movies and
/// unparseable titles return null - a movie keeps per-file preferences only.
String? seriesKeyFor({
  String? providerKey,
  String? seriesName,
  required String fileTitle,
}) {
  final provider = providerKey?.trim() ?? '';
  // providerKey is already provider-qualified in this codebase
  // (`tmdb:1399`, `thetvdb:...`), so it is used verbatim.
  if (provider.isNotEmpty) return provider;
  final series = seriesName?.trim() ?? '';
  if (series.isNotEmpty) return 'name:${series.toLowerCase()}';
  final parsed = ParsedFileName.parse(fileTitle);
  if (parsed.isEpisode) {
    final title = parsed.title.trim();
    if (title.isNotEmpty) return 'name:${title.toLowerCase()}';
  }
  return null;
}

/// A portable track description. Track indices and track ids differ per file
/// (and per engine), so a cross-episode preference is saved as the language /
/// codec / label and matched against each new file's track list.
class TrackPreference {
  const TrackPreference({this.language, this.codecs, this.label});

  final String? language;

  /// Codec string (e.g. `dts-hd`, `truehd`, or a MIME like `application/x-subrip`).
  final String? codecs;

  /// Track label (e.g. `DTS-HD MA 5.1`, or a sidecar's base name).
  final String? label;

  bool get isEmpty =>
      (language?.trim().isEmpty ?? true) &&
      (codecs?.trim().isEmpty ?? true) &&
      (label?.trim().isEmpty ?? true);

  Map<String, dynamic> toJson() => {
        'language': language,
        'codecs': codecs,
        'label': label,
      };

  factory TrackPreference.fromJson(Object? raw) {
    if (raw is Map) {
      return TrackPreference(
        language: raw['language']?.toString(),
        codecs: raw['codecs']?.toString(),
        label: raw['label']?.toString(),
      );
    }
    return const TrackPreference();
  }
}

/// One track in a file's track list, in the portable shape [matchTrackIndex]
/// compares against. Built from the engine's own track model at the call site.
class TrackInfo {
  const TrackInfo({
    required this.index,
    this.language,
    this.codecs,
    this.label,
    this.isDefault = false,
  });

  /// The value to hand back to the engine (Media3 flat index, MPV track id).
  final int index;
  final String? language;
  final String? codecs;
  final String? label;
  final bool isDefault;
}

/// Index in [tracks] that best matches [pref], or null when nothing matches.
///
/// A pinned language is a hard requirement - a preference for English must
/// never silently play Japanese. Then codecs (contains), then label (then the
/// container's default flag), then the first candidate.
int? matchTrackIndex(List<TrackInfo> tracks, TrackPreference pref) {
  if (pref.isEmpty || tracks.isEmpty) return null;
  final language = pref.language?.toLowerCase();
  final codecs = pref.codecs?.toLowerCase();
  final label = pref.label?.toLowerCase();

  final candidates = <int>[];
  if (language == null || language.isEmpty) {
    candidates.addAll(tracks.map((t) => t.index));
  } else {
    for (final t in tracks) {
      if (t.language?.toLowerCase() == language) candidates.add(t.index);
    }
    if (candidates.isEmpty) return null;
  }

  bool inCandidates(TrackInfo t) => candidates.contains(t.index);

  if (codecs != null && codecs.isNotEmpty) {
    for (final t in tracks) {
      if (inCandidates(t) && (t.codecs?.toLowerCase().contains(codecs) ?? false)) {
        return t.index;
      }
    }
  }
  if (label != null && label.isNotEmpty) {
    for (final t in tracks) {
      if (inCandidates(t) && (t.label?.toLowerCase().contains(label) ?? false)) {
        return t.index;
      }
    }
  }
  for (final t in tracks) {
    if (inCandidates(t) && t.isDefault) return t.index;
  }
  return candidates.first;
}