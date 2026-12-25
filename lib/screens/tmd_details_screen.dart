import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'dart:io' show Platform;
import 'package:url_launcher/url_launcher.dart';

import '../models/hdr_format.dart';
import '../models/video_item.dart';
import '../services/artwork_override.dart';
import '../services/file_browser.dart';
import '../services/ftp_client.dart';
import '../services/metadata_check_store.dart';
import 'artwork_picker_sheet.dart';
import '../widgets/cached_image.dart';
import '../widgets/collapsing_backdrop.dart';
import '../widgets/thetvdb_attribution.dart';
import '../services/jellyfin_client.dart';
import '../services/library_folders.dart';
import '../services/upnp_client.dart';
import '../services/webdav_client.dart';
import '../services/media_probe.dart';
import '../services/resume_progress_helper.dart';
import '../services/resume_store.dart';
import '../services/default_engine_store.dart';
import '../services/tone_map_store.dart';
import '../services/simkl_client.dart';
import '../services/smb_client.dart';
import '../services/app_debug_log.dart';
import '../services/tmdb_client.dart';
import '../services/hide_spoilers_store.dart';
import '../utils/extras_names.dart';
import '../utils/media_extensions.dart';
import '../services/watched_store.dart';
import '../services/download_manager.dart';
import '../services/entitlements.dart';
import '../utils/codec_info.dart';
import '../utils/file_info_extractor.dart';
import '../utils/tv_helper.dart';
import '../utils/storage_path.dart';
import '../utils/stream_quality.dart';
import '../utils/season_group.dart' as sg;
import '../widgets/season_progress_ring.dart';
import '../widgets/tmdb_fix_match_dialog.dart';
import '../widgets/episode_row.dart';
import '../widgets/tv_tile.dart';
import 'paywall_sheet.dart';
import 'folder_screen.dart';
import 'opensubtitles_sheet.dart';
import 'player_screen.dart';
import '../l10n/app_localizations.dart';

/// Shared "change / set default" artwork menu for a single identity key
/// (issue #33). Used by the details-screen app bar, by each sub-folder row, and
/// by the grouped-series screen, so a folder and its season sub-folders are
/// independently changeable instead of sharing one override.
Future<bool> showArtworkMenuForKey(BuildContext context, String key) async {
  if (key.isEmpty) return false;
  var changed = false;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF16161A),
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final kind in ArtworkKind.values)
            ListTile(
              leading: Icon(kind == ArtworkKind.poster
                  ? Icons.photo_library_outlined
                  : Icons.wallpaper_outlined),
              title: Text(kind == ArtworkKind.poster
                  ? 'Change poster'
                  : 'Change backdrop'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                ArtworkPickerSheet.show(context, identityKey: key, kind: kind)
                    .then((v) => changed = v == true);
              },
            ),
        ],
      ),
    ),
  );
  return changed;
}

/// Shows TMDB metadata with a Play/Resume button and a "Fix match" manual
/// search.
///
/// In [folder] mode (a library folder, typically a TV-show folder) it shows the
/// show's details with the folder's files below, each episode labelled with its
/// TMDB episode name when the season data is available. Tapping a file opens
/// its own details screen; tapping a subfolder goes into [FolderScreen].
class TmdDetailsScreen extends StatefulWidget {
  const TmdDetailsScreen({
    super.key,
    this.video,
    this.folder,
    this.jellyfinInfo,
    this.parentMetadataKey,
    this.inheritArtworkFrom = const [],
  }) : assert(video != null || folder != null);

  /// Ancestor metadata keys for this file, nearest first - its season folder
  /// then its show folder - consulted only when this file has no override of its
  /// own for that artwork kind.
  ///
  /// Distinct from [parentMetadataKey]: that one *is* the identity key when the
  /// screen was opened from a home card, so it must never inherit from itself.
  final List<String> inheritArtworkFrom;

  final VideoItem? video;

  /// When set, shows the folder's details + its file list instead of a single
  /// playable video. The folder's name is the TMDB search query.
  final LibraryFolder? folder;

  /// Server-side metadata for a Jellyfin library folder (cached on bookmark,
  /// refreshed here on open) shown when no TMDB match resolves.
  final JellyfinItemInfo? jellyfinInfo;

  /// When set, use this key to look up cached TMDB metadata instead of the
  /// video's own identity key. Used when opening a single episode from a
  /// series folder - the folder's metadata (with correct season/episode data)
  /// is already cached and should be reused.
  final String? parentMetadataKey;

  @override
  State<TmdDetailsScreen> createState() => _TmdDetailsScreenState();
}

/// Poster for the details-page header.
///
/// Prefers the season's poster when a specific season is resolved - that is the
/// whole point of `folderSeason` posters - unless the user has explicitly chosen
/// one. `withArtwork` patches the movie's and the details' poster but not
/// `seasons[]`, so without this a pick made from the ⋮ menu updated the home
/// card and left this header on the season's own artwork.
String? detailsHeaderPosterUrl(
  TmdMeta meta, {
  required int effectiveSeason,
  required bool posterOverridden,
  bool preferSeasonPoster = false,
  int width = 342,
}) {
  if (preferSeasonPoster && effectiveSeason > 0 && !posterOverridden) {
    final season = meta.seasons[effectiveSeason]?.posterUrl(width: width);
    if (season != null) return season;
  }
  return meta.movie.posterUrl(width: width);
}

class _TmdDetailsScreenState extends State<TmdDetailsScreen> {
  static final _epPattern = RegExp(
      r'\b(?:S\d{1,2}E\d{1,2}|\d{1,2}x\d{1,3}|E(?:P)?\d{1,3})\b|\[(\d{1,3})\]',
      caseSensitive: false);
  late final String _identityKey = widget.parentMetadataKey ??
      widget.folder?.metadataKey ??
      TmdStore.identityKeyFor(widget.video!);
  /// The ancestor chain, with the identity key itself removed so a key can
  /// never inherit from itself.
  List<String> get _artworkFallback => widget.inheritArtworkFrom
      .where((k) => k.isNotEmpty && k != _identityKey)
      .toList(growable: false);
  late final String _resumeKey = widget.folder == null
      ? (widget.video!.resumeKey ?? widget.video!.path ?? widget.video!.uri ?? '')
      : '';
  /// When the video came from a plain file path (no library folder), the
  /// parent folder's name is our only hint for episodes named just
  /// `Episode01.mkv` / `01.mkv`. Returns the directory ABOVE the file
  /// (not the file name) and decodes percent-escapes.
  String get _parentFolderNameFromPath => _computeParentFolderName();
  late final ParsedFileName _parsed =
      ParsedFileName.parse(widget.folder?.name ?? widget.video!.title);

  String _computeParentFolderName() {
    if (widget.video == null) return '';
    final path = widget.video!.path ?? widget.video!.uri ?? '';
    if (path.isEmpty) return '';
    // SAF content URIs encode the document path in the last URI segment
    // (e.g. `primary%3ADownload%2FShow.Name%2FEpisode01.mkv`).
    // Decode that segment and extract the parent folder name from it.
    if (path.startsWith('content://')) {
      final decoded = _parentFromContentUri(path);
      return decoded;
    }
    // Strip query / fragment, then trailing slash.
    var clean = path.split('?').first.split('#').first;
    if (clean.endsWith('/')) clean = clean.substring(0, clean.length - 1);
    final lastSlash = clean.lastIndexOf('/');
    if (lastSlash < 0) return '';
    // Parent directory name - not the file basename (the old code returned
    // `file.mkv`, so parentFolderName never helped episode-only titles).
    final parent = clean.substring(0, lastSlash);
    final parentSlash = parent.lastIndexOf('/');
    final segment =
        parentSlash >= 0 ? parent.substring(parentSlash + 1) : parent;
    if (segment.isEmpty) return '';
    try {
      return Uri.decodeComponent(segment);
    } catch (_) {
      return segment;
    }
  }

  /// Extract parent folder name from a SAF content:// URI.
  /// The document ID is encoded in the last path segment, e.g.
  /// `content://com.android.externalstorage.documents/document/primary%3ADownload%2FShow%2FEpisode01.mkv`
  /// → decoded: `primary:Download/Show/Episode01.mkv` → parent: `Show`.
  static String _parentFromContentUri(String uri) {
    try {
      final parsed = Uri.parse(uri);
      // The document ID is the last path segment.
      final docId = parsed.pathSegments.last;
      final decoded = Uri.decodeComponent(docId);
      // Strip the volume prefix (`primary:`, `treeprimary:` etc.)
      final colonIdx = decoded.indexOf(':');
      final withoutVolume = colonIdx >= 0 ? decoded.substring(colonIdx + 1) : decoded;
      // Get parent folder from the decoded path.
      final parts = withoutVolume.split('/');
      if (parts.length < 2) return '';
      return parts[parts.length - 2];
    } catch (_) {
      return '';
    }
  }
  final TmdService _service = TmdService.instance;

  TmdMeta? _meta;
  TmdDetails? _details;
  bool _loading = true;

  /// Season-name map (number → name) for the matched show, used to resolve
  /// roman-numeral season subfolders ("Strike the Blood II" → Season 2).
  Map<int, String>? _seasonNameMap;

  /// Saved playhead for this video per engine.
  Duration? _resumePosition;     // Media3 playhead
  Duration? _resumePositionMpv;  // MPV playhead

  /// Folder mode only: saved playhead for the folder's standalone movie file.
  Duration? _folderMovieResumeM3;
  Duration? _folderMovieResumeMpv;
  String? _folderMovieLastEngine;

  /// Folder mode only: the folder's direct entries (files + subfolders).
  List<FileEntry> _entries = const [];
  String? _folderError;

  /// Jellyfin folder mode only: the server the folder belongs to (matched from
  /// the saved servers) and its children, listed through the API instead of the
  /// file browser.
  final JellyfinClient _jellyfin = JellyfinClient();
  JellyfinServer? _jellyfinServer;
  List<JellyfinItem> _jellyfinEntries = const [];

  /// Server-side metadata for the folder (passed in from home when cached,
  /// refreshed here on open) - shown when no TMDB match resolves.
  JellyfinItemInfo? _jellyfinInfo;

  /// Watched marks and resume positions for per-season progress rings and the
  /// per-episode 2px resume bar.
  Set<String> _watchedKeys = {};
  Map<String, Duration> _positions = {};
  Map<String, int> _durationsMs = {};

  /// Which engine was last used for this video (from LastEngineStore).
  String? _lastEngine;

  /// SIMKL cloud-done backfill (mirrors smb_screen.dart's sync button).
  bool _syncingSimkl = false;

  /// Only for TV-show bookmarked folders - SIMKL backfill is meaningless for a
  /// single movie or a plain file list.
  bool get _enableSimklSync =>
      widget.folder != null &&
      (_meta?.movie.kind == TmdKind.tv) &&
      (_entries.isNotEmpty || _jellyfinEntries.isNotEmpty);

  /// Which seasons are expanded (all true initially).
  final Set<int> _expandedSeasons = {};

  /// Overview expand/collapse toggle.
  bool _overviewExpanded = false;

  MediaProbeResult? _probe;
  bool _probing = false;

  /// Times the open path. Issue #41-class reports ("the first details screen
  /// hangs, every one after it is instant") are indistinguishable from the SMB
  /// log alone, which only sees the SMB channel - and `openShare` turned out to
  /// be 169ms cold / 57ms warm, i.e. innocent. These markers make the Dart side
  /// (metadata resolve, image cache, probe) measurable from the device console
  /// instead of inferred. All prefixed `TMD-OPEN` so one grep finds them.
  final Stopwatch _openWatch = Stopwatch();
  DefaultEngine _defaultEngine = DefaultEngine.ask;
  bool _defaultEngineLoaded = false;
  ToneMapMode _toneMapMode = ToneMapMode.sdr;
  final ScrollController _scrollController = ScrollController();
  bool _heroCollapsed = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onHeroScroll);
    _service.addListener(_onServiceChanged);
    // "Hide spoilers" is a live setting: rebuild this screen's overview/
    // gallery gates when it flips in Settings, and load it once on entry.
    HideSpoilersStore.instance.addListener(_onSpoilersChanged);
    // Audio files skip this screen entirely: tapping a song plays it
    // directly (user request 2026-11-28). TMDB resolves videos only, so the
    // details page would show no info for a song anyway (no baked API key).
    // Video files also skip it when "Check online metadata before playback"
    // is OFF (Settings -> Metadata, Discord request 2026-11-30): play
    // directly without waiting for the metadata lookup. The route is
    // REPLACED so Back from the player returns to the browser, not to this
    // blank page.
    if (widget.video != null && _isAudioEntry) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          PlayerScreen.route(video: widget.video!),
        );
      });
      return;
    }
    if (widget.video != null) {
      // "Check online metadata before playback" OFF -> play the file
      // directly, skipping this details page and its metadata lookup.
      unawaited(() async {
        final check = await MetadataCheckStore.load();
        if (mounted && !check) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            Navigator.of(context).pushReplacement(
              PlayerScreen.route(video: widget.video!),
            );
          });
        }
      }());
    }
    unawaited(HideSpoilersStore.instance.load());
    _jellyfinInfo = widget.jellyfinInfo;
    _load();
    _refreshWatched();
    _loadDefaultEngine();
    _loadToneMapMode();
    if (widget.video != null) {
      _probing = true;
      _probeFile();
    }
  }

  void _onSpoilersChanged() {
    if (mounted) setState(() {});
  }

  void _onHeroScroll() {
    final collapsed = _scrollController.hasClients &&
        _scrollController.offset > 200 - kToolbarHeight - 24;
    if (collapsed != _heroCollapsed) {
      setState(() => _heroCollapsed = collapsed);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _service.removeListener(_onServiceChanged);
    HideSpoilersStore.instance.removeListener(_onSpoilersChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final meta = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback);
    setState(() {
      _meta = meta;
      _details = meta?.details;
    });
  }

  Future<void> _refreshWatched() async {
    try {
      final watched = await WatchedStore.load();
      if (mounted) setState(() => _watchedKeys = watched);
      await _refreshPositions();
    } catch (_) {}
  }

  Future<void> _loadDefaultEngine() async {
    try {
      final engine = await DefaultEngineStore.load();
      if (mounted) {
        setState(() {
          _defaultEngine = engine;
          _defaultEngineLoaded = true;
        });
      }
    } catch (_) {
      if (mounted) _defaultEngineLoaded = true;
    }
  }

  /// The HDR presentation mode the MPV engine will use - it decides what the
  /// "Play with MPV" caption may honestly claim.
  Future<void> _loadToneMapMode() async {
    try {
      final mode = await ToneMapStore.load();
      if (mounted) setState(() => _toneMapMode = mode);
    } catch (_) {}
  }

  Future<void> _refreshPositions() async {
    try {
      final keys = <String>[];
      for (final e in _entries) {
        final k = _watchedKeyForFile(e);
        if (k != null && k.isNotEmpty) keys.add(k);
      }
      for (final i in _jellyfinEntries) {
        final k = _watchedKeyForJellyfin(i);
        if (k != null && k.isNotEmpty) keys.add(k);
      }
      final result = await ResumeProgressHelper.load(keys);
      final map = <String, Duration>{};
      for (final e in result.positions.entries) {
        map[e.key] = Duration(milliseconds: e.value);
      }
      if (mounted) {
        setState(() {
          _positions = map;
          _durationsMs = result.durations;
        });
      }
      await _loadFolderMovieResume();
    } catch (_) {}
  }

  /// Irreversible delete of a **local** file, behind a confirmation that
  /// names the file and states plainly that it cannot be undone.
  ///
  /// Only reachable for entries [FileBrowserService.canDelete] accepts - a
  /// local file, never a directory and never a network source.
  Future<void> _confirmDeleteFile(FileEntry entry) async {
    final theme = Theme.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.colorScheme.surface,
        title: const Text('Delete file?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              entry.name,
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              'This permanently deletes the file from your device. '
              'It cannot be undone.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final failure =
        await FileBrowserService.instance.deleteLocalFile(entry.path);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (failure != null) {
      messenger.showSnackBar(SnackBar(content: Text(failure)));
      return;
    }
    // Drop the watched mark so a stale tick cannot come back for a file that
    // no longer exists.
    _watchedKeys.remove(_watchedKeyForFile(entry));
    await _loadFolderEntries();
  }

  Future<void> _toggleWatched(Object entry) async {
    final key = entry is FileEntry
        ? _watchedKeyForFile(entry)
        : _watchedKeyForJellyfin(entry as JellyfinItem);
    if (key == null || key.isEmpty) return;
    final now = !_watchedKeys.contains(key);
    setState(() {
      _watchedKeys = {..._watchedKeys};
      now ? _watchedKeys.add(key) : _watchedKeys.remove(key);
    });
    try {
      await WatchedStore.set(key, now);
    } catch (_) {}
  }

  /// Backfills already-watched shows/movies from SIMKL into the local watched
  /// store for this folder's episodes (mirrors smb_screen.dart's sync button).
  Future<void> _syncFromSimkl() async {
    final client = SimklClient();
    if (!client.isConfigured) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('SIMKL not configured')),
        );
      }
      return;
    }
    if (!await client.isAuthenticated()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sign in to SIMKL first')),
        );
      }
      return;
    }
    setState(() => _syncingSimkl = true);
    try {
      final watched = await client.fetchWatched();
      int marked = 0;
      for (final e in _entries) {
        if (e.isDirectory) continue;
        final key = _watchedKeyForFile(e);
        if (key == null || key.isEmpty || _watchedKeys.contains(key)) continue;
        final meta = _service.metaFor(TmdStore.identityKeyFor(_toVideoItem(e)));
        if (meta == null) continue;
         final id = meta.movie.tmdbId;
         if (id == null) continue;
         final isTv = meta.movie.kind == TmdKind.tv;

        final shouldMark =
            isTv ? watched.showSeasons.containsKey(id) : watched.movieIds.contains(id);
        if (shouldMark) {
          await WatchedStore.set(key, true);
          marked++;
        }
      }
      await _refreshWatched();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              marked > 0
                  ? 'Marked $marked as watched from SIMKL'
                  : 'Nothing new from SIMKL',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context).folderSimklSyncFailed('$e'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _syncingSimkl = false);
    }
  }

  String? _watchedKeyForFile(FileEntry e) =>
      e.isDirectory ? null : (e.resumeKey ?? e.path);

  /// The watched key of the single video this screen was opened for (an
  /// episode's overview/stills are withheld when "Hide spoilers" is on and
  /// this key carries no watched mark).
  String get _watchedKeyForSingleEpisode =>
      widget.folder == null ? _resumeKey : '';

  String? _watchedKeyForJellyfin(JellyfinItem i) {
    final s = _jellyfinServer;
    if (s == null || i.isFolder) return null;
    return _jellyfin.videoItem(s, i).resumeKey;
  }

  double? _resumeProgressForFile(FileEntry entry) {
    final k = _watchedKeyForFile(entry);
    if (k == null) return null;
    if (_watchedKeys.contains(k)) return 1.0;
    final pos = _positions[k];
    if (pos == null) return null;
    final durMs = _durationsMs[k];
    if (durMs != null && durMs > 0) {
      return (pos.inMilliseconds / durMs).clamp(0.0, 1.0);
    }
    return null;
  }

  double? _resumeProgressForJellyfin(JellyfinItem item) {
    final k = _watchedKeyForJellyfin(item);
    if (k == null) return null;
    if (_watchedKeys.contains(k)) return 1.0;
    final pos = _positions[k];
    if (pos == null) return null;
    final durMs = item.duration.inMilliseconds > 0
        ? item.duration.inMilliseconds
        : _durationsMs[k];
    if (durMs != null && durMs > 0) {
      return (pos.inMilliseconds / durMs).clamp(0.0, 1.0);
    }
    return null;
  }

  /// Folder mode: the folder's first standalone (non-episode) video, if any.
  /// A movie folder holds exactly one of these, which gets a direct Play
  /// button instead of the seasons/episodes view.
  FileEntry? get _folderMovieEntry {
    if (widget.folder == null || widget.folder!.isJellyfin) return null;
    for (final e in _entries) {
      if (e.isDirectory) continue;
      if (ParsedFileName.parse(e.name).isEpisode) continue;
      if (_epPattern.hasMatch(e.name)) continue;
      return e;
    }
    return null;
  }

  /// Whether the folder should be treated as a movie folder (a single Play
  /// button rather than a seasons/episodes list). True when TMDB matched a
  /// movie; when it matched a TV show it is always false. With no match, a
  /// flat folder of standalone videos (and no episodes/subfolders) is treated
  /// as a movie so a keyless/offline build still plays it.
  /// Exception: folders with multiple video files (e.g. Miscellaneous with
  /// random test files) are never movie folders - they must show the file list.
  bool get _isMovieFolder {
    if (widget.folder == null || widget.folder!.isJellyfin) return false;
    final videoCount = _entries.where((e) => !e.isDirectory).length;
    if (videoCount > 1) return false;
    final kind = _meta?.movie.kind;
    if (kind == TmdKind.movie) return true;
    if (kind == TmdKind.tv) return false;
    if (_folderMovieEntry == null) return false;
    final hasSeriesStructure = _entries.any((e) =>
        e.isDirectory ||
        ParsedFileName.parse(e.name).isEpisode ||
        _epPattern.hasMatch(e.name));
    return !hasSeriesStructure;
  }

  /// Folder mode: the folder's standalone movie as a playable [VideoItem]
  /// (built from [_folderMovieEntry]). Drives the movie-folder Play bar, the
  /// file info card and the subtitles card. Null when the folder is a series
  /// or has no standalone video.
  VideoItem? get _folderMovieVideo {
    final entry = _folderMovieEntry;
    if (entry == null) return null;
    return _toVideoItem(entry);
  }

  Future<void> _probeFile() async {
    final v = widget.video ?? _folderMovieVideo;
    if (v == null) return;
    try {
      // Ensure security-scoped bookmark is active for Files-app bookmarked
      // folders (iOS). No-op on Android.
      if (v.path != null) {
        await FileBrowserService.instance.resolvePath(v.path!);
      }
      final uri = v.uri ?? '';
      MediaProbeResult? r;
      if (uri.startsWith('ftp://') || uri.startsWith('sftp://') || uri.startsWith('ftps://')) {
        // FTP/SFTP: MediaExtractor can't open these URIs directly.
        // Download the first 8 MB to a temp file, probe that, clean up.
        r = await MediaProbe.instance.probeViaTempDownload(uri);
      } else {
        r = await MediaProbe.instance.probe(
          path: v.path,
          uri: v.uri,
          headers: v.httpHeaders,
          allowSelfSigned: v.allowSelfSigned,
        );
      }
      if (!mounted) return;
      setState(() {
        _probe = r;
        _probing = false;
      });
    } catch (_) {
      if (mounted) setState(() => _probing = false);
    }
  }

  /// How many frames of build/raster timing we still want to log.
  int _timingFramesLeft = 6;

  /// Logs build + raster duration for the first few frames after open.
  ///
  /// The 60s iOS stall happened with metadata already cached and the
  /// post-frame callback simply not firing, which means the pipeline was
  /// starved rather than merely slow. Timing separates the two cases: a huge
  /// `build` points at this widget tree, a huge `raster` at too much
  /// concurrent image work behind it.
  void _logFrameTimings(List<FrameTiming> timings) {
    if (_timingFramesLeft <= 0) return;
    for (final t in timings) {
      if (_timingFramesLeft <= 0) break;
      _timingFramesLeft--;
      AppDebugLog.mark(
        'TMD-OPEN: frame build=${(t.buildDuration.inMicroseconds / 1000).toStringAsFixed(1)}ms '
        'raster=${(t.rasterDuration.inMicroseconds / 1000).toStringAsFixed(1)}ms '
        'total=${(t.totalSpan.inMicroseconds / 1000).toStringAsFixed(1)}ms '
        'at ${_openWatch.elapsedMilliseconds}ms',
      );
    }
  }

  Future<void> _load() async {
    _openWatch.start();
    SchedulerBinding.instance.addTimingsCallback(_logFrameTimings);
    await _service.ensureLoaded();
    AppDebugLog.mark('TMD-OPEN: ensureLoaded took ${_openWatch.elapsedMilliseconds}ms');
    if (!mounted) return;
    setState(() {
      _meta = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback);
      _details = _meta?.details;
      _loading = _meta == null;
    });
    AppDebugLog.mark(
      'TMD-OPEN: first paint of cached state at ${_openWatch.elapsedMilliseconds}ms '
      '(cached=${_meta != null})',
    );
    // First frame AFTER this build settles - the number that matches what the
    // user perceives as "the screen finally appeared".
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppDebugLog.mark('TMD-OPEN: first frame at ${_openWatch.elapsedMilliseconds}ms');
    });
    AppDebugLog.mark(
      'TMD-OPEN: _load past first setState at ${_openWatch.elapsedMilliseconds}ms '
      '(mode=${widget.video != null ? 'video' : 'folder'})',
    );
    _loadResume();
    if (widget.folder != null) {
      await _loadFolderEntries();
      if (!mounted) return;
      // Files are the first priority: whatever the TMDB metadata state (not
      // cached yet, slow lookup, or failed), the folder's file list must be
      // visible. Never hold the full-screen spinner hostage to a metadata
      // fetch - details/seasons enrich the header progressively.
      setState(() => _loading = false);
      // Movie folder: probe the movie file once its entry is known (video mode
      // probes from initState; here the entry only exists after the listing).
      if (_probe == null && _folderMovieVideo != null) {
        _probing = true;
        _probeFile();
      }
    }
    // Server-side series info (poster/title/year/overview) for Jellyfin
    // folders - refreshed on open so image URLs carry the current token.
    if (widget.folder?.isJellyfin ?? false) {
      await _refreshJellyfinInfo();
      if (!mounted) return;
    }
    // Auto-resolve TMDB metadata for folders when not cached (e.g. the home
    // pre-fetch hadn't reached this folder yet, or TMDB was unreachable).
    // Pass the folder's file names so a folder name full of release-group
    // tags (`[VCB-Studio] … [Hi10p_1080p]`) can still resolve from the
    // episode filenames inside (issue #11).
    if (_meta == null && widget.folder != null) {
      try {
        await _service.resolveFolder(
          widget.folder!.metadataKey,
          widget.folder!.name,
          yearHint: widget.folder!.yearHint,
          fileNames: _entries.map((e) => e.name).toList(),
        );
      } catch (_) {}
      if (!mounted) return;
      final resolved = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback);
      if (resolved != null) {
        setState(() {
          _meta = resolved;
          _details = resolved.details;
        });
      }
    }
    // Auto-resolve TMDB metadata if not cached (every file
    // tap triggers a background lookup so the details page is never blank).
    if (_meta == null && widget.video != null) {
      try {
        await _service.resolve(
          widget.video!,
          parentFolderName: _computeParentFolderName(),
        );
      } catch (_) {
        // Network failure is non-fatal; the "Get Info" button remains.
      }
      if (!mounted) return;
      // File-level search can miss (e.g. "FINALE 01" → 0 TMDB hits).
      // Fall back to the same library-folder meta the home poster cards use.
      if (_service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback) == null) {
        await _inheritLibraryFolderMeta();
      }
      if (!mounted) return;
      final resolved = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback);
      if (resolved != null) {
        setState(() {
          _meta = resolved;
          _loading = false;
        });
      } else if (mounted) {
        setState(() => _loading = false);
      }
    }
    await _loadDetailsAndSeasons();
  }

  /// Carry the parent library folder's TMDB match onto this video's identity
  /// key (same path-prefix rule as the home Continue-watching cards).
  Future<void> _inheritLibraryFolderMeta() async {
    final video = widget.video;
    if (video == null) return;
    final path = video.path ?? video.uri ?? '';
    if (path.isEmpty) return;
    try {
      final folders = await LibraryFoldersStore.load();
      LibraryFolder? best;
      for (final f in folders) {
        if (f.isFile || f.path.isEmpty) continue;
        final prefix = f.path.endsWith('/') ? f.path : '${f.path}/';
        if (path == f.path || path.startsWith(prefix)) {
          if (best == null || f.path.length > best.path.length) best = f;
        }
      }
      if (best == null) return;
      if (_service.metaFor(best.metadataKey) == null) {
        await _service.resolveFolder(
          best.metadataKey,
          best.name,
          yearHint: best.yearHint,
          fileNames: [video.title],
        );
      }
      await _service.carryMeta(best.metadataKey, _identityKey);
    } catch (_) {
      // Non-fatal - details falls back to "No metadata loaded".
    }
  }

  /// Folder mode: load the folder's direct entries so the file list renders.
  Future<void> _loadFolderEntries() async {
    final folder = widget.folder!;
    if (folder.isJellyfin) {
      await _loadJellyfinEntries();
      return;
    }
    // SMB folder listing
    if (folder.source == LibraryFolderSource.smb) {
      try {
        final serverId = folder.networkServerId ?? '';
        final share = folder.networkShare ?? '';
        final path = folder.networkPath ?? '';
        final rawEntries = await SmbClient.instance.listDirectory(
          serverId,
          share,
          path,
        );
        if (!mounted) return;
        final entries = rawEntries.map((e) {
          final relPath = e.path.replaceAll('//', '/').replaceAll(RegExp(r'^/+'), '');
          return FileEntry(
            name: e.name,
            path: relPath,
            isDirectory: e.isDirectory,
            size: e.size,
            resumeKey: 'smb:$serverId/$share/$relPath',
          );
        }).toList();
        setState(() {
          _entries = entries;
          _folderError = null;
        });
        _refreshWatched();
        for (final entry in entries) {
          if (entry.isDirectory) continue;
          _service.resolve(_toVideoItem(entry)).catchError((_) => null);
        }
      } on PlatformException catch (e) {
        if (!mounted) return;
        setState(() {
          _folderError =
              e.message ?? AppLocalizations.of(context).detailsCouldNotListSmb;
        });
      }
      return;
    }
    // WebDAV folder listing
    if (folder.source == LibraryFolderSource.webdav) {
      try {
        final rawEntries = await WebDavClient.instance.listDirectory(
          folder.networkServerId ?? '',
          folder.networkPath ?? '',
        );
        if (!mounted) return;
        final entries = rawEntries.map((e) {
          return FileEntry(
            name: e.name,
            path: e.path,
            isDirectory: e.isDirectory,
            size: e.size,
          );
        }).toList();
        setState(() {
          _entries = entries;
          _folderError = null;
        });
        _refreshWatched();
        for (final entry in entries) {
          if (entry.isDirectory) continue;
          _service.resolve(_toVideoItem(entry)).catchError((_) => null);
        }
      } on PlatformException catch (e) {
        if (!mounted) return;
        setState(() {
          _folderError = e.message ??
              AppLocalizations.of(context).detailsCouldNotListWebdav;
        });
      }
      return;
    }
    // FTP folder listing
    if (folder.source == LibraryFolderSource.ftp) {
      try {
        final rawEntries = await FtpClient.instance.listDirectory(
          folder.networkServerId ?? '',
          folder.networkPath ?? '',
        );
        if (!mounted) return;
        final entries = rawEntries.map((e) {
          return FileEntry(
            name: e.name,
            path: e.path,
            isDirectory: e.isDirectory,
            size: e.size,
          );
        }).toList();
        setState(() {
          _entries = entries;
          _folderError = null;
        });
        _refreshWatched();
        for (final entry in entries) {
          if (entry.isDirectory) continue;
          _service.resolve(_toVideoItem(entry)).catchError((_) => null);
        }
      } on PlatformException catch (e) {
        if (!mounted) return;
        setState(() {
          _folderError =
              e.message ?? AppLocalizations.of(context).detailsCouldNotListFtp;
        });
      }
      return;
    }
    // UPnP/DLNA folder listing
    if (folder.source == LibraryFolderSource.upnp) {
      try {
        final rawEntries = await UpnpClient.instance.browse(
          folder.networkServerId ?? '',
          folder.networkPath ?? '',
        );
        if (!mounted) return;
        final entries = rawEntries.map((e) {
          return FileEntry(
            name: e.name,
            path: e.id,
            isDirectory: e.isDirectory,
            size: 0,
          );
        }).toList();
        setState(() {
          _entries = entries;
          _folderError = null;
        });
        _refreshWatched();
        for (final entry in entries) {
          if (entry.isDirectory) continue;
          _service.resolve(_toVideoItem(entry)).catchError((_) => null);
        }
      } on PlatformException catch (e) {
        if (!mounted) return;
        setState(() {
          _folderError =
              e.message ?? AppLocalizations.of(context).detailsCouldNotListDlna;
        });
      }
      return;
    }
    // Local folder listing
    try {
      final entries =
          await FileBrowserService.instance.listDirectory(folder.path);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _folderError = null;
      });
      _refreshWatched();
      // Background-resolve TMDB for all video files so metadata
      // is ready when the user taps a file.  Each file resolves independently
      // (no stagger) so the listener fires immediately per file and the tile
      // shows its poster as soon as the TMDB match lands - same as v0.3.8.
      for (final entry in entries) {
        if (entry.isDirectory) continue;
        _service.resolve(_toVideoItem(entry)).catchError((_) {
          return null;
        });
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _folderError = e.message ?? 'Could not list this folder';
      });
    }
  }

  /// Jellyfin folder mode: resolve the folder's saved server (by URL, so the
  /// current token is used) and list its children via the API. Folders first,
  /// then playables, each sorted by name - same ordering as the Jellyfin
  /// browser.
  Future<void> _loadJellyfinEntries() async {
    final folder = widget.folder!;
    try {
      final server =
          await _jellyfin.serverForUrl(folder.jellyfinServerUrl ?? '');
      if (server == null || !server.isAuthenticated) {
        throw const JellyfinException(
          'Jellyfin server is not signed in - open the Jellyfin screen and '
          'sign in first.',
        );
      }
      final items =
          await _jellyfin.getItems(server, folder.jellyfinItemId ?? '');
      if (!mounted) return;
      final folders = items.where((i) => i.isFolder).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      final playables = items.where((i) => i.isPlayable).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      setState(() {
        _jellyfinServer = server;
        _jellyfinEntries = [...folders, ...playables];
        _folderError = null;
      });
      _refreshWatched();
      // Background-resolve TMDB for all Jellyfin playables so
      // their tile shows a poster and the opened details screen has per-episode
      // names/ratings/stills ready (mirrors the FileBrowser path above).
      for (final item in playables) {
        final video = _jellyfin.videoItem(server, item);
        _service.resolve(video).catchError((_) {
          return null;
        });
      }
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _folderError = e is JellyfinException
            ? e.message
            : JellyfinClient.friendlyError(e);
      });
    }
  }


  /// Refreshes the folder's server-side metadata (poster/title/year/overview)
  /// from the Jellyfin server. Best-effort: a failure keeps whatever was passed
  /// in from home, and the Jellyfin entries still load regardless.
  Future<void> _refreshJellyfinInfo() async {
    final folder = widget.folder;
    final itemId = folder?.jellyfinItemId;
    if (itemId == null || itemId.isEmpty) return;
    try {
      var server = _jellyfinServer;
      server ??= await _jellyfin.serverForUrl(folder!.jellyfinServerUrl ?? '');
      if (server == null || !server.isAuthenticated) return;
      final info = await _jellyfin.getPrimaryPosterInfo(server, itemId);
      if (info == null || !mounted) return;
      await _jellyfin.saveFolderMeta(folder!.id, info);
      if (mounted) setState(() => _jellyfinInfo = info);
    } catch (_) {
      // Best-effort.
    }
  }

  int? _firstCachedSeason([TmdMeta? meta]) {
    final seasons = (meta ?? _meta)?.seasons.keys;
    if (seasons == null || seasons.isEmpty) return null;
    return seasons.first;
  }

  int _resolvedSeason(
    ParsedFileName parsed,
    TmdMeta? meta, {
    int? folderSeason,
  }) {
    return parsed.seasonWithFallback(
      folderSeason ?? meta?.folderSeason,
      firstAvailableSeason: _firstCachedSeason(meta),
    );
  }

  int _resolvedCurrentSeason(TmdMeta meta) {
    if (widget.folder?.isJellyfin == true) {
      final structured = _jellyfinEntries
          .map((entry) => entry.parentIndexNumber)
          .whereType<int>()
          .toSet();
      if (structured.length == 1) return structured.single;
    } else if (widget.folder != null) {
      final explicit = <int>{};
      for (final entry in _entries.where((e) => !e.isDirectory)) {
        final parsed = ParsedFileName.parse(entry.name);
        if (parsed.hasExplicitSeason) explicit.add(parsed.season);
      }
      if (explicit.length == 1) return explicit.single;
    }
    return _resolvedSeason(_parsed, meta);
  }

  /// Pulls the full details and the per-episode season data (TV shows only).
  /// Season numbers to fetch come from the files actually present.
  Future<void> _loadDetailsAndSeasons() async {
    final meta = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback);
    if (meta == null) return;
    final details = await _service.detailsFor(_identityKey);
    AppDebugLog.mark(
      'TMD-OPEN: detailsFor took ${_openWatch.elapsedMilliseconds}ms total',
    );
    if (mounted) setState(() => _details = details);
    if (meta.movie.kind != TmdKind.tv) return;
    // The 30s freeze starts somewhere between here and the first frame, and the
    // season markers never arrived - so bracket EVERY await from here on
    // rather than after the fact. A marker that prints tells us the step
    // completed; the first one that DOESN'T print is the blocker.
    AppDebugLog.mark(
      'TMD-OPEN: seasonNameMapFor -> start at ${_openWatch.elapsedMilliseconds}ms',
    );
    // Season names first so _seasonsNeeded can map roman-numeral / titled
    // season subfolders ("Strike the Blood II") onto their TMDB season number.
    _seasonNameMap = await _service.seasonNameMapFor(_identityKey);
    AppDebugLog.mark(
      'TMD-OPEN: seasonNameMapFor done at ${_openWatch.elapsedMilliseconds}ms',
    );
    if (!mounted) return;
    final needed = _seasonsNeeded();
    AppDebugLog.mark(
      'TMD-OPEN: seasons needed = $needed at ${_openWatch.elapsedMilliseconds}ms',
    );
    for (final season in needed) {
      AppDebugLog.mark(
        'TMD-OPEN: seasonFor($season) start at ${_openWatch.elapsedMilliseconds}ms',
      );
      await _service.seasonFor(_identityKey, season);
      AppDebugLog.mark(
        'TMD-OPEN: season $season at ${_openWatch.elapsedMilliseconds}ms total',
      );
      if (!mounted) return;
    }
    // Re-read meta from cache - seasonFor may have enriched it with poster
    // data.  The listener (_onServiceChanged) should fire, but the final
    // rebuild must happen here too to avoid a stale _meta when the last
    // seasonFor finishes and the widget is already idle.
    if (mounted) {
      final freshMeta = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback) ?? meta;
      setState(() => _meta = freshMeta);
    }
    // Single episode (video mode, not a folder): enrich it with its own cast
    // and still frames once the season list is loaded.
    final effectiveSeason = _resolvedSeason(_parsed, meta);
    if (widget.folder == null &&
        _parsed.isEpisode &&
        effectiveSeason > 0 &&
        _parsed.episode > 0) {
      await _service.episodeDetailsFor(
        _identityKey,
        effectiveSeason,
        _parsed.episode,
      );
      if (!mounted) return;
    }
  }

  /// Which season numbers to fetch per-episode data for. Single episode → its
  /// own season; folder mode → the seasons present in the local file list (or
  /// the Jellyfin item's season numbers). Also scans subfolder names so season
  /// folders (e.g. "Show Name S02 1080p") get their TMDB season posters.
  List<int> _seasonsNeeded() {
    if (widget.folder != null) {
      if (widget.folder!.isJellyfin) {
        return _jellyfinEntries
            .where((i) => i.isPlayable)
            .map((i) => i.parentIndexNumber ?? 0)
            .where((s) => s > 0)
            .toSet()
            .toList();
      }
      final seasons = <int>{};
      // Seasons from video file names.
      for (final e in _entries.where((e) => !e.isDirectory)) {
        final p = ParsedFileName.parse(e.name);
        if (p.hasExplicitSeason) {
          seasons.add(p.season);
        } else if (p.isEpisode && p.season > 0) {
          seasons.add(p.season);
        }
      }
      // Seasons from subfolder names (e.g. "Show S02 ...").
      for (final e in _entries.where((e) => e.isDirectory)) {
        final s = _seasonNumberFromFolder(e.name);
        if (s != null && s > 0) seasons.add(s);
      }
      // When folderSeason is set (from TMDB season-name matching), always
      // fetch that season's data even if parsed seasons are all 0 (anime [01]).
      if (_meta?.folderSeason != null) seasons.add(_meta!.folderSeason!);
      return seasons.toList();
    }
    if (_parsed.isEpisode) {
      final effectiveSeason = _resolvedSeason(_parsed, _meta);
      return [effectiveSeason].where((s) => s > 0).toList();
    }
    return const [];
  }

  /// The TMDB episode matching a local file, or null (movie / no season data).
  TmdEpisode? _episodeFor(FileEntry entry) {
    final parsed = ParsedFileName.parse(entry.name);
    if (!parsed.isEpisode) return null;
    final season = _resolvedSeason(parsed, _meta);
    return _meta?.seasons[season]?.episode(parsed.episode);
  }

  /// The TMDB episode matching a Jellyfin playable, or null.
  TmdEpisode? _episodeForItem(JellyfinItem item) {
    final season = item.parentIndexNumber;
    final episode = item.indexNumber;
    if (season == null || episode == null) return null;
    return _meta?.seasons[season]?.episode(episode);
  }

  /// Parse a season number from a subfolder name (e.g. "Strike The Blood S02
  /// [1080p]..." → 2). Returns null when the name doesn't contain a season
  /// tag.
  int? _seasonNumberFromFolder(String name) {
    final parsed = ParsedFileName.parse(name);
    if (parsed.season > 0) return parsed.season;
    // Fallback: bare Sxx pattern (e.g. "S02", "Season 2").
    final sMatch = RegExp(r'\bS(\d{1,2})\b', caseSensitive: false)
        .firstMatch(name);
    if (sMatch != null) return int.tryParse(sMatch.group(1)!);
    final seasonMatch =
        RegExp(r'\bSeason\s*(\d{1,2})\b', caseSensitive: false)
            .firstMatch(name);
    if (seasonMatch != null) return int.tryParse(seasonMatch.group(1)!);
    // Season folders named by their TMDB title (roman numerals - "Strike the
    // Blood II" → 2). _seasonNameMap is loaded by _loadDetailsAndSeasons.
    final names = _seasonNameMap;
    if (names != null && names.isNotEmpty) {
      final s = TmdService.matchFolderToSeasonName(name, names);
      if (s != null && s > 0) return s;
    }
    return null;
  }

  /// TMDB season poster URL for a subfolder, or null.
  String? _seasonPosterUrlForFolder(FileEntry entry) {
    final s = _seasonNumberFromFolder(entry.name);
    if (s == null || _meta == null) return null;
    return _meta!.seasons[s]?.posterUrl(width: 300);
  }

  /// Display name for a season subfolder.
  String _seasonNameForFolder(FileEntry entry) {
    final s = _seasonNumberFromFolder(entry.name);
    if (s != null && _meta?.seasons[s]?.name != null) {
      final genericName = 'Season $s';
      final tmdbName = _meta!.seasons[s]!.name;
      if (tmdbName != genericName) return '$genericName · $tmdbName';
      return genericName;
    }
    // Fall back to the folder name (strip trailing noise for cleaner display).
    return entry.name;
  }

  /// Mirrors the player's resume rules: ignore trivial positions and
  /// "basically finished" ones.
  Future<void> _loadResume() async {
    if (_resumeKey.isEmpty) return;
    final results = await Future.wait([
      ResumeStore.positionFor(_resumeKey, engine: 'media3'),
      ResumeStore.positionFor(_resumeKey, engine: 'mpv'),
      LastEngineStore.load(_resumeKey),
    ]);
    Duration? position = results[0] as Duration?;
    Duration? positionMpv = results[1] as Duration?;
    final lastEngine = results[2] as String?;
    // Filter trivial / near-end positions.
    if (position != null && position < const Duration(seconds: 10)) {
      position = null;
    }
    if (positionMpv != null && positionMpv < const Duration(seconds: 10)) {
      positionMpv = null;
    }
    final video = widget.video;
    if (video != null && video.duration > Duration.zero) {
      if (position != null && video.duration - position < const Duration(seconds: 5)) {
        position = null;
      }
      if (positionMpv != null && video.duration - positionMpv < const Duration(seconds: 5)) {
        positionMpv = null;
      }
    }
    if (mounted && (position != _resumePosition || positionMpv != _resumePositionMpv || lastEngine != _lastEngine)) {
      setState(() {
        _resumePosition = position;
        _resumePositionMpv = positionMpv;
        _lastEngine = lastEngine;
      });
    }
  }

  /// Folder mode: load the per-engine playhead for the folder's movie file so
  /// the bottom Play bar can show "Resume from m:ss". Mirrors [_loadResume].
  Future<void> _loadFolderMovieResume() async {
    final entry = _folderMovieEntry;
    final key = entry == null ? null : _watchedKeyForFile(entry);
    if (key == null || key.isEmpty) {
      if (mounted &&
          (_folderMovieResumeM3 != null ||
              _folderMovieResumeMpv != null ||
              _folderMovieLastEngine != null)) {
        setState(() {
          _folderMovieResumeM3 = null;
          _folderMovieResumeMpv = null;
          _folderMovieLastEngine = null;
        });
      }
      return;
    }
    final results = await Future.wait([
      ResumeStore.positionFor(key, engine: 'media3'),
      ResumeStore.positionFor(key, engine: 'mpv'),
      LastEngineStore.load(key),
    ]);
    Duration? position = results[0] as Duration?;
    Duration? positionMpv = results[1] as Duration?;
    final lastEngine = results[2] as String?;
    if (position != null && position < const Duration(seconds: 10)) {
      position = null;
    }
    if (positionMpv != null && positionMpv < const Duration(seconds: 10)) {
      positionMpv = null;
    }
    final durMs = _durationsMs[key];
    if (durMs != null && durMs > 0) {
      if (position != null && durMs - position.inMilliseconds < 5000) {
        position = null;
      }
      if (positionMpv != null && durMs - positionMpv.inMilliseconds < 5000) {
        positionMpv = null;
      }
    }
    if (!mounted) return;
    if (position != _folderMovieResumeM3 ||
        positionMpv != _folderMovieResumeMpv ||
        lastEngine != _folderMovieLastEngine) {
      setState(() {
        _folderMovieResumeM3 = position;
        _folderMovieResumeMpv = positionMpv;
        _folderMovieLastEngine = lastEngine;
      });
    }
  }

  /// Clears a wrong auto-fetched (or manually pinned) match so the metadata
  /// is dropped everywhere (home cards included) and the screen falls back to
  /// the no-match state, where it can be re-searched or just played.
  /// [TmdService.removeInfo] also suppresses the key so home/refresh never
  /// silently re-fetches the same match (the remove-info loop on-device).
  Future<void> _removeInfo() async {
    await _service.removeInfo(_identityKey);
    if (!mounted) return;
    setState(() {
      _meta = null;
      _details = null;
      _loading = false;
    });
  }

  /// The ⋮ that opens the artwork actions (issue #33).
  ///
  /// Shared by both app bars in this screen: the hero path renders
  /// `appBar: null` plus its own [SliverAppBar], and the plain path renders a
  /// regular [AppBar], so the button has to exist in both to be visible on
  /// every kind of details page.
  Widget _artworkMenuButton() => IconButton(
        tooltip: 'More options',
        icon: const Icon(Icons.more_vert),
        onPressed: _showArtworkMenu,
      );

  /// "Change poster" / "Change backdrop" behind a single ⋮ in the app bar.
  ///
  /// There is deliberately no "Set default" row any more. The reset was
  /// implicated in a backdrop that appeared for a moment and then went blank
  /// after re-entering the folder, and that was never root-caused: the metadata
  /// cache was verified correct and stable, the artwork URL returned a valid
  /// 200 JPEG, and clearing the image cache did not help. Offering an undo that
  /// leads into an unexplained blank state is worse than not offering it, so it
  /// is omitted until the cause is understood. TmdService.resetArtwork and
  /// detailsFor(force:) remain in place so it can be reinstated cheaply.
  Future<void> _showArtworkMenu() async {
    final changed = await showArtworkMenuForKey(context, _identityKey);
    if (changed && mounted) {
      // The screen renders the cached _meta, but artwork overrides are applied
      // inside metaFor() - so re-read through it, or the pick appears to do
      // nothing here (it only showed up later, from Home).
      setState(() => _meta = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback) ?? _meta);
    }
  }



  /// Opens the "Change poster" / "Change backdrop" picker (issue #33).
  ///
  /// The pick is stored against [_identityKey] and applied at read time by
  /// `TmdService.metaFor`, so it updates this screen and every card showing the
  /// same item, and it survives the next re-resolution.


  Future<void> _fixMatch() async {
    final parsed = ParsedFileName.parse(
      widget.folder?.name ?? widget.video!.title,
      parentFolderName: _parentFolderNameFromPath,
    );
    // Folder / parent-folder name drives season auto-match for shows like
    // "Railgun S" (issue #22) when the dialog has to pin a season.
    final seasonHintFolder = widget.folder?.name.isNotEmpty == true
        ? widget.folder!.name
        : (_parentFolderNameFromPath.isNotEmpty
            ? _parentFolderNameFromPath
            : null);
    final picked = await showTmdbFixMatchDialog(
      context,
      initialQuery: parsed.seriesName ?? parsed.title,
      initialYear: parsed.year,
      initialKind: parsed.isEpisode ? TmdKind.tv : TmdKind.movie,
      folderName: seasonHintFolder,
    );
    if (picked == null || !mounted) return;
    if (widget.folder != null) {
      await _service.setManualFolder(
        widget.folder!.metadataKey,
        picked.movie,
        folderSeason: picked.season,
        folderName: seasonHintFolder,
      );
    } else {
      await _service.setManual(
        widget.video!,
        picked.movie,
        folderSeason: picked.season,
        folderName: seasonHintFolder,
      );
    }
    // When the file card was opened from the home grid, the home card reads
    // metaFor(parentMetadataKey), not metaFor(video.resumeKey). Update the
    // folder key too so the poster refreshes on return.
    if (widget.parentMetadataKey != null && widget.folder == null) {
      await _service.setManualFolder(
        widget.parentMetadataKey!,
        picked.movie,
        folderSeason: picked.season,
        folderName: seasonHintFolder,
      );
    }
    if (!mounted) return;
    final meta = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback);
    setState(() => _meta = meta);
    await _loadDetailsAndSeasons();
  }

  /// Picks the engine for a play/resume. An explicit [engine] button always
  /// wins. Otherwise a pinned Settings default (Media3 / libmpv) wins over
  /// the sticky "last engine used for this file" - otherwise switching the
  /// default back to Media3 still resumes with MPV. Sticky last-engine only
  /// applies in Auto / Ask every time, so the per-engine playhead stays
  /// continuous.
  PlayEngine _resolveEngine({PlayEngine? engine, bool fromBeginning = false}) {
    if (engine != null) {
      debugPrint('_resolveEngine: explicit engine=$engine');
      return engine;
    }
    // Audio plays on Media3 by default (proper IEC61937 passthrough), but the
    // user's default engine is honored: MPV gives byte-offset seeking on
    // unseekable containers (fragmented m4a without sidx) but PCM-only audio.
    if (_isAudioEntry && _defaultEngine == DefaultEngine.mpv) {
      debugPrint('_resolveEngine: audio + MPV default → MPV');
      return PlayEngine.mpv;
    }
    if (_isAudioEntry) {
      debugPrint('_resolveEngine: audio → Media3');
      return PlayEngine.media3;
    }
    if (_defaultEngine == DefaultEngine.mpv) {
      debugPrint('_resolveEngine: video + MPV default → MPV');
      return PlayEngine.mpv;
    }
    if (_defaultEngine == DefaultEngine.media3) {
      debugPrint('_resolveEngine: video + Media3 default → Media3');
      return PlayEngine.media3;
    }
    if (!fromBeginning && _lastEngine == 'mpv') {
      debugPrint('_resolveEngine: video + lastEngine=MPV → MPV');
      return PlayEngine.mpv;
    }
    debugPrint('_resolveEngine: video → Media3 (default)');
    return PlayEngine.media3;
  }

  /// Same as [_resolveEngine] for the folder-mode standalone movie.
  PlayEngine _resolveFolderEngine({bool fromBeginning = false}) {
    // Audio always plays on Media3 (see _resolveEngine for why).
    if (_isAudioEntry) {
      return PlayEngine.media3;
    }
    if (_defaultEngine == DefaultEngine.mpv) return PlayEngine.mpv;
    if (_defaultEngine == DefaultEngine.media3) return PlayEngine.media3;
    if (!fromBeginning && _folderMovieLastEngine == 'mpv') {
      return PlayEngine.mpv;
    }
    return PlayEngine.media3;
  }

  Future<void> _play({
    bool fromBeginning = false,
    PlayEngine? engine,
    StreamQuality quality = StreamQuality.original,
  }) async {
    debugPrint('_play called: fromBeginning=$fromBeginning engine=$engine video=${widget.video?.title} quality=$quality');
    // Pref load is async - if Resume is tapped before it lands, a stale
    // `ask` + sticky last-engine would reopen MPV after the user picked Media3.
    if (!_defaultEngineLoaded) {
      await _loadDefaultEngine();
      if (!mounted) return;
    }
    final VideoItem target;
    if (quality != StreamQuality.original) {
      final l10n = AppLocalizations.of(context);
      final tierVideo = await _jellyfin.transcodedVideoItem(
        widget.video!,
        quality,
      );
      if (!mounted) return;
      if (tierVideo == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.playerStreamQualityFailed)),
        );
        return;
      }
      target = tierVideo;
    } else {
      target = widget.video!;
    }
    final resolved = _resolveEngine(engine: engine, fromBeginning: fromBeginning);
    debugPrint('_play: resolved engine=$resolved');
    await Navigator.of(context).push(
      PlayerScreen.route(
        video: target,
        startFromBeginning: fromBeginning,
        initialEngine: resolved,
      ),
    );
    // Wait for the player's orientation restore (landscape → portrait) to
    // settle before triggering a rebuild. Without this delay, _loadResume's
    // setState fires while MediaQuery data is still mid-transition, which
    // can corrupt the Scaffold layout (bottom bar jumps to top) and crash.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    // The playhead may have moved (or the video finished) - refresh the label.
    await _loadResume();
    // Also refresh progress bars for sibling episode tiles.
    await _refreshPositions();
  }

  /// Long-press wrapper for the Play buttons (quick win #7): a Jellyfin item
  /// opens the stream-quality sheet on a long-press while the plain tap still
  /// plays. Non-Jellyfin sources simply open nothing.
  Widget _qualityLongPress(Widget child) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: () => _openQualitySheet(),
        child: child,
      );

  /// Long-press on Play (quick win #7): pick a server-transcoded tier before
  /// playback starts. Jellyfin items only - the tier is expressed as a URI
  /// this client can build, so any other source has nothing to offer. TV
  /// reaches the same picker from the player sheet instead.
  Future<void> _openQualitySheet() async {
    final video = widget.video;
    if (video == null || video.jellyfinServerId == null) return;
    // Audio items have no video tiers to offer (Jellyfin streams them from
    // the /Audio/ endpoint).
    if (!isVideoQualityAvailable(JellyfinClient.mediaTypeForVideo(video))) return;
    final l10n = AppLocalizations.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF16161A),
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.playerStreamQuality,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.playerStreamQualityCaption,
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              ),
              for (final q in StreamQuality.values)
                ListTile(
                  leading: Icon(
                    q == StreamQuality.original
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  color: q == StreamQuality.original
                      ? Colors.white
                      : Colors.white54,
                ),
                  title: Text(q.label,
                      style: const TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(_play(quality: q));
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Folder mode: play the folder's standalone movie file directly. Unlike
  /// [_play] (video mode), the video is built from the folder's entry, not
  /// [widget.video], which is null in folder mode.
  Future<void> _playFolderMovie({bool fromBeginning = false}) async {
    final entry = _folderMovieEntry;
    if (entry == null) return;
    if (!_defaultEngineLoaded) {
      await _loadDefaultEngine();
      if (!mounted) return;
    }
    final video = _toVideoItem(entry);
    final resolved = _resolveFolderEngine(fromBeginning: fromBeginning);
    await Navigator.of(context).push(
      PlayerScreen.route(
        video: video,
        startFromBeginning: fromBeginning,
        initialEngine: resolved,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    await _loadFolderMovieResume();
    await _refreshPositions();
  }

  /// True when the entry is an audio-only file. Audio plays on Media3 by
  /// default (IEC61937 passthrough to HDMI), but MPV is offered as an
  /// alternative for files Media3 can't seek (e.g. fragmented MP4 without
  /// an sidx index). iOS has no mpv and keeps AetherEngine.
  bool get _isAudioEntry {
    final name = widget.video?.path ??
        widget.video?.uri ??
        widget.video?.title ??
        widget.folder?.name ??
        '';
    return isAudioFile(name);
  }

  /// The libmpv engine is Android-only (iOS playback is AetherEngine), so the
  /// "Play with MPV" option only shows on Android. Shown for audio files when
  /// the default engine is Media3 or Ask - Media3 gives IEC61937 passthrough
  /// (Dolby Atmos / AC3 / DTS bitstream), MPV gives byte-offset seeking on
  /// unseekable containers (fragmented m4a without sidx) but PCM-only audio.
  bool get showMpvOption =>
      Platform.isAndroid &&
      _isAudioEntry &&
      (_defaultEngine == DefaultEngine.media3 ||
          _defaultEngine == DefaultEngine.ask ||
          _defaultEngine == DefaultEngine.mpv);

  /// Suffix shown on the Play button when a specific engine is the default.
  String get _engineSuffix => switch (_defaultEngine) {
        DefaultEngine.auto => '',
        DefaultEngine.media3 => '',
        DefaultEngine.mpv => ' (MPV)',
        DefaultEngine.ask => '',
      };

  /// Whether the current video is a network source (downloadable).
  bool get _isNetworkSource {
    final video = widget.video;
    if (video == null) return false;
    final src = video.playbackSource;
    // FTP can't be downloaded (Dart HttpClient doesn't support ftp://).
    if (src == null || src == PlaybackSource.ftp) return false;
    // A local file normally needs no download - but one on a USB drive or SD
    // card does: it is on removable storage and invisible to anything reading
    // the device's own Downloads folder. Copying it into
    // `<Downloads>/DreamPlayer/` is the same action, through the same
    // DownloadManager path, with the same progress and notification.
    if (src == PlaybackSource.files) return _isOnRemovableStorage;
    return true;
  }

  /// True when the file lives outside the device's internal storage.
  ///
  /// The mount-point rule lives in [isOnRemovableStorage] because the file
  /// browser needs the same answer (issue #50).
  bool get _isOnRemovableStorage =>
      isOnRemovableStorage(widget.video?.path);

  bool get _isDownloaded {
    final video = widget.video;
    if (video == null) return false;
    final key = video.resumeKey ?? video.path ?? video.uri ?? '';
    return DownloadManager.instance.isDownloaded(key);
  }

  Future<void> _downloadVideo() async {
    final video = widget.video;
    if (video == null) return;
    final gate = checkGate(
      gateEnabled: true,
      advanced: Entitlements.instance.isEntitled,
      paywallActive: Entitlements.instance.effectivePaywallEnabled,
    );
    if (gate == GateResult.paywallNeeded) {
      final purchased = await showPaywall(context);
      if (!purchased) return;
    }
    try {
      await DownloadManager.instance.startDownload(video);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context).playerDownloadingTitle(video.title),
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context).playerDownloadFailed('$e'),
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  /// The secondary engine button: picks libmpv up front, before any Media3
  /// backend is created. mpv runs hardware-first (`hwdec=auto-safe`) and falls
  /// back to its own FFmpeg software decode - a full second main player, not a
  /// fallback. Renders SDR (Flutter texture): no Dolby Vision / HDR there.
  ///
  /// When the user previously played this video via mpv, the button is tinted
  /// and carries the "Resume from m:ss" label so the user knows which engine
  /// holds the saved playhead.
  /// On TV, wrap a button in [TvFocusWrap] so the D-pad gets the focus ring and
  /// reliable traversal (Discord report 2026-11-30: D-pad navigation broken
  /// while selecting the playback engine). On touch devices the plain button.
  Widget _tvWrap(Widget child) => isTvMode(context)
      ? TvFocusWrap(margin: EdgeInsets.zero, child: child)
      : child;

  List<Widget> _mpvButton({required Duration? resume}) {
    final hasResume = resume != null;
    final label = hasResume
        ? AppLocalizations.of(context).detailsResumeFrom('${_formatClock(resume)} (MPV)')
        : 'Play with MPV';
    final icon = const Icon(Icons.video_settings_outlined);
    return [
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: _tvWrap(hasResume
                ? FilledButton.icon(
                    onPressed: () => _play(engine: PlayEngine.mpv),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
                      foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
                    ),
                    icon: icon,
                    label: Text(label, overflow: TextOverflow.ellipsis),
                  )
                : OutlinedButton.icon(
                    onPressed: () => _play(engine: PlayEngine.mpv),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    icon: icon,
                    label: Text(label, overflow: TextOverflow.ellipsis),
                  )),
          ),
          if (hasResume) ...[
            const SizedBox(width: 12),
            Tooltip(
              message: AppLocalizations.of(context).playerWatchBeginningMpv,
              child: FilledButton.tonal(
                onPressed: () => _play(fromBeginning: true, engine: PlayEngine.mpv),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: EdgeInsets.zero,
                ),
                child: const Icon(Icons.replay),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 4),
      Text(
        switch (_toneMapMode) {
          ToneMapMode.sdr => 'SDR only - no Dolby Vision / HDR (Media3 handles those)',
          ToneMapMode.native =>
            'Native HDR/DV passthrough - needs an HDR-capable display',
          ToneMapMode.linear => 'Linear HDR - brighter, but not Dolby Vision',
          ToneMapMode.pq => 'HDR10 tone-mapped in-engine (hdr-toys)',
          ToneMapMode.hlg => 'HLG tone-mapped in-engine (hdr-toys)',
          ToneMapMode.bt2020 => 'Wide-gamut tone-map in-engine (hdr-toys)',
        },
        style: const TextStyle(fontSize: 11, color: Colors.white54),
        textAlign: TextAlign.center,
      ),
    ];
  }

  /// Folder mode: open an entry. Subfolders go into [FolderScreen] (deep
  /// navigation); files open their own details screen. Episodes of the
  /// folder's TV show carry the folder's meta (season data shows instantly);
  /// standalone movies must resolve their own title.
  Future<void> _openFolderEntry(FileEntry entry) async {
    if (entry.isDirectory) {
      final src = widget.folder?.source ?? LibraryFolderSource.files;
      final subFolder = switch (src) {
        LibraryFolderSource.smb => () {
            String subNetworkPath = entry.path;
            if (!subNetworkPath.startsWith('/')) {
              final parentPath = widget.folder?.networkPath ?? '';
              subNetworkPath = '$parentPath/${entry.path}'.replaceAll('//', '/');
            }
            return LibraryFolder(
              id: '${widget.folder!.id}_${entry.name.hashCode}',
              name: entry.name,
              path: 'smb://${widget.folder!.networkShare}/$subNetworkPath',
              addedAt: widget.folder!.addedAt,
              source: LibraryFolderSource.smb,
              networkServerId: widget.folder!.networkServerId,
              networkShare: widget.folder!.networkShare,
              networkPath: subNetworkPath,
            );
          }(),
        LibraryFolderSource.webdav => () {
            final parentPath = widget.folder?.networkPath ?? '';
            final subPath = entry.path.startsWith('/')
                ? entry.path
                : '$parentPath/${entry.path}'.replaceAll('//', '/');
            return LibraryFolder(
              id: '${widget.folder!.id}_${entry.name.hashCode}',
              name: entry.name,
              path: 'webdav:${widget.folder!.networkServerId}$subPath',
              addedAt: widget.folder!.addedAt,
              source: LibraryFolderSource.webdav,
              networkServerId: widget.folder!.networkServerId,
              networkPath: subPath,
              networkLabel: widget.folder!.networkLabel,
            );
          }(),
        LibraryFolderSource.ftp => () {
            final parentPath = widget.folder?.networkPath ?? '';
            final subPath = entry.path.startsWith('/')
                ? entry.path
                : '$parentPath/${entry.path}'.replaceAll('//', '/');
            return LibraryFolder(
              id: '${widget.folder!.id}_${entry.name.hashCode}',
              name: entry.name,
              path: 'ftp:${widget.folder!.networkServerId}$subPath',
              addedAt: widget.folder!.addedAt,
              source: LibraryFolderSource.ftp,
              networkServerId: widget.folder!.networkServerId,
              networkPath: subPath,
              networkLabel: widget.folder!.networkLabel,
            );
          }(),
        LibraryFolderSource.upnp => () {
            final parentPath = widget.folder?.networkPath ?? '';
            final subId = entry.path;
            final subPath = subId.startsWith('0')
                ? subId
                : '$parentPath/$subId'.replaceAll('//', '/');
            return LibraryFolder(
              id: '${widget.folder!.id}_${entry.name.hashCode}',
              name: entry.name,
              path: 'upnp:${widget.folder!.networkServerId}$subPath',
              addedAt: widget.folder!.addedAt,
              source: LibraryFolderSource.upnp,
              networkServerId: widget.folder!.networkServerId,
              networkPath: subPath,
            );
          }(),
        _ => () {
            String subLocalPath = entry.path;
            if (!subLocalPath.startsWith('/')) {
              final parentPath = widget.folder?.path ?? '';
              subLocalPath = '$parentPath/${entry.path}'.replaceAll('//', '/');
            }
            return LibraryFolder(
              id: '${widget.folder!.id}_${entry.name.hashCode}',
              name: entry.name,
              path: subLocalPath,
              addedAt: widget.folder!.addedAt,
              source: src,
            );
          }(),
      };
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TmdDetailsScreen(folder: subFolder),
        ),
      );
      await _loadFolderEntries();
      await _loadDetailsAndSeasons();
      return;
    }
    final video = _toVideoItem(entry);
    final meta = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback);
    final videoKey = TmdStore.identityKeyFor(video);
    final parsed = ParsedFileName.parse(entry.name);
    final isEpisode = parsed.isEpisode || _epPattern.hasMatch(entry.name);
    if (meta != null && isEpisode && meta.movie.kind == TmdKind.tv) {
      try {
        // Carry the folder's full meta (movie + details + seasons) onto the
        // episode's key so its details screen shows the episode's own
        // name/overview/rating instantly - a bare `setManual` would drop the
        // already-loaded season data and force a re-fetch on every tap.
        await _service.carryMeta(_identityKey, videoKey);
      } catch (_) {}
    } else if (meta != null) {
      // A standalone movie must resolve its own title. Drop any folder meta
      // previously carried onto this key (from an older build) so the video's
      // details screen re-searches instead of showing the folder's match.
      final existing = _service.metaFor(videoKey);
      if (existing != null &&
          existing.movie.providerKey == meta.movie.providerKey) {
        try {
          await _service.clear(videoKey);
        } catch (_) {}
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TmdDetailsScreen(video: video),
      ),
    );
    await _loadResume();
    await _refreshPositions();
  }

  VideoItem _toVideoItem(FileEntry entry) {
    final info = extractFileInfo(entry.name);
    if (widget.folder?.source == LibraryFolderSource.smb) {
      final share = widget.folder!.networkShare ?? '';
      final serverId = widget.folder!.networkServerId ?? '';
      final relPath = entry.path.replaceAll('//', '/').replaceAll(RegExp(r'^/+'), '');
      final resumeKey = 'smb:$serverId/$share/$relPath';
      return VideoItem(
        id: 'smb_${widget.folder!.id}_${entry.path.hashCode}',
        title: entry.name,
        // Native Media3 (SmbDataSource) and the libmpv SMB loopback both
        // resolve `smb://<serverId>/<share>/<path>` - the <serverId> is the
        // native server id whose saved credentials SmbStore resolves. Omitting
        // it (as `smb://<share>/<path>`) makes both engines fail to open.
        path: 'smb://$serverId/$share/$relPath',
        resumeKey: resumeKey,
        duration: Duration.zero,
        sizeBytes: entry.size,
        videoCodec: info.videoCodec,
        audioCodec: info.audioCodec,
        audioChannels: info.audioChannels,
        audioLanguage: info.audioLanguage,
        resolution: info.resolution,
        fps: info.fps,
        hdrHint: info.hdrHint,
      );
    }
    if (widget.folder?.source == LibraryFolderSource.webdav) {
      final serverId = widget.folder!.networkServerId ?? '';
      final relPath = entry.path.replaceAll('//', '/');
      final resumeKey = 'webdav:$serverId$relPath';
      return VideoItem(
        id: 'webdav_${widget.folder!.id}_${entry.path.hashCode}',
        title: entry.name,
        path: 'webdav://$serverId$relPath',
        resumeKey: resumeKey,
        duration: Duration.zero,
        sizeBytes: entry.size,
        videoCodec: info.videoCodec,
        audioCodec: info.audioCodec,
        audioChannels: info.audioChannels,
        audioLanguage: info.audioLanguage,
        resolution: info.resolution,
        fps: info.fps,
        hdrHint: info.hdrHint,
      );
    }
    if (widget.folder?.source == LibraryFolderSource.ftp) {
      final serverId = widget.folder!.networkServerId ?? '';
      final relPath = entry.path.replaceAll('//', '/');
      final resumeKey = 'ftp:$serverId$relPath';
      return VideoItem(
        id: 'ftp_${widget.folder!.id}_${entry.path.hashCode}',
        title: entry.name,
        path: 'ftp://$serverId$relPath',
        resumeKey: resumeKey,
        duration: Duration.zero,
        sizeBytes: entry.size,
        videoCodec: info.videoCodec,
        audioCodec: info.audioCodec,
        audioChannels: info.audioChannels,
        audioLanguage: info.audioLanguage,
        resolution: info.resolution,
        fps: info.fps,
        hdrHint: info.hdrHint,
      );
    }
    if (widget.folder?.source == LibraryFolderSource.upnp) {
      final serverId = widget.folder!.networkServerId ?? '';
      final resumeKey = 'upnp:$serverId/${entry.path}';
      return VideoItem(
        id: 'upnp_${widget.folder!.id}_${entry.path.hashCode}',
        title: entry.name,
        path: 'upnp://$serverId/${entry.path}',
        resumeKey: resumeKey,
        duration: Duration.zero,
        sizeBytes: entry.size,
        videoCodec: info.videoCodec,
        audioCodec: info.audioCodec,
        audioChannels: info.audioChannels,
        audioLanguage: info.audioLanguage,
        resolution: info.resolution,
        fps: info.fps,
        hdrHint: info.hdrHint,
      );
    }
    final isContentUri = entry.path.startsWith('content://');
    return VideoItem(
      id: 'folder_${widget.folder!.id}_${entry.path.hashCode}',
      title: entry.name,
      path: isContentUri ? null : entry.path,
      uri: isContentUri ? entry.path : null,
      resumeKey: entry.resumeKey,
      duration: Duration.zero,
      sizeBytes: entry.size,
      videoCodec: info.videoCodec,
      audioCodec: info.audioCodec,
      audioChannels: info.audioChannels,
      audioLanguage: info.audioLanguage,
      resolution: info.resolution,
      fps: info.fps,
      hdrHint: info.hdrHint,
    );
  }

  /// Jellyfin folder mode: open an entry. Subfolders go into [FolderScreen]
  /// (deep navigation); playables open their own details screen. Episodes of
  /// the folder's show carry the folder's TMDB metadata (season data shows
  /// instantly); standalone movies resolve their own title.
  Future<void> _openJellyfinItem(JellyfinItem item) async {
    final server = _jellyfinServer;
    if (server == null) return;
    if (item.isFolder) {
      final subFolder = LibraryFolder(
        id: '${widget.folder!.id}_${item.id}',
        name: item.name,
        path: 'jellyfin:${item.id}',
        addedAt: widget.folder!.addedAt,
        source: LibraryFolderSource.jellyfin,
        jellyfinServerUrl: server.url,
        jellyfinItemId: item.id,
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FolderScreen(folder: subFolder),
        ),
      );
      await _loadFolderEntries();
      await _loadDetailsAndSeasons();
      return;
    }
    if (!item.isPlayable) return;
    final video = _jellyfin.videoItem(server, item);
    final meta = _service.metaFor(_identityKey, inheritArtworkFrom: _artworkFallback);
    final videoKey = TmdStore.identityKeyFor(video);
    final isEpisode = item.type == 'Episode' ||
        (item.parentIndexNumber != null && item.indexNumber != null);
    if (meta != null && isEpisode && meta.movie.kind == TmdKind.tv) {
      try {
        await _service.carryMeta(_identityKey, videoKey);
      } catch (_) {}
    } else if (meta != null) {
      // Standalone movie: drop any folder meta carried onto this key so the
      // video's details screen resolves its own title.
      final existing = _service.metaFor(videoKey);
      if (existing != null &&
          existing.movie.providerKey == meta.movie.providerKey) {
        try {
          await _service.clear(videoKey);
        } catch (_) {}
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TmdDetailsScreen(video: video),
      ),
    );
    await _loadResume();
  }

  /// Whether the screen renders the SeriesSeasonsScreen-style backdrop hero.
  /// Used for movie folders AND standalone single video files (both present as
  /// one title with rich artwork rather than a season/episode list).
  bool get _useHero =>
      _meta != null &&
      (widget.folder == null || _isMovieFolder) &&
      _meta!.movie.backdropUrl() != null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = _meta;
    final title = (meta?.movie.title.isNotEmpty ?? false)
        ? meta!.movie.title
        : (widget.folder?.name ?? widget.video!.title);
    final resume = _resumePosition;       // Media3 playhead
    final resumeMpv = _resumePositionMpv; // MPV playhead
    // Label must match the engine [_play] will actually open - otherwise a
    // Media3 default still shows the MPV playhead (or the reverse) after the
    // user switches engines in Settings.
    final playEngine = _resolveEngine();
    final bestResume =
        playEngine == PlayEngine.mpv ? resumeMpv : resume;
    final hasAnyResume = resume != null || resumeMpv != null;
    // A matched movie folder / single video renders its own pinned
    // SliverAppBar hero (the SeriesSeasonsScreen-style backdrop + title), so
    // the standard app bar is suppressed - otherwise the top of the screen
    // would carry two bars.
    final movieFolderHero = _useHero;

    return Scaffold(
      appBar: movieFolderHero
          ? null
          : AppBar(
        title: Text(title),
        actions: [
          if (widget.folder != null && (_enableSimklSync))
            IconButton(
              tooltip: 'Mark watched from SIMKL',
              icon: _syncingSimkl
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_done_outlined),
              onPressed: _syncingSimkl ? null : _syncFromSimkl,
            ),
          // Artwork actions (issue #33). Only offered when there is actually a
          // match to change art for.
          if (meta != null) _artworkMenuButton(),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _buildBody(theme, meta),
      bottomNavigationBar: widget.folder == null
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                // Always reachable: a metadata failure (or a slow lookup) must
                // never block playing the video, whatever the metadata state.
                child: hasAnyResume
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (bestResume != null) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: _qualityLongPress(_tvWrap(FilledButton.icon(
                                    onPressed: _play,
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size.fromHeight(52),
                                    ),
                                    icon: const Icon(Icons.play_arrow),
                                    label: Text(
                                      AppLocalizations.of(context).detailsResumeFrom('${_formatClock(bestResume)}$_engineSuffix'),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ))),
                                ),
                                const SizedBox(width: 12),
                                Tooltip(
                                  message: 'Watch from beginning',
                                  child: FilledButton.tonal(
                                    onPressed: () =>
                                        _play(fromBeginning: true),
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(52, 52),
                                      padding: EdgeInsets.zero,
                                    ),
                                    child: const Icon(Icons.replay),
                                  ),
                                ),
                              ],
                            ),
                          ] else ...[
                            _qualityLongPress(_tvWrap(FilledButton.icon(
                              onPressed: _play,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(52),
                              ),
                              icon: const Icon(Icons.play_arrow),
                              label: Text(AppLocalizations.of(context).detailsPlayEngine(_engineSuffix)),
                            ))),
                          ],
                          if (showMpvOption)
                            ..._mpvButton(resume: resumeMpv),
                          if (_isNetworkSource)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: OutlinedButton.icon(
                                onPressed: _downloadVideo,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  foregroundColor: Colors.white70,
                                  side: const BorderSide(color: Colors.white24),
                                ),
                                icon: const Icon(Icons.file_download_outlined, size: 18),
                                label: Text(_isDownloaded ? 'Downloaded' : 'Download to device'),
                              ),
                            ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _qualityLongPress(_tvWrap(FilledButton.icon(
                            onPressed: _play,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                            ),
                            icon: const Icon(Icons.play_arrow),
                            label: Text(AppLocalizations.of(context).detailsPlayEngine(_engineSuffix)),
                          ))),
                          if (showMpvOption) ..._mpvButton(resume: null),
                          if (_isNetworkSource)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: OutlinedButton.icon(
                                onPressed: _downloadVideo,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  foregroundColor: Colors.white70,
                                  side: const BorderSide(color: Colors.white24),
                                ),
                                icon: const Icon(Icons.file_download_outlined, size: 18),
                                label: Text(_isDownloaded ? 'Downloaded' : 'Download to device'),
                              ),
                            ),
                        ],
                      ),
              ),
            )
          : _isMovieFolder
              ? _buildFolderMovieBar()
              : null,
    );
  }

  /// Folder mode: the bottom Play/Resume bar for a movie folder - mirrors the
  /// video-mode bar but plays the folder's standalone movie file via
  /// [_playFolderMovie]. Series folders never render it (they use the
  /// episodes/seasons list, which has no bottom bar).
  Widget _buildFolderMovieBar() {
    final resume = _folderMovieResumeM3;
    final resumeMpv = _folderMovieResumeMpv;
    final playEngine = _resolveFolderEngine();
    final bestResume =
        playEngine == PlayEngine.mpv ? resumeMpv : resume;
    final hasAnyResume = resume != null || resumeMpv != null;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: hasAnyResume
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (bestResume != null)
                    Row(
                      children: [
                        Expanded(
                          child: _tvWrap(FilledButton.icon(
                            onPressed: _playFolderMovie,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                            ),
                            icon: const Icon(Icons.play_arrow),
                            label: Text(
                              AppLocalizations.of(context).detailsResumeFrom('${_formatClock(bestResume)}$_engineSuffix'),
                              overflow: TextOverflow.ellipsis,
                            ),
                          )),
                        ),
                        const SizedBox(width: 12),
                        Tooltip(
                          message: 'Watch from beginning',
                          child: FilledButton.tonal(
                            onPressed: () =>
                                _playFolderMovie(fromBeginning: true),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(52, 52),
                              padding: EdgeInsets.zero,
                            ),
                            child: const Icon(Icons.replay),
                          ),
                        ),
                      ],
                    )
                  else
                    _tvWrap(FilledButton.icon(
                      onPressed: _playFolderMovie,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                      icon: const Icon(Icons.play_arrow),
                      label: Text(AppLocalizations.of(context).detailsPlayEngine(_engineSuffix)),
                    )),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _tvWrap(FilledButton.icon(
                    onPressed: _playFolderMovie,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(AppLocalizations.of(context).detailsPlayEngine(_engineSuffix)),
                  )),
                ],
              ),
      ),
    );
  }

  static String _formatClock(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  /// "2024-03-17" → "Mar 17, 2024"; falls back to the raw value.
  static String _formatAirDate(String iso) {
    final parts = iso.split('-');
    if (parts.length != 3) return iso;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return iso;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    if (month < 1 || month > 12) return iso;
    return '${months[month - 1]} $day, $year';
  }

  /// The header banner box: full-width 16:9 in portrait; in landscape a
  /// centered 16:9 box capped small. A full-width strip in landscape would
  /// have to `cover`-crop a 16:9 artwork down to a thin zoomed band, so the
  /// image is instead shown whole, at the small height.
  Widget _buildBody(ThemeData theme, TmdMeta? meta) {
    if (meta == null) {
      if (widget.folder != null) return _buildFolderWithoutMatch(theme);
      return _buildNoMatch(theme);
    }
    final movie = meta.movie;
    final details = _details;
    final colorScheme = theme.colorScheme;
    final effectiveSeason = _resolvedCurrentSeason(meta);
    final singleEpisode = _parsed.isEpisode && widget.folder == null
        ? meta.seasons[effectiveSeason]?.episode(_parsed.episode)
        : null;
    // Movie folder: the standalone movie file to show Play/file-info/subtitle
    // affordances for. The folder's entries list itself is hidden for movie
    // folders - they present as a single movie (SeriesSeasonsScreen-style
    // hero), not a season/episode listing. The entry can still be null on the
    // first frames (TMDB match cached, SMB listing in flight) - rebuild clean.
    final folderMovie = widget.folder != null && _isMovieFolder && _folderMovieEntry != null
        ? _toVideoItem(_folderMovieEntry!)
        : null;
    final infoVideo = widget.video ?? folderMovie;

    // Prefer season poster when a specific season is resolved, else series poster
    // - but never over a poster the user actually chose.
    //
    // `withArtwork` patches the movie's and the details' poster, not
    // `seasons[]`, so preferring the season poster here meant a pick made from
    // the ⋮ menu updated the home card and left this header on the season's
    // artwork. An explicit pick has to win; the per-season rows further down keep
    // showing their own posters either way.
    final posterOverridden = ArtworkOverrideStore.isOverridden(
          _identityKey,
          ArtworkKind.poster,
        ) ||
        _artworkFallback.any(
          (k) => ArtworkOverrideStore.isOverridden(k, ArtworkKind.poster),
        );
    final headerPosterUrl = detailsHeaderPosterUrl(
      meta,
      effectiveSeason: effectiveSeason,
      posterOverridden: posterOverridden,
      // Only a season PAGE leads with the season's artwork. An episode infers
      // its season from the filename, so preferring it here made the header
      // switch to the season poster a few seconds in - once season data landed -
      // and stop matching the card it was opened from, which shows the show
      // poster.
      preferSeasonPoster: widget.folder != null,
    );
    // When a specific season folder is open, always show the series title
    // as the main title and the season name as a subtitle below it.
    final seasonName = effectiveSeason > 0
        ? meta.seasons[effectiveSeason]?.name
        : null;
    final displayTitle = movie.title;
    final seasonOverview = effectiveSeason > 0
        ? (meta.seasons[effectiveSeason]?.overview.isNotEmpty ?? false)
            ? meta.seasons[effectiveSeason]!.overview
            : null
        : null;
    final episodeAirDate = singleEpisode?.airDate;
    final episodeOverview =
        (singleEpisode?.overview.isNotEmpty ?? false) ? singleEpisode!.overview : null;
    // Episode, then season, then the show's own synopsis.
    //
    // This used to stop at the season, on the theory that a season folder with
    // no season overview ("Strike the Blood Final") should render blank rather
    // than another show's text. But a folder that IS a different series entry
    // (like that one) resolves to its OWN meta, so the fallback shows its own
    // synopsis - not a mismatched one - and TheTVDB simply does not provide a
    // season overview at all, which left every TheTVDB season folder blank
    // (issue #33).
    // "Hide spoilers" (competitor-gap #10): an unwatched EPISODE's overview
    // and stills are withheld, because a synopsis names the ending. Season
    // and show overviews stay - they are not episode spoilers - and a
    // watched/unknown-state file keeps its text.
    final episodeSpoiled = singleEpisode != null &&
        HideSpoilersStore.instance.spoils(
            watched: _watchedKeys.contains(_watchedKeyForSingleEpisode));
    final displayOverview = episodeSpoiled
        ? null
        : effectiveSeason > 0
            ? (episodeOverview ??
                firstNonEmptyOverview([seasonOverview, meta.overviewText()]))
            : meta.overviewText(episodeOverview: episodeOverview);
    // Build episode label using effectiveSeason instead of parsed season (which
    // may be 0 for anime [01] bracket numbering).
    final effectiveEpisodeLabel = _parsed.isEpisode
        ? 'S${effectiveSeason.toString().padLeft(2, '0')}E${_parsed.episode.toString().padLeft(2, '0')}'
        : '';

    return CustomScrollView(
      controller: _scrollController,
      slivers: [
        // SeriesSeasonsScreen-style hero: pinned backdrop + title at the very
        // top of the screen for movie folders and standalone single videos
        // (the title presents as one rich item, not a file list).
        if (_useHero)
          SliverAppBar(
            pinned: true,
            expandedHeight: backdropExpandedHeight(context),
            title: AnimatedOpacity(
              opacity: _heroCollapsed ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: Text(movie.title),
            ),
            flexibleSpace: CollapsingBackdrop(
              backdrop: movie.backdropUrl(),
              collapsed: _heroCollapsed,
            ),
            // The hero branch renders `appBar: null` and supplies its own
            // SliverAppBar, so the ⋮ has to be declared here too - putting it
            // only in the plain AppBar left it invisible for exactly the
            // movie/series pages it was meant for.
            actions: [if (_meta != null) _artworkMenuButton()],
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: headerPosterUrl != null
                          ? CachedImage(
                              headerPosterUrl,
                              width: 104,
                              height: 156,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  _posterFallback(colorScheme),
                            )
                          : _posterFallback(colorScheme),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_parsed.isEpisode && singleEpisode != null) ...[
                            Text(
                              movie.title,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colorScheme.primaryContainer,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    effectiveEpisodeLabel,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color:
                                          colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    singleEpisode.nameLabel,
                                    style:
                                        theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            if (_meta?.seasons[effectiveSeason]?.name
                                    .isNotEmpty ??
                                false)
                              Text(
                                _meta!.seasons[effectiveSeason]!.name,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ] else ...[
                            if (displayTitle.isNotEmpty)
                              Text(
                                displayTitle,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (seasonName != null &&
                                  seasonName.isNotEmpty &&
                                  seasonName != movie.title)
                                Text(
                                  seasonName,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              if (movie.year != null)
                              Text(
                                '${movie.year}',
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            const SizedBox(height: 4),
                            _RatingBadge(
                              rating: singleEpisode != null && singleEpisode.voteAverage > 0
                                  ? singleEpisode.voteAverage
                                  : movie.voteAverage,
                            ),
                          ],
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                             children: [
                               if (singleEpisode?.runtimeMinutes != null)

                                _FactChip(
                                  icon: Icons.schedule,
                                  label:
                                      '${singleEpisode!.runtimeMinutes} min',
                                ),
                              if (episodeAirDate != null)
                                _FactChip(
                                  icon: Icons.calendar_today,
                                  label: _formatAirDate(episodeAirDate),
                                ),
                              if (widget.folder == null &&
                                  singleEpisode == null &&
                                  details?.runtimeMinutes != null)
                                _FactChip(
                                  icon: Icons.schedule,
                                  label:
                                      '${details!.runtimeMinutes} min',
                                ),
                              if (details?.genres != null)
                                for (final genre in details!.genres)
                                  _FactChip(label: genre),
                             ],
                           ),
                           if (movie.provider == MetadataProvider.theTvdb)
                             Align(
                               alignment: Alignment.centerLeft,
                               child: const TheTvdbInfoButton(),
                             ),
                           const SizedBox(height: 10),
                           Text(

                            details?.tagline ?? '',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontStyle: FontStyle.italic,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  singleEpisode != null ? 'Episode overview' : AppLocalizations.of(context).detailsOverview,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                if (displayOverview == null)
                  Text(
                    'Hidden until you watch this episode.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      height: 1.5,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  )
                else ...[
                  Text(
                    displayOverview,
                    maxLines: _overviewExpanded ? null : 4,
                    overflow: _overviewExpanded
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                  ),
                  if (displayOverview.length > 200)
                    GestureDetector(
                      onTap: () => setState(
                          () => _overviewExpanded = !_overviewExpanded),
                      child: Text(
                        _overviewExpanded ? 'Less' : 'More',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],

                // ── Fix match / Remove info (right below overview) ──
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: _fixMatch,
                      child: Text(AppLocalizations.of(context).detailsFixMatch),
                    ),
                    TextButton(
                      onPressed: _removeInfo,
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                      ),
                      child: Text(AppLocalizations.of(context).detailsRemoveInfo),
                    ),
                  ],
                ),

                // ── Cast row ──
                if (details != null && details.cast.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  _CastRow(cast: details.cast),
                ],
                // Per-episode guest stars (when viewing a single episode)
                if (singleEpisode != null &&
                    (singleEpisode.cast.isNotEmpty ||
                        singleEpisode.guestStars.isNotEmpty)) ...[
                  const SizedBox(height: 20),
                  _CastRow(
                    cast: singleEpisode.guestStars.isNotEmpty
                        ? singleEpisode.guestStars
                        : singleEpisode.cast,
                    title: singleEpisode.guestStars.isNotEmpty
                        ? 'Guest stars'
                        : AppLocalizations.of(context).detailsEpisodeCast,
                  ),
                ],

                // ── Stills gallery (right below cast) ──
                // A matched movie (incl. movie folders) shows the TMDB
                // backdrops as a 16:9 stills row; a single episode shows its
                // own stills gallery.
                if ((singleEpisode == null &&
                        details != null &&
                        details.stills.isNotEmpty) ||
                    (singleEpisode != null &&
                        singleEpisode.stills.isNotEmpty &&
                        !episodeSpoiled)) ...[
                  const SizedBox(height: 20),
                  _StillsGallery(
                    stills: singleEpisode != null
                        ? singleEpisode.stillUrls()
                        : details!.stillUrls(),
                  ),
                ],

                // ── Trailers card ──
                if (details != null && details.trailers.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  _TrailersCard(trailers: details.trailers),
                ],

                // ── Extras card (competitor-gap #9): TMDB "Behind the
                // Scenes" / "Featurette" / "Clip" / "Bloopers" videos ──
                if (details != null && details.extras.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  _ExtrasCard(extras: details.extras),
                ],

                // ── File info card ──
                if (infoVideo != null) ...[
                  const SizedBox(height: 20),
                  _FileInfoCard(
                      video: infoVideo, probe: _probe, probing: _probing),
                ],

                // ── Subtitles card ──
                if (infoVideo != null) ...[
                  const SizedBox(height: 16),
                  _SubtitlesCard(video: infoVideo),
                ],

                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
        if (widget.folder != null && !_isMovieFolder) ..._entriesSlivers(theme),
      ],
    );
  }

  /// The folder's file list as slivers (episode files labelled with their TMDB
  /// episode name when the season data is loaded). Episodes are grouped by
  /// season with a collapsible header per season showing a progress ring.
  List<Widget> _entriesSlivers(ThemeData theme) {
    if (widget.folder!.isJellyfin) return _jellyfinEntriesSlivers(theme);
    final colorScheme = theme.colorScheme;
    if (_entries.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Text(
                  'Episodes',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _folderError ?? 'No videos or folders here',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.error,
              ),
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ];
    }
    final folders = _entries.where((e) => e.isDirectory).toList();
    final videos = _entries.where((e) => !e.isDirectory).toList();
    // Recognize both SxxExx and E01/EP01 patterns as episodes.
    final episodes = videos
        .where((e) =>
            !isExtrasFileName(e.name) &&
            (ParsedFileName.parse(e.name).isEpisode ||
                _epPattern.hasMatch(e.name)))
        .toList();
    final movies = videos
        .where((e) =>
            !isExtrasFileName(e.name) &&
            !ParsedFileName.parse(e.name).isEpisode &&
            !_epPattern.hasMatch(e.name))
        .toList();
    // Local extras (`-deleted`, `-featurette`, ...) are pulled out
    // of BOTH lists into their own playable section below (competitor-gap #9):
    // an extra named `Show.S01E01-deleted.mkv` must not duplicate the real
    // episode's row, and a folder shows one movie card plus its extras.
    final extras = videos.where((e) => isExtrasFileName(e.name)).toList();
    final seasonGroups = sg.groupBySeason<FileEntry>(
      episodes,
      (e) {
        final parsed = ParsedFileName.parse(e.name);
        return _resolvedSeason(parsed, _meta);
      },
      (e) => ParsedFileName.parse(e.name).episode,
    );
    final sortedSeasons = seasonGroups.keys.toList()..sort();

    Widget entryTile(FileEntry e) => _FolderEntryTile(
          entry: e,
          episode: _episodeFor(e),
          tmdbMeta: _service.metaFor(
            TmdStore.identityKeyFor(_toVideoItem(e)),
          ),
          resumeProgress: _resumeProgressForFile(e),
          folderSeason: _resolvedSeason(
            ParsedFileName.parse(e.name),
            _meta,
          ),
          watched: _watchedKeys.contains(_watchedKeyForFile(e)),
          onToggleWatched: e.isDirectory ? null : () => _toggleWatched(e),
          // Every row gets its own key: the user wants a per-episode backdrop,
          // falling back to the show's default when one is not set.
          artworkKey: TmdStore.identityKeyFor(_toVideoItem(e)),
          onTap: () => _openFolderEntry(e),
          onLongPress: FileBrowserService.canDelete(e)
              ? () => _confirmDeleteFile(e)
              : null,
        );

    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              Text(
                'Episodes',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                _fileCountLabel(),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      if (folders.isNotEmpty) ...[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          sliver: SliverToBoxAdapter(
            child: Text(
              'Seasons',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              childAspectRatio: 0.58,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final entry = folders[index];
                return _SeasonFolderCard(
                  entry: entry,
                  seasonNumber: _seasonNumberFromFolder(entry.name),
                  seasonPosterUrl: _seasonPosterUrlForFolder(entry),
                  seasonName: _seasonNameForFolder(entry),
                  onTap: () => _openFolderEntry(entry),
                );
              },
              childCount: folders.length,
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
      ],
      for (final s in sortedSeasons)
        SliverToBoxAdapter(
          child: _SeasonExpansion<FileEntry>(
            season: s,
            entries: seasonGroups[s]!,
            watchedKeys: _watchedKeys,
            keyOf: _watchedKeyForFile,
            expanded: _expandedSeasons.isEmpty || _expandedSeasons.contains(s),
            onExpansionChanged: (expanded) {
              setState(() {
                if (expanded) {
                  _expandedSeasons.add(s);
                } else {
                  _expandedSeasons.remove(s);
                }
              });
            },
            tileBuilder: entryTile,
            seasonName: _meta?.seasons[s]?.name,
          ),
        ),
      if (movies.isNotEmpty)
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => entryTile(movies[index]),
            childCount: movies.length,
          ),
        ),
      // Local extras (`-deleted`, `-featurette`, ...) - the naming
      // convention. Same play path as any other file, labelled by kind.
      if (extras.isNotEmpty) ...[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          sliver: SliverToBoxAdapter(
            child: Text(
              'Extras',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final entry = extras[index];
              final parsed = parseExtrasName(entry.name)!;
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: const Icon(Icons.movie_creation_outlined,
                    color: Colors.amber),
                title: Text(
                  parsed.baseName.isEmpty
                      ? entry.name
                      : parsed.baseName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(parsed.label),
                trailing: const Icon(Icons.play_arrow, size: 18),
                onTap: () => _openFolderEntry(entry),
              );
            },
            childCount: extras.length,
          ),
        ),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ];
  }

  /// The Jellyfin folder's item list as slivers (playables labelled with their
  /// Jellyfin season number + TMDB episode name when matched).
  List<Widget> _jellyfinEntriesSlivers(ThemeData theme) {
    final colorScheme = theme.colorScheme;
    if (_jellyfinEntries.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Text(
                  'Episodes',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _folderError ?? 'No videos or folders here',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.error,
              ),
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ];
    }
    final folders = _jellyfinEntries.where((i) => i.isFolder).toList();
    final playables = _jellyfinEntries.where((i) => i.isPlayable).toList();
    final episodes = playables
        .where((i) => i.parentIndexNumber != null && i.indexNumber != null)
        .toList();
    final movies = playables
        .where((i) => i.parentIndexNumber == null || i.indexNumber == null)
        .toList();
    final seasonGroups = sg.groupBySeason<JellyfinItem>(
      episodes,
      (e) => e.parentIndexNumber ?? 0,
      (e) => e.indexNumber ?? 0,
    );
    final sortedSeasons = seasonGroups.keys.toList()..sort();

    Widget itemTile(JellyfinItem item) {
      final server = _jellyfinServer;
      return _JellyfinEntryTile(
        item: item,
        episode: _episodeForItem(item),
        tmdbMeta: item.isFolder || server == null
            ? null
            : _service.metaFor(
                TmdStore.identityKeyFor(_jellyfin.videoItem(server, item)),
              ),
        resumeProgress: _resumeProgressForJellyfin(item),
        watched: _watchedKeys.contains(_watchedKeyForJellyfin(item)),
        onToggleWatched:
            item.isFolder ? null : () => _toggleWatched(item),
        onTap: () => _openJellyfinItem(item),
      );
    }

    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              Text(
                'Episodes',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                _jellyfinFileCountLabel(),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      if (folders.isNotEmpty) ...[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          sliver: SliverToBoxAdapter(
            child: Text(
              'Seasons',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              childAspectRatio: 0.58,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final item = folders[index];
                final s = item.parentIndexNumber;
                return _SeasonFolderCard(
                  entry: FileEntry(
                    name: item.name,
                    path: '',
                    isDirectory: true,
                    size: 0,
                  ),
                  seasonNumber: s,
                  seasonPosterUrl: (s != null && _meta != null)
                      ? _meta!.seasons[s]?.posterUrl(width: 300)
                      : null,
                  seasonName: (s != null && _meta?.seasons[s]?.name != null)
                      ? _meta!.seasons[s]!.name
                      : item.name,
                  onTap: () => _openJellyfinItem(item),
                );
              },
              childCount: folders.length,
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
      ],
      for (final s in sortedSeasons)
        SliverToBoxAdapter(
          child: _SeasonExpansion<JellyfinItem>(
            season: s,
            entries: seasonGroups[s]!,
            watchedKeys: _watchedKeys,
            keyOf: _watchedKeyForJellyfin,
            expanded: _expandedSeasons.isEmpty || _expandedSeasons.contains(s),
            onExpansionChanged: (expanded) {
              setState(() {
                if (expanded) {
                  _expandedSeasons.add(s);
                } else {
                  _expandedSeasons.remove(s);
                }
              });
            },
            tileBuilder: itemTile,
            seasonName: _meta?.seasons[s]?.name,
          ),
        ),
      if (movies.isNotEmpty)
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => itemTile(movies[index]),
            childCount: movies.length,
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ];
  }

  String _jellyfinFileCountLabel() {
    final files = _jellyfinEntries.where((i) => i.isPlayable).length;
    return files == 1 ? '1 file' : '$files files';
  }

  String _fileCountLabel() {
    final files = _entries.where((e) => !e.isDirectory).length;
    return files == 1 ? '1 file' : '$files files';
  }

  /// Folder mode without a TMDB match: still show the files so playback is
  /// never blocked, with a "Find on TMDB" escape hatch. Jellyfin folders show
  /// the series' server-side info (backdrop/poster/title/year/rating/genres/
  /// overview) instead of a bare title row.
  Widget _buildFolderWithoutMatch(ThemeData theme) {
    final colorScheme = theme.colorScheme;
    final info = _jellyfinInfo;
    return CustomScrollView(
      slivers: [
        if (info != null && info.name.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: info.imageUrl != null
                            ? CachedImage(
                                info.imageUrl!,
                                width: 104,
                                height: 156,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    _posterFallback(colorScheme),
                              )
                            : _posterFallback(colorScheme),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              info.name,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (info.year != null)
                              Text(
                                '${info.year}',
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            const SizedBox(height: 4),
                            _RatingBadge(rating: info.communityRating),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                if (info.kindLabel.isNotEmpty)
                                  _FactChip(label: info.kindLabel),
                                if (info.durationLabel.isNotEmpty)
                                  _FactChip(
                                    icon: Icons.schedule,
                                    label: info.durationLabel,
                                  ),
                                for (final genre in info.genres)
                                  _FactChip(label: genre),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (info.overview.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Overview',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      info.overview,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                    ),
                  ],
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      const Spacer(),
                      TextButton(
                        onPressed: _fixMatch,
                        child: Text(AppLocalizations.of(context).detailsFindOnTmdb),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ] else
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '"${widget.folder!.name}"',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _fixMatch,
                    child: const Text('Find on TMDB'),
                  ),
                ],
              ),
            ),
          ),
        if (!_isMovieFolder)
          ..._entriesSlivers(theme)
        else
          ..._folderMovieCardsSliver(theme),
      ],
    );
  }

  /// Movie folder with no TMDB match: a card with the movie file's probed
  /// info plus the subtitles card, sitting above the bottom Play bar. The
  /// folder's entries list stays hidden (a movie folder presents as a single
  /// movie, not a file listing).
  List<Widget> _folderMovieCardsSliver(ThemeData theme) {
    final video = _folderMovieVideo;
    if (video == null) return const [];
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _FileInfoCard(video: video, probe: _probe, probing: _probing),
              const SizedBox(height: 16),
              _SubtitlesCard(video: video),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _buildNoMatch(ThemeData theme) {
    final colorScheme = theme.colorScheme;
    final fileName = widget.video?.title ?? widget.folder?.name ?? '';
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Icon(
            Icons.movie_filter_outlined,
            size: 64,
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 16),
          Text(
            fileName,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'No metadata loaded',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _fixMatch,
            icon: const Icon(Icons.info_outline),
            label: Text(AppLocalizations.of(context).detailsGetInfo),
          ),
            if (widget.video != null) ...[
              const SizedBox(height: 24),
              _FileInfoCard(video: widget.video!, probe: _probe, probing: _probing),
              const SizedBox(height: 12),
              _SubtitlesCard(video: widget.video!),
            ],
        ],
      ),
    );
  }

  Widget _posterFallback(ColorScheme colorScheme) {
    return Container(
      width: 104,
      height: 156,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(Icons.movie, color: colorScheme.onSurfaceVariant),
    );
  }


}

class _RatingBadge extends StatelessWidget {
  const _RatingBadge({required this.rating});

  final double rating;

  @override
  Widget build(BuildContext context) {
    if (rating <= 0) return const SizedBox.shrink();
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.star, size: 14, color: Colors.amber),
          const SizedBox(width: 4),
          Text(
            rating.toStringAsFixed(1),
            style: TextStyle(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}

class _FactChip extends StatelessWidget {
  const _FactChip({this.icon, required this.label});

  final IconData? icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// File info card - shows every technical detail of the file. Wired for
/// **all** sources (local,
/// SMB/WebDAV/FTP/UPnP/Jellyfin): name, location (smb:// / file:// /
/// https://), duration, size, video codec · resolution · fps · HDR, and
/// audio codec · channels · language.
///
/// When [probe] is available (native MediaExtractor probe of the file
/// header), its values override the filename-derived ones - exactly how
/// The container is probed instead of parsing the filename.
class _FileInfoCard extends StatelessWidget {
  const _FileInfoCard({required this.video, this.probe, this.probing = false});
  final VideoItem video;
  final MediaProbeResult? probe;
  final bool probing;

  String _displayLocation(VideoItem v) {
    // Prefer the human-readable path (local absolute or smb:// share/path).
    // For SMB bookmarks the playable uri is a temp http://127.0.0.1 loopback -
    // never show that; derive from resumeKey instead.
    final p = v.path ?? '';
    final u = v.uri ?? '';
    final k = v.resumeKey ?? '';
    // Filter out temp loopback URLs
    bool isLoopback(String s) => s.contains('127.0.0.1') || s.contains('localhost');
    // Decode URL-encoded content:// URIs to show clean paths
    String decodeContentUri(String uri) {
      if (!uri.startsWith('content://')) return uri;
      // Extract the document ID and decode it (e.g. primary%3AMovies%2Ffile.mkv → primary:Movies/file.mkv)
      try {
        final docId = Uri.decodeComponent(uri.split('/document/').lastOrNull ?? '');
        // Map Android storage IDs to real paths
        if (docId.startsWith('primary:')) {
          return '/storage/emulated/0/${docId.substring(8)}';
        }
        if (docId.startsWith('secondary:')) {
          return '/storage/sdcard1/${docId.substring(9)}';
        }
        // Other providers: show the decoded ID
        return docId;
      } catch (_) {
        return uri;
      }
    }
    if (p.isNotEmpty && !isLoopback(p)) {
      return p.startsWith('content://') ? decodeContentUri(p) : p;
    }
    if (u.isNotEmpty && !isLoopback(u)) {
      return u.startsWith('content://') ? decodeContentUri(u) : u;
    }
    // Fallback to resumeKey formatting (stable, shows share/path for network)
    if (k.startsWith('smb:') || k.startsWith('smb_')) {
      final rest = k.replaceFirst(RegExp(r'^smb[:_]'), '');
      // rest is like "serverId/share/path" or "share/path" - show share/path
      final parts = rest.split('/');
      if (parts.length >= 2) {
        // drop serverId if it looks like uuid/server host
        final share = parts[1];
        final filePath = parts.skip(2).join('/');
        return filePath.isEmpty ? 'smb://$share' : 'smb://$share/$filePath';
      }
      return 'smb://$rest';
    }
    if (k.startsWith('webdav_')) return k.replaceFirst('webdav_', 'webdav://');
    if (k.startsWith('ftp_')) return k.replaceFirst('ftp_', 'ftp://');
    if (k.startsWith('folderbookmark:')) return k;
    if (p.isNotEmpty) return p;
    if (u.isNotEmpty) return u;
    return k;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hdrFormat = video.hdrFormat;
    // Prefer probed values (real container) over filename-derived ones
    final videoCodec = (probe?.videoMime != null ? formatVideoCodec(probe!.videoMime) : null) ?? video.videoCodecLabel;
    final audioCodecRaw = probe?.audioMime ?? video.audioCodec;
    final audioCodec = audioCodecRaw;
    final audioChannels = probe?.audioChannels != null ? '${probe!.audioChannels} ch' : video.audioChannels;
    final audioLanguage = probe?.audioLanguage ?? video.audioLanguage;
    final resolution = probe?.resolutionLabel ?? video.resolution;
    final fps = probe?.fps ?? video.fps;
    // Duration from probe beats the zero before playback
    final duration = (probe?.durationMs != null && probe!.durationMs! > 0) ? Duration(milliseconds: probe!.durationMs!) : video.duration;
    final sizeBytes = video.sizeBytes;
    final location = _displayLocation(video);

    // Build info rows
    final rows = <Widget>[];

    // HDR format badge
    if (hdrFormat != HdrFormat.sdr) {
      rows.add(_HdrBadge(format: hdrFormat));
      rows.add(const SizedBox(height: 8));
    }

    // File name - always show (the file-info header)
    rows.add(_InfoRow(icon: Icons.description_outlined, label: video.title));

    // Location - the full SMB / file path under the file info.
    // All sources wire the same card: local absolute, smb://share/…, https://
    // webdav, ftp://, content://, jellyfin server path via resumeKey fallback.
    if (location.isNotEmpty) {
      rows.add(_InfoRow(icon: Icons.folder_open, label: location));
    }

    // Duration (when known - via probe for local/http, else after playback)
    if (duration > Duration.zero) {
      final label = Duration(milliseconds: duration.inMilliseconds).inHours > 0
          ? '${duration.inHours}:${(duration.inMinutes % 60).toString().padLeft(2, '0')}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}'
          : '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';
      rows.add(_InfoRow(icon: Icons.schedule, label: label));
    }

    // File size
    if (sizeBytes != null && sizeBytes > 0) {
      rows.add(_InfoRow(
        icon: Icons.storage,
        label: _formatFileSize(sizeBytes),
      ));
    }

    // Video: codec · resolution · fps · HDR already as badge, but also as text
    final videoParts = <String>[];
    if (videoCodec != null && videoCodec.isNotEmpty) videoParts.add(videoCodec);
    if (resolution != null && resolution.isNotEmpty) videoParts.add(resolution);
    if (fps != null && fps > 0) videoParts.add('$fps fps');
    final videoInfo = videoParts.join('  ·  ');
    if (videoInfo.isNotEmpty) {
      rows.add(_InfoRow(icon: Icons.videocam, label: videoInfo));
    }

    // Audio: codec · channels · language (each track is listed; we show the
    // primary filename-derived track for all shares - local/SMB/WebDAV/FTP/UPnP).
    if (audioCodec != null && audioCodec.isNotEmpty) {
      final formatted = formatAudioCodec(audioCodec);
      final parts = <String>[formatted];
      if (audioChannels != null && audioChannels.isNotEmpty) {
        parts.add(audioChannels);
      }
      if (audioLanguage != null && audioLanguage.isNotEmpty) {
        parts.add(audioLanguage);
      }
      rows.add(_InfoRow(icon: Icons.audiotrack, label: parts.join('  ·  ')));
    } else if (audioLanguage != null && audioLanguage.isNotEmpty) {
      rows.add(_InfoRow(icon: Icons.audiotrack, label: audioLanguage));
    } else if (audioChannels != null && audioChannels.isNotEmpty) {
      rows.add(_InfoRow(icon: Icons.audiotrack, label: audioChannels));
    }

    if (rows.isEmpty && !probing) return const SizedBox.shrink();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'File info',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            ...rows,
            if (probing && probe == null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    AppLocalizations.of(context).detailsProbingFile,
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

/// HDR format badge with color coding.
class _HdrBadge extends StatelessWidget {
  const _HdrBadge({required this.format});
  final HdrFormat format;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (color, icon) = switch (format) {
      HdrFormat.dolbyVision => (
          const Color(0xFF6B2FA0),
          Icons.movie,
        ),
      HdrFormat.hdr10plus => (
          const Color(0xFFE6A817),
          Icons.brightness_high,
        ),
      HdrFormat.hdr10 => (
          const Color(0xFFE6A817),
          Icons.brightness_high,
        ),
      HdrFormat.hlg => (
          const Color(0xFF4CAF50),
          Icons.wb_sunny,
        ),
      HdrFormat.sdr => (
          theme.colorScheme.surfaceContainerHighest,
          Icons.tv,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            format.label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Subtitles card with OpenSubtitles search button.
class _SubtitlesCard extends StatelessWidget {
  const _SubtitlesCard({required this.video});
  final VideoItem video;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Subtitles',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.subtitles),
              title: const Text('Search subtitles online'),
              subtitle: Text(AppLocalizations.of(context).opensubtitlesSearch),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final gate = checkGate(
                  gateEnabled: true,
                  advanced: Entitlements.instance.isEntitled,
                  paywallActive: Entitlements.instance.effectivePaywallEnabled,
                );
                if (gate == GateResult.paywallNeeded) {
                  await showPaywall(context);
                  return;
                }
                _openSubtitleSearch(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _openSubtitleSearch(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => OpensubtitlesSheet(
        initialQuery: video.title,
        filePath: video.path,
        resumeKey: video.resumeKey,
      ),
    );
  }
}

/// Opens a TMDB video (trailer or extra) in the external browser.
Future<void> launchTmdVideo(BuildContext context, TmdTrailer video) async {
  final url = video.watchUrl ?? video.youtubeUrl;
  if (url == null) return;
  final uri = Uri.parse(url);
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// Trailers card - YouTube links.
class _TrailersCard extends StatelessWidget {
  const _TrailersCard({required this.trailers});
  final List<TmdTrailer> trailers;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Trailers',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            for (final trailer in trailers)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.play_circle_outline, color: Colors.red),
                title: Text(trailer.name),
                subtitle: Text(AppLocalizations.of(context).badgeTranscoding),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => launchTmdVideo(context, trailer),
              ),
          ],
        ),
      ),
    );
  }
}

/// Extras card (competitor-gap #9): TMDB "Behind the Scenes" / "Featurette" /
/// "Clip" / "Bloopers" videos, each labelled with its TMDB type. Opens the
/// YouTube/Vimeo link in the external browser, like the trailers card.
class _ExtrasCard extends StatelessWidget {
  const _ExtrasCard({required this.extras});
  final List<TmdTrailer> extras;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Extras',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            for (final extra in extras)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.movie_creation_outlined,
                    color: Colors.amber),
                title: Text(extra.name),
                subtitle: Text(extra.type),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => launchTmdVideo(context, extra),
              ),
          ],
        ),
      ),
    );
  }
}

/// Horizontal scrollable cast row showing actor photos, names,
/// and character names.
class _CastRow extends StatelessWidget {
  const _CastRow({required this.cast, this.title = 'Cast'});
  final List<TmdCastMember> cast;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 130,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: cast.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final member = cast[index];
              return SizedBox(
                width: 80,
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(40),
                      child: member.profileUrl() != null
                          ? CachedImage(
                              member.profileUrl()!,
                              width: 72,
                              height: 72,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => _avatarFallback(
                                  theme.colorScheme, member.name),
                            )
                          : _avatarFallback(theme.colorScheme, member.name),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      member.name,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                    if (member.character != null &&
                        member.character!.isNotEmpty)
                      Text(
                        member.character!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 10,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  static Widget _avatarFallback(ColorScheme colorScheme, String name) {
    final initial =
        name.isNotEmpty ? name[0].toUpperCase() : '?';
    return Container(
      width: 72,
      height: 72,
      color: colorScheme.surfaceContainerHighest,
      child: Center(
        child: Text(
          initial,
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Horizontal scrollable stills gallery for episode detail views.
class _StillsGallery extends StatelessWidget {
  const _StillsGallery({required this.stills});
  final List<String> stills;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Stills',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 120,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: stills.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              return ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: CachedImage(
                  stills[index],
                  height: 120,
                  width: 213, // 16:9 aspect
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    height: 120,
                    width: 213,
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: Icon(
                      Icons.broken_image,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Single info row for the file info card.
class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

/// Collapsible season section with a progress ring header.
class _SeasonExpansion<T> extends StatelessWidget {
  const _SeasonExpansion({
    required this.season,
    required this.entries,
    required this.watchedKeys,
    required this.keyOf,
    required this.expanded,
    required this.onExpansionChanged,
    required this.tileBuilder,
    this.seasonName,
  });

  final int season;
  final List<T> entries;
  final Set<String> watchedKeys;
  final String? Function(T) keyOf;
  final bool expanded;
  final ValueChanged<bool> onExpansionChanged;
  final Widget Function(T) tileBuilder;

  /// Full season name from TMDB (e.g. "Season 2: The One Where...").
  final String? seasonName;

  @override
  Widget build(BuildContext context) {
    final watched = sg.watchedCount(entries, watchedKeys, keyOf);
    final total = entries.length;
    final colorScheme = Theme.of(context).colorScheme;
    // Show "Season 2: The One Where..." when a name is available,
    // falling back to the generic "Season 2" header.
    final genericLabel = sg.seasonHeader(season);
    final headerLabel = (seasonName != null &&
            seasonName!.isNotEmpty &&
            seasonName != genericLabel)
        ? '$genericLabel · $seasonName'
        : genericLabel;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        initiallyExpanded: expanded,
        onExpansionChanged: onExpansionChanged,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        childrenPadding: EdgeInsets.zero,
        title: Row(
          children: [
            Flexible(
              child: Text(
                headerLabel,
                style: TextStyle(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 10),
            SeasonProgressRing(watched: watched, total: total, size: 28, strokeWidth: 2.5),
            const SizedBox(width: 6),
            Text(
              sg.watchedBadge(watched, total),
              style: TextStyle(
                color: colorScheme.onSurfaceVariant,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        children: [for (final e in entries) tileBuilder(e)],
      ),
    );
  }
}

/// A folder file/subfolder tile for the details screen's episode list.
class _FolderEntryTile extends StatelessWidget {
  const _FolderEntryTile({
    required this.entry,
    required this.episode,
    required this.tmdbMeta,
    required this.onTap,
    this.resumeProgress,
    this.folderSeason,
    this.watched = false,
    this.onToggleWatched,
    this.artworkKey,
    this.onLongPress,
  });

  final FileEntry entry;
  final TmdEpisode? episode;
  final TmdMeta? tmdbMeta;
  final VoidCallback onTap;

  /// Destructive secondary action (delete). Never the primary tap.
  final VoidCallback? onLongPress;
  final double? resumeProgress;
  final int? folderSeason;
  final bool watched;
  final VoidCallback? onToggleWatched;
  /// Identity key of THIS entry, so its artwork can be overridden separately
  /// from its parent folder (issue #33). Null hides the per-row action.
  final String? artworkKey;

  static String _sizeLabel(int bytes) {
    if (bytes <= 0) return '';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    if (entry.isDirectory) {
      return TvTile(
        leading: Icon(Icons.folder, color: colorScheme.primary),
        title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
        onLongPress: onLongPress,
      );
    }

    final parsed = ParsedFileName.parse(entry.name);
    final effectiveSeason = parsed.seasonWithFallback(folderSeason);
    final effectiveLabel = parsed.isEpisode
        ? 'S${effectiveSeason.toString().padLeft(2, '0')}E${parsed.episode.toString().padLeft(2, '0')}'
        : '';

    // Prefer per-episode still thumbnail over series poster.
    final stillUrl = episode?.stillUrl();
    final posterUrl = stillUrl ?? posterUrlOf(tmdbMeta);

    // The RAW filename (e.g. House.S02E05.1080p...mkv) shown subdued on its
    // own line - the title row leads with the SxxEyy badge + episode name so
    // the list reads cleanly instead of shouting the full filename.
    // Per-child artwork action (issue #33). Previously the parent folder's
    // picker was the only entry point, so a folder and its season sub-folders
    // could not be given different artwork; each row now carries its own key.
    final artworkButton = artworkKey == null
        ? null
        : IconButton(
            tooltip: AppLocalizations.of(context).detailsChangeArtwork,
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.image_outlined),
            onPressed: () => showArtworkMenuForKey(context, artworkKey!),
          );

    final filenameWidget = Text(
      entry.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
    );

    final titleWidget = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (episode != null && episode!.name.isNotEmpty) ...[
          if (parsed.isEpisode) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                effectiveLabel,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onPrimaryContainer,
                    ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              episode!.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
        ] else
          Expanded(
            child: Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
        if (episode != null && episode!.voteAverage > 0) ...[
          const SizedBox(width: 6),
          const Icon(Icons.star, size: 13, color: Colors.amber),
          const SizedBox(width: 2),
          Text(
            episode!.voteAverage.toStringAsFixed(1),
            style: TextStyle(
              fontSize: 11,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );

    final subtitleWidget = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        filenameWidget,
        if (_sizeLabel(entry.size).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              _sizeLabel(entry.size),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
        if (resumeProgress != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(1),
              child: LinearProgressIndicator(
                value: resumeProgress,
                minHeight: 2,
                backgroundColor: colorScheme.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
              ),
            ),
          ),
      ],
    );

    return EpisodeRow(
      watched: watched,
      thumbBuilder: (size) => EpisodePosterThumb(
        posterUrl: posterUrl,
        size: size,
      ),
      title: titleWidget,
      subtitle: subtitleWidget,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onToggleWatched != null)
            IconButton(
              tooltip: watched ? 'Mark as unwatched' : 'Mark as watched',
              icon: Icon(
                watched ? Icons.check_circle : Icons.check_circle_outline,
                color: watched
                    ? Colors.green.shade400
                    : colorScheme.onSurfaceVariant,
              ),
              onPressed: onToggleWatched,
            ),
          ?artworkButton,
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}

/// A Jellyfin folder/playable tile for the details screen's episode list.
class _JellyfinEntryTile extends StatelessWidget {
  const _JellyfinEntryTile({
    required this.item,
    required this.episode,
    required this.tmdbMeta,
    required this.onTap,
    this.resumeProgress,
    this.watched = false,
    this.onToggleWatched,
  });

  final JellyfinItem item;
  final TmdEpisode? episode;
  final TmdMeta? tmdbMeta;
  final VoidCallback onTap;
  final double? resumeProgress;
  final bool watched;
  final VoidCallback? onToggleWatched;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    if (item.isFolder) {
      return TvTile(
        leading: Icon(Icons.folder, color: colorScheme.primary),
        title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      );
    }

    final subtitle = <String>[
      if (item.seasonLabel.isNotEmpty) item.seasonLabel,
      if (episode != null) episode!.nameLabel,
      if (item.sizeLabel.isNotEmpty) item.sizeLabel,
    ].where((s) => s.isNotEmpty).join(' · ');

    // Prefer per-episode still thumbnail over series poster.
    final stillUrl = episode?.stillUrl();
    final posterUrl = stillUrl ?? posterUrlOf(tmdbMeta);

    final subtitleWidget = subtitle.isEmpty && resumeProgress == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Show episode name on its own line when available.
              if (episode != null && episode!.name.isNotEmpty)
                Text(
                  episode!.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              if (subtitle.isNotEmpty)
                Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (resumeProgress != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(1),
                    child: LinearProgressIndicator(
                      value: resumeProgress,
                      minHeight: 2,
                      backgroundColor: colorScheme.surfaceContainerHighest,
                      valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
                    ),
                  ),
                ),
            ],
          );

    return EpisodeRow(
      watched: watched,
      thumbBuilder: (size) => EpisodePosterThumb(
        posterUrl: posterUrl,
        size: size,
      ),
      title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: subtitleWidget,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onToggleWatched != null)
            IconButton(
              tooltip: watched ? 'Mark as unwatched' : 'Mark as watched',
              icon: Icon(
                watched ? Icons.check_circle : Icons.check_circle_outline,
                color: watched
                    ? Colors.green.shade400
                    : colorScheme.onSurfaceVariant,
              ),
              onPressed: onToggleWatched,
            ),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: onTap,
    );
  }
}



/// Poster card for a season subfolder inside a TV series details screen.
/// Shows the TMDB season poster (or a gradient placeholder) + season name.
class _SeasonFolderCard extends StatelessWidget {
  const _SeasonFolderCard({
    required this.entry,
    this.seasonNumber,
    this.seasonPosterUrl,
    required this.seasonName,
    required this.onTap,
  });

  final FileEntry entry;
  final int? seasonNumber;
  final String? seasonPosterUrl;
  final String seasonName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: seasonPosterUrl != null
                  ? CachedImage(
                      seasonPosterUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _placeholder(colorScheme),
                    )
                  : _placeholder(colorScheme),
            ),
          ),
          const SizedBox(height: 4),
          // Fixed two-line slot so every poster area in the grid stays the
          // same size whether or not the season name wraps.
          SizedBox(
            height: (theme.textTheme.bodySmall?.fontSize ?? 12) * 1.4 * 2,
            child: Text(
              seasonName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholder(ColorScheme colorScheme) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colorScheme.primaryContainer,
            colorScheme.secondaryContainer,
          ],
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: seasonNumber != null
            ? Text(
                'S${seasonNumber.toString().padLeft(2, '0')}',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onPrimaryContainer,
                ),
              )
            : Icon(
                Icons.folder,
                size: 32,
                color: colorScheme.onPrimaryContainer,
              ),
      ),
    );
  }
}
