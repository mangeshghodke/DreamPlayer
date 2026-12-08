/// Server-transcoded quality tiers for the Jellyfin transcode picker
/// (quick win #7).
///
/// Each tier maps to a bitrate cap and a height cap on Jellyfin's
/// `master.m3u8` URL. `original` is direct play - no transcode at all.
enum StreamQuality {
  original,
  p1080,
  p720,
  p480;

  /// User-facing tier name.
  String get label => switch (this) {
        StreamQuality.original => 'Original',
        StreamQuality.p1080 => '1080p',
        StreamQuality.p720 => '720p',
        StreamQuality.p480 => '480p',
      };

  /// Output bitrate cap in bits per second; null for direct play.
  int? get maxBitrateBps => switch (this) {
        StreamQuality.original => null,
        StreamQuality.p1080 => 8000000,
        StreamQuality.p720 => 4000000,
        StreamQuality.p480 => 1500000,
      };

  /// Output height cap in pixels; null for direct play.
  int? get heightPx => switch (this) {
        StreamQuality.original => null,
        StreamQuality.p1080 => 1080,
        StreamQuality.p720 => 720,
        StreamQuality.p480 => 480,
      };

  /// True when this tier asks the server to re-encode (everything except
  /// [original]).
  bool get isTranscoded => this != StreamQuality.original;
}

/// Reverses [StreamQuality]: the tier a Jellyfin transcode URI was built
/// with, read back from its `MaxStreamingBitrate` parameter, or null when
/// the URI is not a transcode playlist or carries no known bitrate.
StreamQuality? streamQualityForTranscodeUri(String? uri) {
  if (uri == null || !uri.contains('master.m3u8')) return null;
  Uri? parsed;
  try {
    parsed = Uri.parse(uri);
  } catch (_) {
    return null;
  }
  final bitrate = int.tryParse(parsed.queryParameters['MaxStreamingBitrate'] ?? '');
  if (bitrate == null) return null;
  for (final tier in StreamQuality.values) {
    if (tier.maxBitrateBps == bitrate) return tier;
  }
  return null;
}

/// True when video quality tiers make sense for this Jellyfin media type.
/// Audio items stream from the `/Audio/` endpoint - the video transcode
/// tiers must not be offered for them.
bool isVideoQualityAvailable(String? mediaType) => mediaType != 'Audio';