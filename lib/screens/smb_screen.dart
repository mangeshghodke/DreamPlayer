import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/video_item.dart';
import '../services/browser_view_store.dart';
import '../services/continue_watching.dart';
import '../services/folder_scanner.dart';
import '../services/library_folders.dart';
import '../services/network_prune.dart';
import '../services/playlist_resolver.dart';
import '../services/resume_progress_helper.dart';
import '../services/server_alt_store.dart';
import '../services/simkl_client.dart';
import '../services/smb_client.dart';
import '../services/tmdb_client.dart';
import '../services/tmdb_prefetch_queue.dart';
import '../services/app_debug_log.dart';
import '../utils/episode_label.dart';
import '../utils/server_failover.dart';
import '../services/watched_store.dart';
import '../utils/file_info_extractor.dart';
import '../utils/season_group.dart' as sg;
import '../widgets/browser_entry_card.dart';
import '../widgets/browser_view_menu.dart';
import '../widgets/season_progress_ring.dart';
import '../widgets/server_form_kit.dart';
import '../widgets/tv_overscan.dart';
import '../widgets/tv_text_field.dart';
import '../l10n/app_localizations.dart';
import '../utils/tv_helper.dart';
import '../widgets/episode_row.dart';
import '../widgets/tv_tile.dart';
import 'tmd_details_screen.dart';

/// SMB / LAN-share browser: saved servers -> shares -> folders -> videos.
/// Playback streams through the native SMB client (local proxy URL on iOS);
/// tapping a video opens a single `openShare` URL, torn down on return.
class SmbScreen extends StatefulWidget {
  const SmbScreen({super.key});

  @override
  State<SmbScreen> createState() => _SmbScreenState();
}

class _SmbScreenState extends State<SmbScreen> {
  static final _epPattern = RegExp(
      r'\b(?:S\d{1,2}E\d{1,2}|\d{1,2}x\d{1,3}|E(?:P)?\d{1,3})\b|\[(\d{1,3})\]',
      caseSensitive: false);

  bool _isEpisodeEntry(SmbEntry e) {
    final p = ParsedFileName.parse(e.name);
    return p.isEpisode || _epPattern.hasMatch(e.name);
  }
  static final SmbClient _smb = SmbClient.instance;

  List<SmbServer> _servers = const [];
  SmbServer? _browsing;
  String _share = '';
  String _path = '';
  List<SmbEntry> _entries = const [];
  final Map<String, TmdMeta?> _tmdbMeta = {};
  /// Bounds + defers the speculative per-entry lookups on folder open.
  final TmdbPrefetchQueue _prefetchQueue = TmdbPrefetchQueue();

  bool _loading = true;
  String? _error;

  /// Saved-server reachability dots (`id` -> online?); probed asynchronously.
  final Map<String, bool> _statuses = {};

  /// LAN discovery results shown above the saved-server list.
  List<SmbDiscovered> _discovered = const [];
  bool _scanning = false;

  /// True while opening the tapped video's stream URL.
  bool _opening = false;

  /// Watched marks keyed by the same `smb:$id/$_share/${path}` used for
  /// `TmdService.resolve` and `VideoItem.resumeKey` - shows a green check
  /// on every file row.
  Set<String> _watchedKeys = {};

  Map<String, int> _resumePositionsMs = {};
  Map<String, int> _durationsMs = {};

  /// Background-fetched file sizes (path → bytes). Populated after
  /// listDirectory returns size=0 for performance.
  final Map<String, int> _fileSizes = {};

  /// TV series folder mode: when a folder contains mostly episodes
  /// (SxxExx patterns), we show a rich view with a series header
  /// (poster, title, rating, overview, cast) and a season-grouped episode list.
  bool _isSeriesFolder = false;
  TmdMeta? _seriesMeta;
  TmdDetails? _seriesDetails;
  bool _loadingSeriesMeta = false;
  final Set<int> _expandedSeasons = {};

  @override
  void initState() {
    super.initState();
    TmdService.instance.addListener(_onMetadataChanged);
    _loadServers();
  }

  @override
  void dispose() {
    _prefetchQueue.dispose();
    TmdService.instance.removeListener(_onMetadataChanged);
    final server = _browsing;
    if (server != null) {
      _smb.closeShare(server.id);
    }
    super.dispose();
  }

  void _onMetadataChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadServers() async {
    setState(() {
      _loading = true;
      _error = null;
      _statuses.clear();
    });
    try {
      final servers = await _smb.listServers();
      if (!mounted) return;
      setState(() {
        _servers = servers;
        _loading = false;
      });
      _probeStatuses(servers);
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message ?? 'Something went wrong';
          _loading = false;
        });
      }
    }
  }

  /// Fires a quick TCP-445 probe per saved server (in parallel) to paint the
  /// online/offline dots.
  Future<void> _probeStatuses(List<SmbServer> servers) async {
    if (servers.isEmpty) return;
    final results = await Future.wait([
      for (final s in servers) () async {
        var ok = await _smb.checkServer(s.host, s.port);
        if (!ok) {
          // Fall back to the saved alternate address (if any) for the dot.
          final alt = await ServerAltStore.altFor('smb', s.id);
          final p = alt == null ? null : parseSmbAltAddress(alt);
          if (p != null) ok = await _smb.checkServer(p.host, p.port);
        }
        return (s.id, ok);
      }(),
    ]);
    if (!mounted) return;
    setState(() {
      for (final (id, ok) in results) {
        _statuses[id] = ok;
      }
    });
  }

  /// LAN scan for reachable SMB hosts (native subnet 445 probe).
  Future<void> _discover() async {
    setState(() {
      _scanning = true;
      _discovered = const [];
    });
    try {
      final found = await _smb.discoverServers();
      if (!mounted) return;
      setState(() {
        _discovered = found;
        _scanning = false;
      });
    } on PlatformException {
      if (!mounted) return;
      setState(() => _scanning = false);
    }
  }

  Future<void> _openServer(SmbServer server) async {
    setState(() {
      _browsing = server;
      _share = '';
      _path = '';
      _loading = true;
      _error = null;
    });
    try {
      final res = await _smb.withAltFailover(server, () => _smb.listShares(server.id));
      if (!mounted) return;
      setState(() {
        _browsing = res.server; // re-pointed to the alt address on failover
        _entries = res.value;
        _loading = false;
      });
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message ?? 'Something went wrong';
          _loading = false;
        });
      }
    }
  }

  String _watchedKeyFor(SmbEntry entry) {
    final server = _browsing;
    if (server == null || entry.isDirectory) return '';
    return 'smb:${server.id}/$_share/${entry.path}';
  }

  Future<void> _refreshWatched() async {
    try {
      final watched = await WatchedStore.load();
      if (mounted) setState(() => _watchedKeys = watched);
    } catch (_) {}
    await _refreshResumes();
  }

  Future<void> _refreshResumes() async {
    final keys = _entries
        .where((e) => !e.isDirectory)
        .map((e) => _watchedKeyFor(e))
        .where((k) => k.isNotEmpty)
        .toList();
    final result = await ResumeProgressHelper.load(keys);
    if (mounted) {
      setState(() {
        _resumePositionsMs = result.positions;
        _durationsMs = result.durations;
      });
    }
  }

  Future<void> _toggleWatched(SmbEntry entry) async {
    final key = _watchedKeyFor(entry);
    if (key.isEmpty) return;
    final now = !_watchedKeys.contains(key);
    setState(() {
      _watchedKeys = {..._watchedKeys};
      now ? _watchedKeys.add(key) : _watchedKeys.remove(key);
    });
    try {
      await WatchedStore.set(key, now);
    } catch (_) {}
  }

  bool _syncingSimkl = false;

  Future<void> _bookmarkCurrentFolder() async {
    final server = _browsing;
    if (server == null || _share.isEmpty) return;
    final cleanPath = _path.replaceAll(RegExp(r'/+$'), '');
    final folderName = cleanPath.isEmpty ? _share : cleanPath.split('/').last;
    final repoPath = cleanPath.isEmpty ? _share : '$_share/$cleanPath';
    final id = 'smb_${server.id}_${repoPath.hashCode}';
    final folder = LibraryFolder(
      id: id,
      name: folderName,
      path: 'smb:${server.id}/$repoPath',
      addedAt: DateTime.now(),
      source: LibraryFolderSource.smb,
      networkServerId: server.id,
      networkShare: _share,
      networkPath: cleanPath,
      networkLabel: server.name,
    );
    // Expand the bookmarked folder into one card per show/movie/season, the
    // same way the WebDAV and local pickers do. A plain add() leaves a single
    // opaque "Movies" card, which is what made the grid look un-bookmarked.
    final scanDepth = await FolderScanner.savedScanDepth();
    final scanner = FolderScanner(maxDepth: scanDepth);
    final expanded = await scanner.scan(folder);
    if (expanded.isNotEmpty) {
      // Drop the parent and any previously-bookmarked children so a re-bookmark
      // refreshes rather than duplicating.
      final expandedNames = expanded.map((e) => e.name).toSet();
      final existing = await LibraryFoldersStore.load();
      for (final old in existing) {
        final isChild = old.networkServerId == server.id &&
            old.networkShare == _share &&
            old.networkPath != null &&
            cleanPath.isNotEmpty &&
            (old.networkPath as String).startsWith(cleanPath);
        if (old.id == id ||
            old.parentId == id ||
            expandedNames.contains(old.name) ||
            isChild) {
          await LibraryFoldersStore.remove(old.id);
        }
      }
      await LibraryFoldersStore.bulkAdd(expanded);
      await LibraryFoldersStore.saveScanRoot(folder);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)
                  .smbBookmarkedExpanded(folderName, expanded.length, server.name),
            ),
          ),
        );
      }
      return;
    }

    // Scan found nothing listable (empty folder, or the source could not be
    // walked) - fall back to bookmarking the folder itself.
    await LibraryFoldersStore.add(folder);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).smbBookmarkAdded(folderName, server.name),
          ),
        ),
      );
    }
  }

  Future<void> _syncFromSimkl() async {
    final client = SimklClient();
    if (!client.isConfigured) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context).folderSimklNotConfigured)),
        );
      }
      return;
    }
    if (!await client.isAuthenticated()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context).folderSimklSignInFirst)),
        );
      }
      return;
    }
    setState(() => _syncingSimkl = true);
    try {
      final watched = await client.fetchWatched();
      int marked = 0;
      for (final entry in _entries) {
        if (entry.isDirectory) continue;
        final key = _watchedKeyFor(entry);
        if (key.isEmpty || _watchedKeys.contains(key)) continue;
        final meta = _tmdbMeta[entry.path];
        if (meta == null) continue;
        final id = meta.movie.id;
        final isTv = meta.movie.kind == TmdKind.tv;
        final shouldMark = isTv ? watched.showSeasons.containsKey(id) : watched.movieIds.contains(id);
        // For episodes, also ensure season is in map (already counts as watched show).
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
                  ? AppLocalizations.of(context).folderSimklMarked(marked)
                  : AppLocalizations.of(context).detailsNothingNewSimkl,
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

  Future<void> _loadDirectory(String path) async {
    final server = _browsing;
    if (server == null) return;
    path = path.replaceAll(RegExp(r'/+$'), '');
    setState(() {
      _loading = true;
      _error = null;
      _isSeriesFolder = false;
      _seriesMeta = null;
      _seriesDetails = null;
      _expandedSeasons.clear();
    });
    try {
      final res = await _smb.withAltFailover(
        server,
        () => _smb.listDirectory(server.id, _share, path),
      );
      if (!mounted) return;
      final entries = res.value;
      setState(() {
        _browsing = res.server;
        _path = path;
        _entries = entries;
        _loading = false;
        _fileSizes.clear();
      });
      // Reconcile Continue Watching with this fresh listing: files deleted on
      // the server since the last visit are pruned. Free - the listing already
      // happened, and it only ever prunes on a real listing result.
      unawaited(NetworkPrune.pruneMissingFromListing(
        serverId: res.server.id,
        share: _share,
        dirPath: path,
        entries: entries,
      ));
      await _refreshWatched();
      // Clear stale poster cache so fix-match / resolve changes are reflected
      // when navigating back into a folder.
      _tmdbMeta.clear();
      _prefetchTmdbMeta(entries);
      // Detect TV series folder and load rich metadata.
      _detectAndLoadSeriesFolder(entries);
      // Background-fetch file sizes (listDirectory returns 0 for performance).
      _fetchSizes(entries);
    } on PlatformException catch (e) {
      // `server` is promoted non-null by the early return above.
      if (SmbClient.isNotFound(e)) {
        // The folder itself is gone from the server (definitive not-found,
        // NOT an offline server): drop a library bookmark pointing here and
        // every stored entry under this path.
        unawaited(_pruneGonePath(server, path));
      }
      if (mounted) {
        setState(() {
          _error = e.message ?? 'Something went wrong';
          _loading = false;
        });
      }
    }
  }

  /// Prunes the library bookmark (if [path] is one) and all Continue
  /// Watching / resume entries under `smb:<id>/<share>/<path>` after the
  /// server definitively reported that path missing. Only ever called on
  /// `smb_not_found`.
  Future<void> _pruneGonePath(SmbServer server, String path) async {
    try {
      final clean = trimSlashes(path);
      final folders = await LibraryFoldersStore.load();
      for (final f in folders.where((f) =>
          f.source == LibraryFolderSource.smb &&
          f.networkServerId == server.id &&
          f.networkShare == _share &&
          trimSlashes(f.networkPath ?? '') == clean)) {
        await NetworkPrune.pruneBookmarkIfGone(f);
      }
      final prefix =
          clean.isEmpty ? 'smb:${server.id}/$_share/' : 'smb:${server.id}/$_share/$clean';
      final cw = await ContinueWatchingStore.load();
      final keys = cw.map((e) => ContinueWatchingStore.keyFor(e.video)).toList();
      for (final key in keysUnderFolder(prefix, keys)) {
        await removeStoredEntry(key);
      }
    } catch (_) {}
  }

  Future<void> _onRefresh() async {
    final server = _browsing;
    if (server == null) {
      await _loadServers();
      return;
    }
    await _smb.invalidateListingCache(serverId: server.id);
    if (_share.isEmpty) {
      // At the shares level there is no SMB tree to open: `listDirectory`
      // with an empty share asks libsmb2 to read the server root, which
      // always fails ("Could not read that folder"). Refresh the share list
      // instead - the pull gesture is on `_flatFileList`, which doubles as
      // the shares view.
      await _openServer(server);
      return;
    }
    await _loadDirectory(_path);
  }

  /// Re-runs whatever the current level is: server list, shares, or folder.
  /// The error state used to call `_loadServers` at the browse root, which
  /// left `_browsing` set and refreshed the wrong list, so Retry never
  /// recovered from a failed share listing.
  Future<void> _retry() async {
    final server = _browsing;
    if (server == null) {
      await _loadServers();
    } else if (_share.isEmpty) {
      await _openServer(server);
    } else {
      await _loadDirectory(_path);
    }
  }

  /// Background-fetch file sizes for non-directory entries. listDirectory
  /// returns size=0 to avoid per-file SMB GetInfo round-trips; this method
  /// opens each file and calls length() on the native side, updating the UI
  /// progressively as sizes arrive.
  void _fetchSizes(List<SmbEntry> entries) {
    final server = _browsing;
    if (server == null) return;
    final paths = entries
        .where((e) => !e.isDirectory && e.size <= 0)
        .map((e) => e.path)
        .toList();
    if (paths.isEmpty) return;
    _smb.fetchSizes(server.id, _share, paths).then((sizes) {
      if (!mounted || sizes.isEmpty) return;
      setState(() => _fileSizes.addAll(sizes));
    });
  }

  /// Best-effort TMDB prefetch for the current folder's video files. Each file
  /// resolves under the SAME stable key its tile/tap uses, so the row's poster
  /// appears (when a match exists) and tapping the file is a cache hit.
  void _prefetchTmdbMeta(List<SmbEntry> entries) {
    final server = _browsing;
    if (server == null) return;
    final service = TmdService.instance;
    // New folder: drop whatever the previous one queued. Every task below is
    // generation-guarded, so a slow lookup from the folder the user just left
    // can never repaint this one.
    _prefetchQueue.reset();
    final gen = _prefetchQueue.generation;
    for (final entry in entries) {
      if (_tmdbMeta.containsKey(entry.path)) continue;
      _tmdbMeta[entry.path] = null; // placeholder to avoid duplicate requests
      final path = entry.path;
      if (entry.isDirectory) {
        // A folder ("Movies", "Downloads", a show's season dir) is its own
        // card, so resolve it like a library folder and give it a poster
        // instead of listing it as a bare row.
        final folderKey = 'folder:smb:${server.id}/$_share/$path';
        _prefetchQueue.add(gen, () async {
          if (!mounted || gen != _prefetchQueue.generation) return;
          final meta = await service.resolveFolder(folderKey, entry.name);
          if (!mounted || gen != _prefetchQueue.generation) return;
          setState(() => _tmdbMeta[path] = meta);
        });
        continue;
      }
      final key = 'smb:${server.id}/$_share/$path';
      final video = VideoItem(
        id: 'smb:$key',
        title: entry.name,
        uri: '',
        resumeKey: key,
        duration: Duration.zero,
        sizeBytes: entry.size,
      );
      _prefetchQueue.add(gen, () async {
        if (!mounted || gen != _prefetchQueue.generation) return;
        final meta = await service.resolve(video);
        if (!mounted || gen != _prefetchQueue.generation) return;
        setState(() => _tmdbMeta[path] = meta);
      });
    }
    AppDebugLog.mark(
      'TMDB-PREFETCH: queued ${_prefetchQueue.pendingCount} lookups '
      'for ${entries.length} entries',
    );
  }

  /// Detects whether the current folder is a TV series folder (≥1 files with
  /// SxxExx episode patterns or sequential numbering). Even a single episode
  /// gets the TMDB header so the user sees the show's poster, title, rating,
  /// and overview instead of a bare file list.
  Future<void> _detectAndLoadSeriesFolder(List<SmbEntry> entries) async {
    final server = _browsing;
    if (server == null) return;

    final videoEntries = entries.where((e) => !e.isDirectory).toList();
    if (videoEntries.isEmpty) {
      if (_isSeriesFolder) setState(() => _isSeriesFolder = false);
      return;
    }

    // Check if any files have SxxExx episode patterns.
    final episodes = videoEntries.where(_isEpisodeEntry).toList();

    // Fallback: check for sequential numbering (e.g. "- 01.mkv", "E01.1080p").
    bool hasSequentialNumbering = false;
    if (episodes.isEmpty) {
      hasSequentialNumbering = _hasSequentialNumbering(videoEntries);
    }

    // Trigger series view only when the folder looks like a series
    // (episode tags or sequential numbering). A mixed / misc folder with
    // unrelated movies/demos (e.g. "Miscellaneous") must stay in the flat
    // list - otherwise _seriesFolderBody filters to episodes only and the
    // non-episode videos disappear (bookmark via FolderScreen groups ALL
    // videos so they stay visible there).
    final isSeries = episodes.isNotEmpty || hasSequentialNumbering;

    if (!isSeries) {
      if (_isSeriesFolder) setState(() => _isSeriesFolder = false);
      return;
    }

    // Determine folder name for TMDB search.
    final cleanPath = _path.replaceAll(RegExp(r'/+$'), '');
    final folderName = cleanPath.isEmpty ? _share : cleanPath.split('/').last;

    setState(() {
      _isSeriesFolder = true;
      _loadingSeriesMeta = true;
    });

    final service = TmdService.instance;
    await service.ensureLoaded();

    // Metadata key: use the same smb_folder: prefix that the header/season
    // lookup uses so the cache hit path is consistent.
    final metadataKey = 'smb_folder:${server.id}/$_share/$cleanPath';

    // Resolve from cache or search TMDB.
    var meta = service.metaFor(metadataKey) ??
        await service.resolveFolder(metadataKey, folderName);

    if (!mounted) return;
    if (meta == null) {
      setState(() {
        _seriesMeta = null;
        _seriesDetails = null;
        _loadingSeriesMeta = false;
      });
      return;
    }

    // Fetch full details (cast, overview, genres).
    final details = await service.detailsFor(metadataKey);
    if (!mounted) return;

    setState(() {
      _seriesMeta = meta;
      _seriesDetails = details;
      _loadingSeriesMeta = false;
    });

    // Fetch season data for locally-present seasons.
    final seasonsNeeded = <int>{};
    // When folderSeason is set (from TMDB season-name matching), always
    // fetch that season - the parsed season from filenames may be 0
    // (e.g. `[01]` anime numbering maps to season 0 in the parser).
    if (meta.folderSeason != null) {
      seasonsNeeded.add(meta.folderSeason!);
    }
    for (final e in episodes) {
      final s = ParsedFileName.parse(e.name).season;
      if (s > 0) seasonsNeeded.add(s);
    }
    // For sequentially-numbered files, default to season 1.
    if (seasonsNeeded.isEmpty && hasSequentialNumbering) {
      seasonsNeeded.add(1);
    }
    for (final season in seasonsNeeded) {
      await service.seasonFor(metadataKey, season);
      if (!mounted) return;
    }

    // Read the latest meta from the cache (each seasonFor replaces it
    // with a new TmdMeta; the `meta` reference we held earlier is stale).
    // Without this, _episodeForEntry looks up an empty seasons map and
    // per-episode details (stills/names/ratings/overview) never appear
    // until the user backs out and re-enters.
    if (!mounted) return;
    final freshMeta = service.metaFor(metadataKey) ?? meta;
    setState(() {
      _seriesMeta = freshMeta;
    });
  }

  /// Checks whether video files have sequential numbering (e.g. `- 01.mkv`,
  /// `- 02.mkv`). Returns true if ≥2 files have numbers and at least half
  /// of them form a near-continuous sequence starting from 1.
  static bool _hasSequentialNumbering(List<SmbEntry> videoEntries) {
    if (videoEntries.length < 2) return false;

    // Pattern 1: E01 / EP01 / E1 / EP1 style (most common for anime/TV rips)
    final epPattern = RegExp(r'\bE(?:P)?(\d{1,3})\b', caseSensitive: false);
    // Pattern 2: Standalone number (01, 02, 1, 2) - must NOT be preceded by
    // a letter (avoids codec tags like x265) and must NOT be followed by a
    // letter (avoids resolution like 1080p).
    final numPattern = RegExp(r'(?<![a-zA-Z])(\d{1,3})(?![a-zA-Z])');

    final numbers = <int>[];
    for (final entry in videoEntries) {
      final name = entry.name;
      // Try E01/EP01 pattern first - highest confidence.
      final epMatch = epPattern.firstMatch(name);
      if (epMatch != null) {
        final n = int.tryParse(epMatch.group(1)!);
        if (n != null && n >= 1 && n <= 999) {
          numbers.add(n);
          continue;
        }
      }
      // Fallback: standalone number anywhere in the name.
      int? best;
      for (final m in numPattern.allMatches(name)) {
        final n = int.tryParse(m.group(1)!);
        if (n != null && n >= 1 && n <= 200) {
          // Skip common noise: year (19xx/20xx), resolution (480/720/1080/2160),
          // bitrate (128/256/320/640), codec (264/265/655).
          if (n >= 1900 || n == 480 || n == 720 || n == 1080 || n == 2160 ||
              n == 128 || n == 256 || n == 320 || n == 640 ||
              n == 264 || n == 265 || n == 655) {
            continue;
          }
          best = n;
          break; // Take the first valid number.
        }
      }
      if (best != null) numbers.add(best);
    }

    if (numbers.length < 2) return false;

    // Check if at least half the numbers form a near-continuous sequence
    // starting from 1 (allowing gaps of 1).
    numbers.sort();
    final start = numbers.first;
    if (start > 1) return false; // Must start at or near 1.

    var consecutive = 0;
    var expected = start;
    for (final n in numbers) {
      if (n == expected || n == expected + 1) {
        consecutive++;
        expected = n + 1;
      }
    }

    return consecutive >= (videoEntries.length + 1) ~/ 2;
  }

  Future<void> _openEntry(SmbEntry entry) async {
    if (entry.isDirectory) {
      if (_share.isEmpty) {
        // Tapping a share in the shares list: this entry IS the share. The
        // share name lives in `_share` (a folder path is relative to it), so
        // set it before listing the share's root.
        setState(() {
          _share = entry.path;
          _path = '';
        });
        await _loadDirectory('');
      } else {
        final cleanPath = entry.path.replaceAll('//', '/').replaceAll(RegExp(r'/+$'), '');
        await _loadDirectory(cleanPath);
      }
      return;
    }

    final server = _browsing;
    if (server == null || _opening) return;

    // Only the tapped video's stream URL is needed (play-next was removed), so
    // open just it and navigate immediately - the folder loop that opened every
    // video up-front made TMDB details feel slow (ring spinner while N serial
    // openShare round-trips ran).
    final index = _entries.indexWhere((e) => !e.isDirectory && e.path == entry.path);
    if (index < 0) return;
    final video = _entries[index];

    // STRM pointer / M3U playlist entries resolve to a URL and play directly.
    if (await PlaylistResolver.maybeOpen(
      context: context,
      name: video.name,
      selfRef: video.path,
      baseForRelative:
          'smb://${server.id}/$_share/${PlaylistResolver.dirOf(video.path)}/',
      resumeKeyPrefix: 'smb:${server.id}/$_share',
      fetchTextAt: (ref) async {
        var p = ref;
        final prefix = 'smb://${server.id}/$_share/';
        if (p.startsWith(prefix)) p = p.substring(prefix.length);
        return PlaylistResolver.decodeText(
            await _smb.fetchBytes(server.id, _share, p));
      },
      play: (item) => PlaylistResolver.playResolved(context, item),
    )) {
      return;
    }

    setState(() => _opening = true);
    String? videoUrl;
    List<VideoExternalSub> externalSubs = const [];
    String? subtitleUrl;
    try {
      videoUrl = (await _smb.withAltFailover(
        server,
        () => _smb.openShare(server.id, _share, video.path),
      )).value;
      // All matching subtitles (video.srt, video.eng.srt, ...).
      final subPaths = video.subtitlePaths ?? (video.subtitlePath != null ? [video.subtitlePath!] : const <String>[]);
      if (subPaths.isNotEmpty) {
        final subs = <VideoExternalSub>[];
          for (final p in subPaths) {
          try {
            final u = (await _smb.withAltFailover(
              server,
              () => _smb.openShare(server.id, _share, p),
            )).value;
            final ext = p.split('.').last.toLowerCase();
            final mime = ext == 'ass' || ext == 'ssa'
                ? 'text/x-ssa'
                : ext == 'vtt'
                    ? 'text/vtt'
                    : 'application/x-subrip';
            subs.add(VideoExternalSub(
              uri: u,
              label: p.split('/').last,
              language: '',
              mimeType: mime,
              isDefault: subs.isEmpty,
            ));
          } catch (_) {}
        }
        if (subs.isNotEmpty) {
          externalSubs = subs;
          // Don't set subtitleUrl - externalSubs already carries all tracks.
          // Setting both would duplicate the first track in CC (1 + N).
          subtitleUrl = null;
        }
      }
    } on PlatformException {
      videoUrl = null;
    } finally {
      if (mounted) setState(() => _opening = false);
    }

    if (!mounted) return;
    if (videoUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).smbCouldNotOpen(entry.name),
          ),
        ),
      );
      return;
    }

    final info = extractFileInfo(video.name);
    final item = VideoItem(
      id: 'smb:${video.path}_${DateTime.now().microsecondsSinceEpoch}',
      title: video.name,
      path: 'smb://$_share/${video.path}',
      uri: videoUrl,
      resumeKey: 'smb:${server.id}/$_share/${video.path}',
      subtitleUri: subtitleUrl,
      externalSubtitles: externalSubs,
      duration: Duration.zero,
      sizeBytes: video.size,
      videoCodec: info.videoCodec,
      audioCodec: info.audioCodec,
      audioChannels: info.audioChannels,
      audioLanguage: info.audioLanguage,
      resolution: info.resolution,
      fps: info.fps,
      hdrHint: info.hdrHint,
    );

    if (!mounted) return;
    // Only carry the folder's series metadata when the tapped file is
    // actually an episode of that series (mirrors FolderScreen /
    // TmdDetailsScreen folder mode). For standalone movies/demos in a
    // mixed folder like Miscellaneous, the video must resolve its own
    // title - otherwise parentMetadataKey forces _identityKey to the
    // folder's show and every file shows "Miscellaneous" details.
    final folderKey =
        'smb_folder:${server.id}/$_share/${_path.replaceAll('//', '/').replaceAll(RegExp(r'/+$'), '')}';
    final folderMeta = TmdService.instance.metaFor(folderKey);
    final isEp = _isEpisodeEntry(video);
    String? parentKey;
    if (isEp && folderMeta != null && folderMeta.movie.kind == TmdKind.tv) {
      parentKey = folderKey;
      // Carry full folder meta (movie+details+seasons) onto the episode's
      // key so its details screen shows SxxEyy name/overview instantly.
      try {
        await TmdService.instance
            .carryMeta(folderKey, TmdStore.identityKeyFor(item));
      } catch (_) {}
    } else if (!isEp && folderMeta != null) {
      // Standalone movie: drop any folder meta previously carried onto this
      // video's key (older builds) so it re-searches its own title.
      final videoKey = TmdStore.identityKeyFor(item);
      final existing = TmdService.instance.metaFor(videoKey);
      if (existing != null && existing.movie.id == folderMeta.movie.id) {
        try {
          await TmdService.instance.clear(videoKey);
        } catch (_) {}
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TmdDetailsScreen(
          video: item,
          parentMetadataKey: parentKey,
        ),
      ),
    );
    _refreshResumes();
    // Playback session over: tear down the SMB stream and disconnect.
    _smb.closeShare(server.id);
  }

  Future<void> _goUp() async {
    if (_browsing == null) {
      Navigator.of(context).pop();
      return;
    }
    if (_path.isNotEmpty) {
      final normalized = _path.replaceAll('//', '/').replaceAll(RegExp(r'/+$'), '');
      final slash = normalized.lastIndexOf('/');
      final parentPath = slash <= 0 ? '' : normalized.substring(0, slash);
      await _loadDirectory(parentPath);
    } else if (_share.isNotEmpty) {
      setState(() {
        _share = '';
        _path = '';
        _loading = true;
      });
      try {
        final res = await _smb.withAltFailover(
          _browsing!,
          () => _smb.listShares(_browsing!.id),
        );
        if (!mounted) return;
        setState(() {
          _browsing = res.server;
          _entries = res.value;
          _loading = false;
        });
      } on PlatformException catch (e) {
        if (mounted) {
          setState(() {
            _error = e.message ?? 'Something went wrong';
            _loading = false;
          });
        }
      }
    } else {
      setState(() {
        _browsing = null;
        _share = '';
        _path = '';
        _loading = false;
      });
      await _loadServers();
    }
  }

  void _addServer() => _showServerDialog();

  void _editServer(SmbServer server) => _showServerDialog(existing: server);

  void _addDiscoveredServer(SmbDiscovered d) => _showServerDialog(
        initialHost: d.host,
        initialName: d.hostname != d.host ? d.hostname : null,
      );

  Future<void> _deleteServer(SmbServer server) async {
    await _smb.deleteServer(server.id);
    await ServerAltStore.removeFor('smb', server.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context).folderRemoved(server.name),
            ),
          ),
        );
    _loadServers();
  }

  void _showServerDialog({
    SmbServer? existing,
    String? initialHost,
    String? initialName,
  }) {
    showDialog<void>(
      context: context,
      builder: (_) => _ServerFormDialog(
        existing: existing,
        initialHost: initialHost,
        initialName: initialName,
        onSave: () => _loadServers(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final browsing = _browsing;
    return PopScope(
      canPop: browsing == null,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _goUp();
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text(browsing == null
            ? 'Network shares'
            : _breadcrumbTitle(browsing)),
        leading: browsing != null
            ? IconButton(
                tooltip: 'Up',
                icon: const Icon(Icons.arrow_back),
                onPressed: _goUp,
              )
            : null,
        actions: [
          if (browsing != null && _share.isNotEmpty && !_loading)
            IconButton(
              tooltip: 'Bookmark this folder to Home',
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: _bookmarkCurrentFolder,
            ),
          if (browsing != null && _share.isNotEmpty && !_loading)
            IconButton(
              tooltip: 'Sync watched from SIMKL',
              icon: _syncingSimkl
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.cloud_done_outlined),
              onPressed: _syncingSimkl ? null : _syncFromSimkl,
            ),
          if (browsing != null)
            IconButton(
              tooltip: 'Server list',
              icon: const Icon(Icons.dns_outlined),
              onPressed: () => setState(() {
                _browsing = null;
                _share = '';
                _path = '';
                _loading = false;
              }),
            ),
          // The three-dot appears as soon as a server is picked: the shares
          // list is an entry list too, so the view switch applies there (and
          // not only once a share is opened).
          if (browsing != null)
            const BrowserViewMenu(),
        ],
      ),
      floatingActionButton: browsing == null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_scanning)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  FloatingActionButton(
                    heroTag: 'smb_scan',
                    onPressed: _discover,
                    tooltip: 'Scan network',
                    child: const Icon(Icons.wifi_find),
                  ),
                const SizedBox(height: 12),
                FloatingActionButton(
                  heroTag: 'smb_refresh',
                  onPressed: _loadServers,
                  tooltip: 'Refresh',
                  child: const Icon(Icons.refresh),
                ),
                const SizedBox(height: 12),
                FloatingActionButton(
                  heroTag: 'smb_add',
                  onPressed: _addServer,
                  tooltip: 'Add server',
                  child: const Icon(Icons.add),
                ),
              ],
            )
          : null,
      body: TvOverscan(child: _body(context)),
    ),
    );
  }

  String _breadcrumbTitle(SmbServer server) {
    if (_share.isEmpty) return server.name;
    if (_path.isEmpty) return '${server.name} / $_share';
    final folder = _path.split('/').last;
    return '${server.name} / $_share / $folder';
  }

  Widget _body(BuildContext context) {
    if (_opening) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_outlined, size: 64),
              const SizedBox(height: 16),
              Text(AppLocalizations.of(context).genericError(_error!),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _retry,
                child: Text(AppLocalizations.of(context).commonRetryAction),
              ),
            ],
          ),
        ),
      );
    }
    if (_browsing == null) return _serverList(context);
    // Empty folder state - still wrap in RefreshIndicator so user can
    // pull-to-refresh after adding files on the NAS/PC.
    if (_entries.isEmpty && !_isSeriesFolder) {
      return RefreshIndicator(
        onRefresh: _onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.6,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _share.isEmpty
                        ? AppLocalizations.of(context).smbNoShares
                        : AppLocalizations.of(context).commonNothingHere,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    // TV series folder: rich view with series header + episodes.
    if (_isSeriesFolder) {
      return _seriesFolderBody(context);
    }
    return _flatFileList(context);
  }

  /// Series folder view: series header (poster, title, rating,
  /// overview, cast) at top, season-grouped episode list below.
  /// Falls back to flat file list when TMDB metadata couldn't be resolved.
  Widget _seriesFolderBody(BuildContext context) {
    final theme = Theme.of(context);
    final meta = _seriesMeta;
    final details = _seriesDetails;
    final server = _browsing!;

    if (_loadingSeriesMeta) {
      // TMDB metadata is still resolving - do NOT block the file list behind
      // a spinner. Files are the first priority; the series header
      // (poster/title/overview) arrives as soon as the fetch completes and
      // this body swaps over via setState.
      return _flatFileList(context);
    }

    // No metadata resolved - fall back to flat file list so the user can
    // still browse and play files. Add a "Get Info" escape hatch.
    if (meta == null) {
      return _flatFileListWithGetInfo(context);
    }

    final videoEntries = _entries.where((e) => !e.isDirectory).toList();
    final episodes = videoEntries.where(_isEpisodeEntry).toList();
    final movies = videoEntries.where((e) => !_isEpisodeEntry(e)).toList();

    // Get metadata key for season data lookup.
    final cleanPath = _path.replaceAll(RegExp(r'/+$'), '');
    final metadataKey = 'smb_folder:${server.id}/$_share/$cleanPath';
    final service = TmdService.instance;
    final cachedMeta = service.metaFor(metadataKey);

    // When the folder name matches a season name on TMDB (e.g. "Strike the
    // Blood Final" → Season 5), override the parsed season so all episodes
    // group under the correct season.
    final folderSeason = cachedMeta?.folderSeason;

    final seasonGroups = sg.groupBySeason<SmbEntry>(
      episodes,
      (e) => folderSeason ?? ParsedFileName.parse(e.name).season,
      (e) => ParsedFileName.parse(e.name).episode,
    );
    final sortedSeasons = seasonGroups.keys.toList()..sort();

    return RefreshIndicator(
      onRefresh: _onRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
        SliverToBoxAdapter(
          child: _SeriesFolderHeader(
            meta: meta,
            details: details,
            metadataKey: metadataKey,
            onFixMatch: () async {
              final cleanPath = _path.replaceAll(RegExp(r'/+$'), '');
              final folderName =
                  cleanPath.isEmpty ? _share : cleanPath.split('/').last;
              await _fixMatchSeries(folderName);
            },
            onRemoveInfo: () async {
              final service = TmdService.instance;
              await service.clear(metadataKey);
              if (!mounted) return;
              setState(() {
                _seriesMeta = null;
                _seriesDetails = null;
                _isSeriesFolder = false;
              });
            },
          ),
        ),

        // ── Episodes section header ──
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
                  '${videoEntries.length} ${videoEntries.length == 1 ? 'file' : 'files'}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),

        // ── Season-grouped episodes ──
        for (final s in sortedSeasons)
          SliverToBoxAdapter(
            child: _SmbSeasonExpansion(
              season: s,
              entries: seasonGroups[s]!,
              serverId: server.id,
              share: _share,
              watchedKeys: _watchedKeys,
              cachedMeta: cachedMeta,
              expanded: _expandedSeasons.isEmpty ||
                  _expandedSeasons.contains(s),
              onExpansionChanged: (expanded) {
                setState(() {
                  if (expanded) {
                    _expandedSeasons.add(s);
                  } else {
                    _expandedSeasons.remove(s);
                  }
                });
              },
              seasonName: cachedMeta?.seasons[s]?.name,
              onTapEntry: (entry) => _openEntry(entry),
              onToggleWatched: (entry) => _toggleWatched(entry),
              resumePositionsMs: _resumePositionsMs,
              durationsMs: _durationsMs,
              fileSizes: _fileSizes,
            ),
          ),

        // ── Non-episode videos in this series folder (movies / demos) ──
        // Without this, a series folder that also contains stand-alone videos
        // hides them - the old code grouped only episodes. The bookmark path
        // (FolderScreen) groups ALL videos so they stay visible there, which
        // is why Miscellaneous showed files via bookmark but not via SMB browse.
        if (movies.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            sliver: SliverToBoxAdapter(
              child: Text(
                'Other videos',
                style: TextStyle(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        for (final m in movies)
          SliverToBoxAdapter(
            child: Builder(builder: (context) {
              final mKey = 'smb:${server.id}/$_share/${m.path}';
              return _SmbTile(
                entry: m,
                onTap: () => _openEntry(m),
                tmdbMeta: TmdService.instance.metaFor(mKey),
                watched: _watchedKeys.contains(mKey),
                onToggleWatched: () => _toggleWatched(m),
                resumeProgress: ResumeProgressHelper.progressFor(
                    mKey, _resumePositionsMs, _durationsMs),
                effectiveSize: _fileSizes[m.path],
              );
            }),
          ),

        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
      ),
    );
  }

  /// Regular flat file list (non-series folder or shares/server list).
  Widget _flatFileList(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _onRefresh,
      child: ListenableBuilder(
        listenable: BrowserViewStore.instance,
        builder: (context, _) => BrowserViewStore.instance.isGrid
            ? _flatFileGrid(context)
            : ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: _entries.length,
                itemBuilder: (context, index) {
                  final entry = _entries[index];
                  final key = _watchedKeyFor(entry);
                  // Read poster from TmdService directly (not the local _tmdbMeta map)
                  // so fix-match changes appear instantly on rebuild.
                  // Directories resolve as folders, files as individual titles, so a
                  // "Movies" folder shows its own poster/card rather than a bare row.
                  final meta = _entryMeta(entry);
                  // Use TMDB episode runtime as fallback duration when ContinueWatchingStore
                  // has zero duration (happens when video.duration was zero at save time).
                  int? fallbackDurationMs;
                  if (meta != null && meta.movie.kind == TmdKind.tv) {
                    final parsed = ParsedFileName.parse(entry.name);
                    if (parsed.isEpisode) {
                      final season = meta.seasons[parsed.season];
                      final episode = season?.episode(parsed.episode);
                      if (episode?.runtimeMinutes != null) {
                        fallbackDurationMs = episode!.runtimeMinutes! * 60 * 1000;
                      }
                    }
                  }
                  return _SmbTile(
                    entry: entry,
                    onTap: () => _openEntry(entry),
                    tmdbMeta: meta,
                    watched: key.isNotEmpty && _watchedKeys.contains(key),
                    onToggleWatched: () => _toggleWatched(entry),
                    resumeProgress: key.isNotEmpty
                        ? ResumeProgressHelper.progressFor(
                            key, _resumePositionsMs, _durationsMs,
                            fallbackDurationMs: fallbackDurationMs)
                        : null,
                    effectiveSize: _fileSizes[entry.path],
                  );
                },
              ),
      ),
    );
  }

  /// TMDB metadata for one entry.
  ///
  /// Read from [TmdService] directly (not the local `_tmdbMeta` map) so a
  /// fix-match shows up on the next rebuild.
  TmdMeta? _entryMeta(SmbEntry entry) {
    final server = _browsing;
    if (server == null) return null;
    final serviceKey = entry.isDirectory
        ? 'folder:smb:${server.id}/$_share/${entry.path}'
        : 'smb:${server.id}/$_share/${entry.path}';
    return TmdService.instance.metaFor(serviceKey);
  }

  /// The Grid view of the same folder: one tile per folder and per file.
  Widget _flatFileGrid(BuildContext context) {
    return BrowserEntryGrid(
      itemCount: _entries.length,
      itemBuilder: (context, index) {
        final entry = _entries[index];
        final key = _watchedKeyFor(entry);
        final meta = _entryMeta(entry);
        final parsed = ParsedFileName.parse(entry.name);
        final sizeLabel =
            _SmbTile.sizeLabel(_fileSizes[entry.path] ?? entry.size);
        final code = parsed.isEpisode
            ? 'S${parsed.season.toString().padLeft(2, '0')}'
                'E${parsed.episode.toString().padLeft(2, '0')}'
            : '';
        final subtitle = [code, sizeLabel]
            .where((s) => s.isNotEmpty)
            .join(' · ');
        final title = entry.isDirectory
            ? entry.name
            : (meta?.movie.title.isNotEmpty == true
                ? meta!.movie.title
                : (parsed.isEpisode ? parsed.title : entry.name));
        return BrowserEntryCard(
          title: title,
          subtitle: subtitle,
          artworkUrl: entry.isDirectory ? null : _gridArtworkUrl(meta, parsed),
          fallbackIcon: entry.isDirectory
              ? Icons.folder
              : (parsed.isEpisode
                  ? Icons.movie_outlined
                  : Icons.play_circle_outline),
          fallbackColor: entry.isDirectory
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.secondary,
          watched: key.isNotEmpty && _watchedKeys.contains(key),
          onToggleWatched: entry.isDirectory ? null : () => _toggleWatched(entry),
          onTap: () => _openEntry(entry),
        );
      },
    );
  }

  /// Artwork for a grid tile: the episode still when there is one (16:9),
  /// else the backdrop, else the poster.
  String? _gridArtworkUrl(TmdMeta? meta, ParsedFileName parsed) {
    if (meta != null && parsed.isEpisode) {
      final episode = meta.seasons[parsed.season]?.episode(parsed.episode);
      final still = episode?.stillUrl();
      if (still != null) return still;
    }
    final backdrop = meta?.movie.backdropUrl(width: 780);
    if (backdrop != null) return backdrop;
    return posterUrlOf(meta);
  }

  /// Flat file list with a "Get Info" escape hatch for series folders
  /// where TMDB resolution failed.
  Widget _flatFileListWithGetInfo(BuildContext context) {
    final theme = Theme.of(context);
    final cleanPath = _path.replaceAll(RegExp(r'/+$'), '');
    final folderName = cleanPath.isEmpty ? _share : cleanPath.split('/').last;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '"$folderName"',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _fixMatchSeries(folderName),
                child: const Text('Get Info'),
              ),
            ],
          ),
        ),
        Expanded(child: _flatFileList(context)),
      ],
    );
  }

  /// Fix match for the series folder - opens the TMDB search dialog and
  /// re-resolves metadata for the current folder.
  Future<void> _fixMatchSeries(String folderName) async {
    final server = _browsing;
    if (server == null) return;
    final cleanPath = _path.replaceAll(RegExp(r'/+$'), '');
    final metadataKey = 'smb_folder:${server.id}/$_share/$cleanPath';

    final parsed = ParsedFileName.parse(folderName);
    final picked = await showDialog<TmdMovie>(
      context: context,
      builder: (context) => _SearchDialog(
        initialQuery: parsed.title.isNotEmpty ? parsed.title : folderName,
        initialYear: parsed.year,
        initialKind: TmdKind.tv,
      ),
    );
    if (picked == null || !mounted) return;

    final service = TmdService.instance;
    await service.setManualFolder(metadataKey, picked);
    if (!mounted) return;

    // Reload with the new metadata.
    setState(() {
      _loadingSeriesMeta = true;
    });
    final meta = service.metaFor(metadataKey);
    final details = await service.detailsFor(metadataKey);
    if (!mounted) return;

    setState(() {
      _seriesMeta = meta;
      _seriesDetails = details;
      _loadingSeriesMeta = false;
      _isSeriesFolder = true;
    });

    // Fetch season data.
    final videoEntries = _entries.where((e) => !e.isDirectory).toList();
    final episodes = videoEntries.where(_isEpisodeEntry).toList();
    final seasonsNeeded = episodes
        .map((e) => ParsedFileName.parse(e.name).season)
        .where((s) => s > 0)
        .toSet()
        .toList();
    for (final season in seasonsNeeded) {
      await service.seasonFor(metadataKey, season);
      if (!mounted) return;
    }
    if (!mounted) return;
    // Read the latest meta from the cache (each seasonFor replaces it
    // with a new TmdMeta; the `meta` reference we held earlier is stale).
    final freshMeta = service.metaFor(metadataKey) ?? meta;
    setState(() {
      _seriesMeta = freshMeta;
    });
  }

  Widget _serverList(BuildContext context) {
    if (_servers.isEmpty && _discovered.isEmpty && !_scanning) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.dns_outlined, size: 48, color: Colors.white38),
            SizedBox(height: 12),
              Text(
                'Nothing yet',
                style: TextStyle(color: Colors.white54),
              ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadServers,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (_scanning)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 12),
                  Text('Scanning your network…'),
                ],
              ),
            ),
          if (!_scanning && _discovered.isNotEmpty) ...[
            const _SectionHeader('Detected on this network'),
            for (final d in _discovered)
              TvTile(
                leading: const Icon(Icons.lan_outlined),
                title: Text(
                  d.hostname,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  d.host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.add_circle_outline),
                onTap: () => _addDiscoveredServer(d),
              ),
          ],
          if (_servers.isNotEmpty) ...[
            const _SectionHeader('Saved servers'),
            for (final server in _servers) _serverTile(server),
          ],
        ],
      ),
    );
  }

  Widget _serverTile(SmbServer server) {
    final status = _statuses[server.id];
    final dot = Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: status == null
            ? Colors.grey.shade600
            : status
                ? Colors.lightGreenAccent
                : Colors.redAccent,
        border: Border.all(color: Colors.black, width: 1.5),
      ),
    );
    return TvTile(
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.dns),
          Positioned(right: -3, bottom: -3, child: dot),
        ],
      ),
      title: Text(
        server.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        server.subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: PopupMenuButton<String>(
        onSelected: (action) {
          if (action == 'edit') {
            _editServer(server);
          } else if (action == 'delete') {
            _deleteServer(server);
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Edit')),
          PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
      onTap: () => _openServer(server),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _SmbTile extends StatelessWidget {
  const _SmbTile({
    required this.entry,
    required this.onTap,
    this.tmdbMeta,
    this.watched = false,
    this.onToggleWatched,
    this.resumeProgress,
    this.effectiveSize,
  });

  final SmbEntry entry;
  final VoidCallback onTap;
  final TmdMeta? tmdbMeta;
  final bool watched;
  final VoidCallback? onToggleWatched;
  final double? resumeProgress;

  /// Background-fetched file size (bytes), overriding entry.size which is 0
  /// when the native listing skipped per-file length() for performance.
  final int? effectiveSize;

  static String sizeLabel(int bytes) {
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
      );
    }

    final parsed = ParsedFileName.parse(entry.name);
    final effectiveLabel = parsed.isEpisode
        ? 'S${parsed.season.toString().padLeft(2, '0')}E${parsed.episode.toString().padLeft(2, '0')}'
        : '';

    final posterUrl = posterUrlOf(tmdbMeta);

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
            parsed.isEpisode
                ? (tmdbMeta?.movie.title.isNotEmpty == true
                    ? tmdbMeta!.movie.title
                    : parsed.title)
                : (tmdbMeta?.movie.title.isNotEmpty == true
                    ? tmdbMeta!.movie.title
                    : entry.name),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
          ),
        ),
        if (tmdbMeta != null && tmdbMeta!.movie.voteAverage > 0) ...[
          const SizedBox(width: 6),
          const Icon(Icons.star, size: 13, color: Colors.amber),
          const SizedBox(width: 2),
          Text(
            tmdbMeta!.movie.voteAverage.toStringAsFixed(1),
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
        if (sizeLabel(effectiveSize ?? entry.size).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              sizeLabel(effectiveSize ?? entry.size),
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

    return TvTile(
      leading: posterUrl != null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.network(
                posterUrl,
                width: 48,
                height: 72,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Icon(
                  parsed.isEpisode ? Icons.movie_outlined : Icons.play_circle_outline,
                  color: colorScheme.secondary,
                ),
              ),
            )
          : Icon(
              parsed.isEpisode ? Icons.movie_outlined : Icons.play_circle_outline,
              color: colorScheme.secondary,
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
                color: watched ? Colors.green.shade400 : colorScheme.onSurfaceVariant,
                size: 22,
              ),
              onPressed: onToggleWatched,
            ),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// Series folder header: poster + title + year + rating + genres +
/// overview + cast row, shown at the top of the SMB series folder view.
/// Includes Fix match / Remove info buttons.
class _SeriesFolderHeader extends StatelessWidget {
  const _SeriesFolderHeader({
    required this.meta,
    required this.metadataKey,
    required this.onFixMatch,
    required this.onRemoveInfo,
    this.details,
  });

  final TmdMeta meta;
  final TmdDetails? details;
  final String metadataKey;
  final VoidCallback onFixMatch;
  final VoidCallback onRemoveInfo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final movie = meta.movie;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: movie.posterUrl(width: 342) != null
                    ? Image.network(
                        movie.posterUrl(width: 342)!,
                        width: 104,
                        height: 156,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _posterFallback(colorScheme),
                      )
                    : _posterFallback(colorScheme),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (movie.title.isNotEmpty)
                      Text(
                        movie.title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (movie.year != null)
                      Text(
                        '${movie.year}',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(height: 4),
                    _RatingBadge(rating: movie.voteAverage),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (details?.genres != null)
                          for (final genre in details!.genres)
                            _FactChip(label: genre),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (details != null && details!.overview.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              'Overview',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              details!.overview,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
          ],
          if (details != null && details!.cast.isNotEmpty) ...[
            const SizedBox(height: 20),
            _CastRow(cast: details!.cast),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: onFixMatch,
                child: const Text('Fix match'),
              ),
              TextButton(
                onPressed: onRemoveInfo,
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                ),
                child: const Text('Remove info'),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  static Widget _posterFallback(ColorScheme colorScheme) {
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

/// Collapsible season section for the SMB series folder episode list.
class _SmbSeasonExpansion extends StatelessWidget {
  const _SmbSeasonExpansion({
    required this.season,
    required this.entries,
    required this.serverId,
    required this.share,
    required this.watchedKeys,
    required this.expanded,
    required this.onExpansionChanged,
    required this.onTapEntry,
    required this.onToggleWatched,
    this.cachedMeta,
    this.seasonName,
    this.resumePositionsMs = const {},
    this.durationsMs = const {},
    this.fileSizes = const {},
  });

  final int season;
  final List<SmbEntry> entries;
  final String serverId;
  final String share;
  final Set<String> watchedKeys;
  final bool expanded;
  final ValueChanged<bool> onExpansionChanged;
  final TmdMeta? cachedMeta;
  final String? seasonName;
  final Map<String, int> resumePositionsMs;
  final Map<String, int> durationsMs;

  /// Background-fetched file sizes (path → bytes), passed down to episode
  /// tiles so the size label shows in series layout too.
  final Map<String, int> fileSizes;
  final ValueChanged<SmbEntry> onTapEntry;
  final ValueChanged<SmbEntry> onToggleWatched;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    String keyOf(SmbEntry e) =>
        e.isDirectory ? '' : 'smb:$serverId/$share/${e.path}';
    final watched = sg.watchedCount(entries, watchedKeys, keyOf);
    final total = entries.length;
    final headerLabel = (seasonName != null && seasonName!.isNotEmpty)
        ? '${sg.seasonHeader(season)} · $seasonName'
        : sg.seasonHeader(season);
    final seasonData = cachedMeta?.seasons[season];

    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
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
            SeasonProgressRing(
              watched: watched,
              total: total,
              size: 28,
              strokeWidth: 2.5,
            ),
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
        children: [
          for (final entry in entries) _SmbEpisodeTile(
            entry: entry,
            episode: _episodeForEntry(entry, seasonData),
            serverId: serverId,
            share: share,
            watched: watchedKeys.contains(keyOf(entry)),
            onTap: () => onTapEntry(entry),
            onToggleWatched: () => onToggleWatched(entry),
            seasonOverride: season,
            posterUrl: posterUrlOf(cachedMeta),
            resumeProgress: ResumeProgressHelper.progressFor(
                keyOf(entry), resumePositionsMs, durationsMs,
                fallbackDurationMs: _episodeFallbackDurationMs(entry, seasonData)),
            effectiveSize: fileSizes[entry.path],
          ),
        ],
      ),
    );
  }

  TmdEpisode? _episodeForEntry(SmbEntry entry, TmdSeason? seasonData) {
    if (seasonData == null) return null;
    final parsed = ParsedFileName.parse(entry.name);
    if (!parsed.isEpisode) return null;
    final ep = seasonData.episode(parsed.episode);
    if (ep != null) return ep;
    // Anime bracket numbering ([01]/[02]) - `parsed.season` is 0, so the
    // expansion is grouped under season 0 but the TMDB data was fetched
    // for the actual season (e.g. 1). Fall back to scanning cachedMeta's
    // seasons for the episode number.
    final meta = cachedMeta;
    if (meta == null) return null;
    for (final s in meta.seasons.values) {
      final found = s.episode(parsed.episode);
      if (found != null) return found;
    }
    return null;
  }

  /// Returns the TMDB episode runtime (in ms) for [entry] if available,
  /// using [seasonData] as the primary source. Used as fallback duration
  /// when ContinueWatchingStore has zero duration.
  int? _episodeFallbackDurationMs(SmbEntry entry, TmdSeason? seasonData) {
    final parsed = ParsedFileName.parse(entry.name);
    if (!parsed.isEpisode) return null;
    final episode = seasonData?.episode(parsed.episode) ?? _episodeForEntry(entry, seasonData);
    if (episode?.runtimeMinutes != null) {
      return episode!.runtimeMinutes! * 60 * 1000;
    }
    return null;
  }
}

/// An episode tile for the SMB series folder view - shows a still thumbnail,
/// SxxExx badge, episode name, and optional rating + overview.
class _SmbEpisodeTile extends StatelessWidget {
  const _SmbEpisodeTile({
    required this.entry,
    required this.serverId,
    required this.share,
    required this.onTap,
    required this.onToggleWatched,
    this.episode,
    this.watched = false,
    this.seasonOverride,
    this.resumeProgress,
    this.effectiveSize,
    this.posterUrl,
  });

  final SmbEntry entry;
  final TmdEpisode? episode;
  final String serverId;
  final String share;
  final VoidCallback onTap;
  final VoidCallback onToggleWatched;
  final bool watched;
  final double? resumeProgress;

  /// When set, overrides the parsed season in the SxxExx badge
  /// (e.g. folderSeason from TMDB season-name matching).
  final int? seasonOverride;

  /// Background-fetched file size (bytes), overriding entry.size which is 0
  /// when the native listing skipped per-file length() for performance.
  final int? effectiveSize;

  /// The show's poster, used when an episode has no still of its own.
  ///
  /// A movie-part row has no episode at all, so there is no still to show and
  /// the row used to render a bare icon (issue #47).
  final String? posterUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final parsed = ParsedFileName.parse(entry.name);
    final stillUrl = episode?.stillUrl();

    // Was `Image.network`; EpisodeStillThumb goes through CachedImage, so this
    // row now shares the permanent disk image cache with every other screen.
    // Offline there is no TMDB name, and `parsed.title` is the SHOW name for
    // "Dark.S01E05.mkv" - so every row used to read "Dark".
    final rowTitle = episodeRowTitle(
      parsed: parsed,
      fileName: entry.name,
      tmdbName: episode?.nameLabel,
    );
    final tile = EpisodeRow(
      watched: watched,
      thumbBuilder: (size) => EpisodeStillThumb(
        stillUrl: stillUrl,
        posterUrl: posterUrl,
        fallbackIcon: _episodeIcon(colorScheme, parsed),
        size: size,
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (parsed.isEpisode)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(
                    'S${(seasonOverride ?? parsed.season).toString().padLeft(2, '0')}E${parsed.episode.toString().padLeft(2, '0')}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              if (parsed.isEpisode) const SizedBox(width: 6),
              Expanded(
                child: Text(
                  rowTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          if (_SmbTile.sizeLabel(effectiveSize ?? entry.size).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                _SmbTile.sizeLabel(effectiveSize ?? entry.size),
                style: theme.textTheme.bodySmall?.copyWith(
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
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (episode != null && episode!.voteAverage > 0)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.star, size: 12, color: Colors.amber),
                  const SizedBox(width: 2),
                  Text(
                    episode!.voteAverage.toStringAsFixed(1),
                    style: TextStyle(
                      fontSize: 11,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          if (watched)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.check_circle, color: Colors.green, size: 20),
            ),
          IconButton(
            tooltip: watched ? 'Mark as unwatched' : 'Mark as watched',
            icon: Icon(
              watched ? Icons.check_circle : Icons.check_circle_outline,
              color: watched
                  ? Colors.green.shade400
                  : colorScheme.onSurfaceVariant,
              size: 22,
            ),
            onPressed: onToggleWatched,
          ),
        ],
      ),
      onTap: onTap,
    );

    return tile;
  }

  static Widget _episodeIcon(ColorScheme colorScheme, ParsedFileName parsed) {
    return Icon(
      parsed.isEpisode ? Icons.movie_outlined : Icons.play_circle_outline,
      color: colorScheme.secondary,
    );
  }
}

/// Horizontal scrollable cast row (reused from tmd_details_screen.dart).
class _CastRow extends StatelessWidget {
  const _CastRow({required this.cast});
  final List<TmdCastMember> cast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Cast',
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
                          ? Image.network(
                              member.profileUrl()!,
                              width: 72,
                              height: 72,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  _avatarFallback(colorScheme, member.name),
                            )
                          : _avatarFallback(colorScheme, member.name),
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
                          color: colorScheme.onSurfaceVariant,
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
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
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

/// Rating badge (copied from tmd_details_screen.dart).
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

/// Fact chip for genres (copied from tmd_details_screen.dart).
class _FactChip extends StatelessWidget {
  const _FactChip({required this.label});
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

/// Manual search dialog for picking the right TMDB entry (series folder fix match).
class _SearchDialog extends StatefulWidget {
  const _SearchDialog({this.initialQuery, this.initialYear, this.initialKind});

  final String? initialQuery;
  final int? initialYear;
  final TmdKind? initialKind;

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  final _controller = TextEditingController();
  final _api = TmdApi();

  List<TmdMovie>? _results;
  bool _searching = false;
  bool _noKey = false;
  String? _error;
  late TmdKind _kind;

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initialQuery ?? '';
    _kind = widget.initialKind ?? TmdKind.tv;
    if (_controller.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _search();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _controller.text.trim();
    if (query.isEmpty) return;
    final key = await _api.effectiveApiKey();
    if (!mounted) return;
    if (key.isEmpty) {
      setState(() {
        _searching = false;
        _results = null;
        _noKey = true;
      });
      return;
    }
    setState(() {
      _searching = true;
      _results = null;
      _error = null;
      _noKey = false;
    });
    try {
      final primary = await _api.search(
        query,
        year: widget.initialYear,
        kind: _kind,
      );
      final fallbackKind = _kind == TmdKind.tv ? TmdKind.movie : TmdKind.tv;
      final fallback = await _api.search(query, kind: fallbackKind);
      final results = <TmdMovie>[...primary, ...fallback];
      final seen = <int>{};
      results.removeWhere((m) => !seen.add(m.id));
      if (!mounted) return;
      setState(() => _results = results);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = AppLocalizations.of(context).smbSearchFailed('$e'));
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return AlertDialog(
      title: const Text('Get Info'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // TvTextField on TV so the D-pad can select the field and OK opens
            // the IME (a plain autofocus TextField traps the arrows on TV).
            TvTextField(
              controller: _controller,
              autofocus: !isTvMode(context),
              onSubmitted: (_) => _search(),
              decoration: const InputDecoration(
                hintText: 'Search title',
                prefixIcon: Icon(Icons.search),
              ),
            ),
            const SizedBox(height: 8),
            SegmentedButton<TmdKind>(
              segments: const [
                ButtonSegment(value: TmdKind.tv, label: Text('TV Series')),
                ButtonSegment(value: TmdKind.movie, label: Text('Movie')),
              ],
              selected: {_kind},
              onSelectionChanged: (sel) => setState(() => _kind = sel.first),
            ),
            const SizedBox(height: 8),
            if (_searching)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_noKey)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Search is unavailable right now. Try again in a moment.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Search failed. Try again in a moment.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colorScheme.error),
                ),
              )
            else if (_results != null)
              if (_results!.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No results. Try a different title.'),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _results!.length,
                    itemBuilder: (context, index) {
                      final movie = _results![index];
                      return ListTile(
                        leading: movie.posterUrl(width: 92) != null
                            ? Image.network(
                                movie.posterUrl(width: 92)!,
                                width: 36,
                                height: 54,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    const Icon(Icons.movie),
                              )
                            : const Icon(Icons.movie),
                        title: Text(movie.title),
                        subtitle: Text(
                          [
                            if (movie.kind == TmdKind.tv) 'TV Series',
                            if (movie.year != null) '${movie.year}',
                            if (movie.voteAverage > 0)
                              movie.voteAverage.toStringAsFixed(1),
                          ].join('  ·  '),
                        ),
                        onTap: () => Navigator.of(context).pop(movie),
                      );
                    },
                  ),
                ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _ServerFormDialog extends StatefulWidget {
  const _ServerFormDialog({
    this.existing,
    this.initialHost,
    this.initialName,
    this.onSave,
  });

  final SmbServer? existing;
  final String? initialHost;
  final String? initialName;
  final VoidCallback? onSave;

  @override
  State<_ServerFormDialog> createState() => _ServerFormDialogState();
}

class _ServerFormDialogState extends State<_ServerFormDialog> {
  static final SmbClient _smb = SmbClient.instance;

  late final TextEditingController _name;
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late final TextEditingController _domain;
  late final TextEditingController _alt;
  late bool _guest;
  bool _testing = false;
  String? _resultMessage;
  bool? _resultSuccess;

  @override
  void initState() {
    super.initState();
    final s = widget.existing;
    _name = TextEditingController(text: s?.name ?? widget.initialName ?? '');
    _host = TextEditingController(text: s?.host ?? widget.initialHost ?? '');
    _port = TextEditingController(
        text: (s?.port ?? 445).toString());
    _username = TextEditingController(text: s?.username ?? '');
    _password = TextEditingController(text: '');
    _domain = TextEditingController(text: s?.domain ?? '');
    _alt = TextEditingController(text: '');
    _guest = s?.anonymous ?? false;
    if (s != null) {
      ServerAltStore.altFor('smb', s.id).then((a) {
        if (mounted) _alt.text = a ?? '';
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _host.dispose();
    _port.dispose();
    _username.dispose();
    _password.dispose();
    _domain.dispose();
    _alt.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _resultMessage = null;
    });
    final result = await _smb.testConnection(
      host: _host.text.trim(),
      port: int.tryParse(_port.text.trim()) ?? 445,
      username: _username.text.trim(),
      password: _password.text,
      domain: _domain.text.trim(),
      anonymous: _guest,
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _resultSuccess = result.ok;
      _resultMessage = result.ok
          ? AppLocalizations.of(context).smbConnected
          : AppLocalizations.of(context).smbTestFailed(
              result.error ?? AppLocalizations.of(context).smbUnknownError);
    });
  }

  Future<void> _save() async {
    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() {
        _resultSuccess = false;
        _resultMessage = 'Host is required';
      });
      return;
    }
    try {
      final saved = await _smb.saveServer(
        id: widget.existing?.id,
        name: _name.text.trim(),
        host: host,
        port: int.tryParse(_port.text.trim()) ?? 445,
        username: _username.text.trim(),
        password: _password.text,
        domain: _domain.text.trim(),
        anonymous: _guest,
      );
      await ServerAltStore.setAlt('smb', saved.id, _alt.text);
      widget.onSave?.call();
      if (mounted) Navigator.of(context).pop();
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _resultSuccess = false;
        _resultMessage = e.message ?? 'Save failed';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return serverDialog(
      title: ServerDialogTitle(
        icon: widget.existing == null ? Icons.add_link : Icons.dns_outlined,
        title: widget.existing == null ? 'Add server' : 'Edit server',
        subtitle: 'SMB / network share',
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TvTextField(
                      controller: _name,
                      textInputAction: TextInputAction.next,
                      decoration: serverFieldDecoration(
                        context,
                        label: AppLocalizations.of(context).smbName,
                        hint: AppLocalizations.of(context).smbNameHint,
                        icon: Icons.badge_outlined,
                        optional: true,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: TvTextField(
                            controller: _host,
                            autocorrect: false,
                            enableSuggestions: false,
                            textInputAction: TextInputAction.next,
                            decoration: serverFieldDecoration(
                              context,
                              label: AppLocalizations.of(context).smbHost,
                              hint: AppLocalizations.of(context).smbHostHint,
                              icon: Icons.lan_outlined,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          flex: 2,
                          child: TvTextField(
                            controller: _port,
                            keyboardType: TextInputType.number,
                            textInputAction:
                                _guest ? TextInputAction.done : TextInputAction.next,
                            decoration: serverFieldDecoration(
                              context,
                              label: AppLocalizations.of(context).smbPort,
                              hint: '445',
                              icon: Icons.settings_ethernet,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TvTextField(
                      controller: _alt,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.next,
                      decoration: serverFieldDecoration(
                        context,
                        label: AppLocalizations.of(context).serverAlternateUrl,
                        hint: AppLocalizations.of(context).smbAltHint,
                        icon: Icons.swap_horiz_outlined,
                        optional: true,
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: const EdgeInsets.only(top: 4),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                      activeThumbColor: theme.colorScheme.primary,
                      title: const Text('Guest - no username/password',
                          style: TextStyle(fontSize: 14)),
                      value: _guest,
                      onChanged: (v) => setState(() => _guest = v),
                    ),
                    if (!_guest) ...[
                      const SizedBox(height: 2),
                      TvTextField(
                        controller: _username,
                        autofillHints: const [AutofillHints.username],
                        textInputAction: TextInputAction.next,
                        decoration: serverFieldDecoration(
                          context,
                          label: 'Username',
                          hint: 'admin',
                          icon: Icons.person_outline,
                        ),
                      ),
                      const SizedBox(height: 14),
                      ServerPasswordField(
                        icon: Icons.lock_outline,
                        controller: _password,
                        label: widget.existing?.hasPassword ?? false
                            ? 'Password (leave empty to keep)'
                            : 'Password',
                        hint: '••••••••',
                      ),
                      const SizedBox(height: 14),
                      TvTextField(
                        controller: _domain,
                        textInputAction: TextInputAction.done,
                        decoration: serverFieldDecoration(
                          context,
                          label: 'Domain',
                          hint: 'WORKGROUP',
                          icon: Icons.account_tree_outlined,
                          optional: true,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_resultMessage != null)
              ServerResultBanner(
                success: _resultSuccess == true,
                message: _resultMessage!,
                margin: const EdgeInsets.fromLTRB(0, 12, 0, 0),
              ),
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: theme.colorScheme.outline),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: _testing ? null : _test,
          icon: _testing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.wifi_tethering, size: 16),
          label: const Text('Test'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: _save,
          icon: const Icon(Icons.check_rounded, size: 16),
          label: const Text('Save'),
        ),
      ],
    );
  }
}
