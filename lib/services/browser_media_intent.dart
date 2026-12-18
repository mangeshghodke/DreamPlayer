// Whether a URL a browser captured is a media link worth offering to the
// user, and what kind of media it is.
//
// This is the pure core of the in-app browser's media capture. Two native
// sides report URLs: Android's request interception and the iOS
// resource-timing bridge. Dart decides. Keeping the decision in one place
// means it is unit-tested once (`test/browser_media_intent_test.dart`) and
// mirrored in Kotlin by the same rules.
//
// THE ORDER IS THE FEATURE. A playing HLS stream pulls its `.m3u8` manifest
// first and then hundreds of `.ts` / `.m4s` segment requests. `.ts`, `.m3u8`
// and `.strm` are in `videoExtensions` and `.aac` is in `audioExtensions`,
// while `.m4s` / `.cmfv` / `.cmfa` are in neither - so if the manifest and
// segment tests did not run before the general extension test, a single
// playing stream would offer every fragment as a separate video. Manifests
// are offered once; segments are never offered at all.

import 'package:dream_player/utils/media_extensions.dart';

/// What a captured URL is worth offering.
enum BrowserMediaIntent {
  /// An ordinary link - let the browser navigate to it.
  none,

  /// A media link - show the Stream / Download sheet.
  offer,
}

/// What an offered URL actually is.
///
/// `playlist` is an HLS/DASH manifest: it streams, but it cannot be saved as
/// one file, so the sheet says that instead of offering a Download button.
enum MediaOfferKind {
  /// A whole video file.
  video,

  /// A whole audio file.
  audio,

  /// An HLS/DASH manifest.
  playlist,
}

/// Extensions that ARE the offer for a live stream. `.m3u8` and `.strm` are
/// also in `videoExtensions`, which is exactly why this is tested first.
const List<String> kManifestExtensions = ['.m3u8', '.mpd', '.strm'];

/// Extensions of the fragments a manifest pulls in - the individual pieces,
/// never a whole file. `.aac` counts because an audio-only stream's segments
/// are raw ADTS and would otherwise flood the sheet; the files people
/// actually save arrive as `.m4a` / `.flac` / `.mp3` instead.
const List<String> kSegmentExtensions = ['.ts', '.m4s', '.cmfv', '.cmfa', '.aac'];

/// MIME types that mean "this is a media stream" but do not start with
/// `video/` or `audio/`, so the prefix test alone would miss them.
const List<String> kMediaMimeTypes = [
  'application/vnd.apple.mpegurl',
  'application/x-mpegurl',
  'application/mpegurl',
  'application/dash+xml',
  'application/mp4',
  'application/ogg',
  'application/x-matroska',
];

/// MIME types that mean "this is a manifest" rather than a media file.
const List<String> kManifestMimeTypes = [
  'application/vnd.apple.mpegurl',
  'application/x-mpegurl',
  'application/mpegurl',
  'application/dash+xml',
];

/// True when [url] is an HLS/DASH segment rather than a whole file, so a
/// playing stream cannot turn into hundreds of offers.
///
/// Exposed because the ad-block path needs the same distinction: a URL that
/// is a media offer is never blocked, but a segment is not a media offer.
bool isStreamSegment(String url) =>
    _pathEndsWithAny(_mediaPathOf(url), kSegmentExtensions);

/// What kind of media an OFFERED url is - the value the Stream / Download
/// sheet is opened with.
MediaOfferKind mediaOfferKindFor({
  required String url,
  String? contentType,
  String? contentDisposition,
}) {
  final path = _mediaPathOf(url);
  final filename = _attachmentFilename(contentDisposition);
  if (_isPlaylist(path: path, filename: filename, contentType: contentType)) {
    return MediaOfferKind.playlist;
  }
  final named = filename ?? path;
  if (isAudioFile(named)) return MediaOfferKind.audio;
  if (contentType != null && _isAudioContentType(contentType)) {
    return MediaOfferKind.audio;
  }
  return MediaOfferKind.video;
}

/// Decides whether a URL the browser captured is a media link.
///
/// [pageUrl] is the document the browser is on: its own URL is never an
/// offer, because the page loading itself is not a media event.
/// [alreadyOffered] holds the URLs offered on this page before, so a replay
/// of the same request cannot raise the sheet twice.
BrowserMediaIntent classifyMediaUrl({
  required String url,
  String? contentType,
  String? contentDisposition,
  required String pageUrl,
  Set<String> alreadyOffered = const {},
}) {
  final target = url.trim();
  if (target.isEmpty) return BrowserMediaIntent.none;

  // 1. Inert browser targets. A `data:` URL is inline bytes the page made and
  //    a `blob:` URL is a handle to them - neither is a link anyone can keep.
  if (target.startsWith('data:') || target.startsWith('blob:')) {
    return BrowserMediaIntent.none;
  }

  // 2. The page's own document is not something it loaded.
  if (_sameDocument(target, pageUrl)) return BrowserMediaIntent.none;

  // 3. One offer per page per URL.
  if (alreadyOffered.contains(target)) return BrowserMediaIntent.none;

  final path = _mediaPathOf(target);
  final filename = _attachmentFilename(contentDisposition);

  // 4. A manifest is the offer for a live stream. This runs before the
  //    general extension test on purpose - see the note at the top.
  if (_pathEndsWithAny(path, kManifestExtensions)) return BrowserMediaIntent.offer;

  // 5. A segment is never an offer, however playable its extension is.
  if (_pathEndsWithAny(path, kSegmentExtensions)) {
    return BrowserMediaIntent.none;
  }

  // 6. Anything the player can open, named by the URL, by the response's
  //    content type, or by an attachment's filename.
  final isMedia = isPlayableMedia(path) ||
      (filename != null && isPlayableMedia(filename)) ||
      (contentType != null && _isMediaContentType(contentType));
  return isMedia ? BrowserMediaIntent.offer : BrowserMediaIntent.none;
}

/// The [url]'s path with the query string and fragment removed and
/// percent-escapes decoded, so `a%2Emkv?token=1` still ends in `.mkv`.
String _mediaPathOf(String url) {
  final parsed = Uri.tryParse(url);
  var path = parsed != null && parsed.path.isNotEmpty ? parsed.path : url;
  final cut = path.indexOf(RegExp(r'[?#]'));
  if (cut >= 0) path = path.substring(0, cut);
  try {
    path = Uri.decodeComponent(path);
  } catch (_) {
    // A broken escape is not a media extension - keep the raw text.
  }
  return path;
}

bool _pathEndsWithAny(String path, List<String> extensions) {
  final lower = path.toLowerCase();
  return extensions.any(lower.endsWith);
}

/// True when [url] is the document the browser is currently showing. The
/// comparison ignores the fragment and decodes percent-escapes, because a
/// page's own URL is reported the same way by both native sides.
bool _sameDocument(String url, String pageUrl) {
  if (url.isEmpty || pageUrl.isEmpty) return false;
  if (_withoutFragment(url) == _withoutFragment(pageUrl)) return true;
  final a = Uri.tryParse(_withoutFragment(url));
  final b = Uri.tryParse(_withoutFragment(pageUrl));
  if (a == null || b == null) return false;
  return a.host == b.host && a.path == b.path && a.query == b.query;
}

String _withoutFragment(String url) {
  final cut = url.indexOf('#');
  return cut < 0 ? url : url.substring(0, cut);
}

/// The filename an `attachment` disposition carries, unquoted. A `inline`
/// disposition is not a download, so it never names a file to keep.
String? _attachmentFilename(String? contentDisposition) {
  if (contentDisposition == null) return null;
  if (!contentDisposition.toLowerCase().startsWith('attachment')) return null;

  final quoted = RegExp(r'filename\s*=\s*"([^"]*)"').firstMatch(contentDisposition);
  if (quoted != null) {
    final name = quoted.group(1);
    return (name == null || name.isEmpty) ? null : name;
  }
  // RFC 5987: `filename*=UTF-8''Avengers.2026.mkv`
  final extended =
      RegExp(r'''filename\*\s*=\s*[^']*'[^']*'([^;]+)''').firstMatch(contentDisposition);
  if (extended != null) {
    final raw = extended.group(1)?.trim();
    if (raw == null || raw.isEmpty) return null;
    try {
      return Uri.decodeComponent(raw);
    } catch (_) {
      return raw;
    }
  }
  final bare = RegExp(r'filename\s*=\s*([^;]+)').firstMatch(contentDisposition);
  final name = bare?.group(1)?.trim();
  return (name == null || name.isEmpty) ? null : name;
}

bool _isMediaContentType(String contentType) =>
    _mimeOf(contentType).startsWith('video/') ||
    _mimeOf(contentType).startsWith('audio/') ||
    kMediaMimeTypes.contains(_mimeOf(contentType));

bool _isAudioContentType(String contentType) =>
    _mimeOf(contentType).startsWith('audio/');

bool _isPlaylist({
  required String path,
  required String? filename,
  required String? contentType,
}) =>
    _pathEndsWithAny(path, kManifestExtensions) ||
    (filename != null && _pathEndsWithAny(filename, kManifestExtensions)) ||
    (contentType != null && kManifestMimeTypes.contains(_mimeOf(contentType)));

/// `video/mp4; codecs="avc1.4d401f"` -> `video/mp4`.
String _mimeOf(String contentType) {
  final type = contentType.split(';').first.trim().toLowerCase();
  return type.startsWith('content-type:') ? type.substring(15).trim() : type;
}