import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/http_header_list.dart';

import '../models/video_item.dart';
import '../services/browser_view_store.dart';
import '../services/folder_scanner.dart';
import '../services/library_folders.dart';
import '../services/tmdb_client.dart';
import '../services/tmdb_prefetch_queue.dart';
import '../services/playlist_resolver.dart';
import '../services/resume_progress_helper.dart';
import '../services/server_alt_store.dart';
import '../services/watched_store.dart';
import '../services/webdav_client.dart';
import '../utils/file_info_extractor.dart';
import '../widgets/browser_entry_card.dart';
import '../widgets/browser_view_menu.dart';
import '../widgets/server_form_kit.dart';
import '../widgets/tv_overscan.dart';
import '../widgets/tv_text_field.dart';
import '../widgets/episode_row.dart';
import '../widgets/tv_tile.dart';
import 'tmd_details_screen.dart';
import '../l10n/app_localizations.dart';

enum _WebDavProtocol { http, https }

/// Percent-encodes each path segment of a WebDAV file path so playback URLs
/// survive filenames with spaces, `#`, `%`, `?`, or non-ASCII characters
/// (a raw `#` would otherwise truncate the URL as a fragment).
String _encodePath(String path) =>
    path.split('/').map(Uri.encodeComponent).join('/');

/// WebDAV browser: saved servers -> folders -> videos. Playback streams the
/// plain HTTP file URL to the player with the server's Basic auth header.
class WebDavScreen extends StatefulWidget {
  const WebDavScreen({super.key});

  @override
  State<WebDavScreen> createState() => _WebDavScreenState();
}

class _WebDavScreenState extends State<WebDavScreen> {
  static final WebDavClient _webdav = WebDavClient.instance;
  static final _epPattern = RegExp(
      r'\b(?:S\d{1,2}E\d{1,2}|\d{1,2}x\d{1,3}|E(?:P)?\d{1,3})\b|\[(\d{1,3})\]',
      caseSensitive: false);

  /// Whether [old] is a child of [root] in the WebDAV path hierarchy.
  static bool _isChildOfRoot(LibraryFolder old, LibraryFolder root) {
    if (old.source != LibraryFolderSource.webdav) return false;
    if (old.networkServerId != root.networkServerId) return false;
    final rootNp = root.networkPath ?? '';
    final oldNp = old.networkPath ?? '';
    if (rootNp.isEmpty || rootNp == '/') return oldNp.isNotEmpty && oldNp != '/';
    return oldNp.startsWith('$rootNp/') && oldNp.length > rootNp.length + 1;
  }

  List<WebDavServer> _servers = const [];
  WebDavServer? _browsing;
  String _path = '/';
  List<WebDavEntry> _entries = const [];
  bool _loading = true;
  String? _error;
  bool _isSeriesFolder = false;
  TmdMeta? _seriesMeta;

  /// Watched marks for the current folder, keyed by the same stable resume
  /// key each video uses for playback (so the player's auto-mark on completion
  /// and a manual toggle here stay consistent).
  Set<String> _watchedKeys = {};

  Map<String, int> _resumePositionsMs = {};
  Map<String, int> _durationsMs = {};

  bool get _atBrowseRoot => _browsing == null || _path == '/';

  @override
  void initState() {
    super.initState();
    TmdService.instance.addListener(_onMetadataChanged);
    _loadServers();
  }

  /// Bounds + defers the speculative per-entry lookups on folder open.
  final TmdbPrefetchQueue _prefetchQueue = TmdbPrefetchQueue();

  @override
  void dispose() {
    _prefetchQueue.dispose();
    TmdService.instance.removeListener(_onMetadataChanged);
    super.dispose();
  }

  void _onMetadataChanged() {
    if (mounted) setState(() {});
  }

  String _watchedKeyFor(WebDavEntry entry) {
    final server = _browsing;
    if (server == null || entry.isDirectory) return '';
    return 'webdav_${server.id}${entry.path}';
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

  Future<void> _toggleWatched(WebDavEntry entry) async {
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

  Future<void> _loadServers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final servers = await _webdav.listServers();
      if (!mounted) return;
      setState(() {
        _servers = servers;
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

  Future<void> _openServer(WebDavServer server) async {
    setState(() {
      _browsing = server;
      _path = '/';
      _loading = true;
      _error = null;
    });
    await _loadDirectory('/');
  }

  Future<void> _loadDirectory(String path) async {
    final server = _browsing;
    if (server == null) return;
    setState(() {
      _loading = true;
      _error = null;
      _isSeriesFolder = false;
    });
    try {
      final res = await _webdav.withAltFailover(
        server,
        () => _webdav.listDirectory(server.id, path),
      );
      if (!mounted) return;
      final entries = res.value;
      setState(() {
        _browsing = res.server; // re-pointed to the alt URL on failover
        _path = path;
        _entries = entries;
        _loading = false;
      });
      _prefetchTmdbMeta(entries);
      _detectAndLoadSeriesFolder(entries);
      await _refreshWatched();
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message ?? 'Something went wrong';
          _loading = false;
        });
      }
    }
  }

  Future<void> _onRefresh() async {
    final server = _browsing;
    if (server == null) return;
    await _webdav.invalidateListingCache(url: server.url);
    await _loadDirectory(_path);
  }

  /// Best-effort TMDB prefetch for the current folder's video files.  ///
  /// Bounded + deferred, and cancelled on folder change. This used to fire one
  /// lookup per listed entry, unbounded and immediately, which starved the
  /// raster pipeline hard enough on iOS to delay the NEXT screen's first frame
  /// by up to 60s (see [TmdbPrefetchQueue]).
  void _prefetchTmdbMeta(List<WebDavEntry> entries) {
    final server = _browsing;
    if (server == null) return;
    final service = TmdService.instance;
    _prefetchQueue.reset();
    final gen = _prefetchQueue.generation;
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      final video = VideoItem(
        id: 'webdav_${server.id}${entry.path}',
        title: entry.name,
        uri: '',
        resumeKey: 'webdav_${server.id}${entry.path}',
        duration: Duration.zero,
        sizeBytes: entry.size,
      );
      _prefetchQueue.add(gen, () async => service.resolve(video));
    }
  }

  int? _firstCachedSeason([TmdMeta? meta]) {
    final seasons = (meta ?? _seriesMeta)?.seasons.keys;
    if (seasons == null || seasons.isEmpty) return null;
    return seasons.first;
  }

  int _seasonOf(WebDavEntry entry, [TmdMeta? meta]) {
    final parsed = ParsedFileName.parse(entry.name);
    final current = meta ?? _seriesMeta;
    return parsed.seasonWithFallback(
      current?.folderSeason,
      firstAvailableSeason: _firstCachedSeason(current),
    );
  }

  /// Detect TV series folder + fetch TMDB header metadata.
  Future<void> _detectAndLoadSeriesFolder(List<WebDavEntry> entries) async {
    final server = _browsing;
    if (server == null) return;
    final videos = entries.where((e) => !e.isDirectory).toList();
    if (videos.isEmpty) return;
    final episodes = videos
        .where((e) => ParsedFileName.parse(e.name).isEpisode || _epPattern.hasMatch(e.name))
        .toList();
    if (episodes.isEmpty) return;
    // Only trigger series view for ≥2 episodes (same as SMB screen).
    if (episodes.length < 2) return;
    final cleanPath = _path.replaceAll(RegExp(r'/+$'), '');
    final folderName = cleanPath.isEmpty
        ? server.name
        : cleanPath.split('/').where((s) => s.isNotEmpty).last;
    final metadataKey = 'webdav_folder:${server.id}$cleanPath';
    final service = TmdService.instance;
    await service.ensureLoaded();
    final meta = service.metaFor(metadataKey) ??
        await service.resolveFolder(
          metadataKey,
          folderName,
          yearHint: ParsedFileName.yearFromNames(
            videos.map((e) => e.name),
          ),
          fileNames: videos.map((e) => e.name).toList(),
        );
    if (meta == null || !mounted) return;
    setState(() {
      _isSeriesFolder = true;
      _seriesMeta = meta;
    });
    await service.detailsFor(metadataKey);
    if (!mounted) return;
    final seasonsNeeded = <int>{};
    for (final e in episodes) {
      final parsed = ParsedFileName.parse(e.name);
      if (parsed.hasExplicitSeason) {
        seasonsNeeded.add(parsed.season);
      } else if (parsed.season > 0) {
        seasonsNeeded.add(parsed.season);
      }
    }
    if (meta.folderSeason != null) seasonsNeeded.add(meta.folderSeason!);
    // Anime bracket numbering - default to season 1.
    if (seasonsNeeded.isEmpty && episodes.isNotEmpty) {
      seasonsNeeded.add(1);
    }
    for (final season in seasonsNeeded) {
      await service.seasonFor(metadataKey, season);
      if (!mounted) return;
    }
    if (mounted) {
      // Read the latest meta from the cache (each seasonFor replaces it with a
      // fresh object; the reference captured earlier is stale).
      setState(() {
        _seriesMeta = service.metaFor(metadataKey) ?? meta;
      });
    }
  }

  /// The TMDB episode matching a file row, or null (movie / no series data /
  /// not an episode). Resolves through the folder-level series meta (which
  /// carries the fetched seasons) with the anime `[01]`-bracket fallback.
  TmdEpisode? _episodeFor(WebDavEntry entry) {
    final meta = _seriesMeta;
    if (meta == null || entry.isDirectory) return null;
    final parsed = ParsedFileName.parse(entry.name);
    if (!parsed.isEpisode) return null;
    final season = _seasonOf(entry, meta);
    return meta.seasons[season]?.episode(parsed.episode);
  }

  Future<void> _openEntry(WebDavEntry entry) async {
    if (entry.isDirectory) {
      await _loadDirectory(entry.path);
      return;
    }
    final server = _browsing;
    if (server == null) return;

    Map<String, String> requestHeaders = const {};
    try {
      requestHeaders = await _webdav.requestHeaders(server.id);
    } on PlatformException {
      requestHeaders = const {};
    }
    if (!mounted) return;

    final base = server.url.replaceAll(RegExp(r'/+$'), '');

    // STRM pointer / M3U playlist entries resolve to a URL and play directly.
    if (await PlaylistResolver.maybeOpen(
      context: context,
      name: entry.name,
      selfRef: '$base${_encodePath(entry.path)}',
      baseForRelative:
          '$base${_encodePath(PlaylistResolver.dirOf(entry.path))}/',
      resumeKeyPrefix: 'webdav_${server.id}',
      fetchTextAt: (ref) async => PlaylistResolver.decodeText(
          await _webdav.fetchUrl(serverId: server.id, url: ref)),
      play: (item) => PlaylistResolver.playResolved(context, item),
      httpHeaders: requestHeaders,
      allowSelfSigned: server.allowSelfSigned,
    )) {
      return;
    }
    if (!mounted) return;
    // Playlist = every video in this folder; used to find the tapped entry.
    final videos = _entries.where((e) => !e.isDirectory).toList();
    final playlist = [
      for (final v in videos)
        () {
          final fi = extractFileInfo(v.name);
          return VideoItem(
            id: 'webdav_${server.id}${v.path}',
            title: v.name,
            uri: '$base${_encodePath(v.path)}',
            // WebDAV URLs are stable across sessions; key resume on them.
            resumeKey: 'webdav_${server.id}${v.path}',
            duration: Duration.zero,
            sizeBytes: v.size,
            httpHeaders: requestHeaders,
            allowSelfSigned: server.allowSelfSigned,
            webdavServerId: server.id,
            videoCodec: fi.videoCodec,
            audioCodec: fi.audioCodec,
            audioChannels: fi.audioChannels,
      audioLanguage: fi.audioLanguage,
            resolution: fi.resolution,
      fps: fi.fps,
            hdrHint: fi.hdrHint,
          );
        }(),
    ];
    final playIndex = playlist.indexWhere((item) => item.title == entry.name);
    if (playIndex < 0 || playlist.isEmpty) return;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TmdDetailsScreen(
          video: playlist[playIndex],
          parentMetadataKey: _isSeriesFolder
              ? 'webdav_folder:${server.id}${_path.replaceAll(RegExp(r'/+$'), '')}'
              : null,
        ),
      ),
    );
    _refreshResumes();
  }

  Future<void> _goUp() async {
    if (_browsing == null) {
      Navigator.of(context).pop();
      return;
    }
    if (_path != '/') {
      final trimmed = _path.replaceAll(RegExp(r'/+$'), '');
      final slash = trimmed.lastIndexOf('/');
      await _loadDirectory(slash <= 0 ? '/' : trimmed.substring(0, slash));
    } else {
      setState(() {
        _browsing = null;
        _path = '/';
        _loading = false;
      });
      await _loadServers();
    }
  }

  Future<void> _bookmarkCurrentFolder() async {
    final server = _browsing;
    if (server == null || _atBrowseRoot) return;
    final cleanPath = _path.replaceAll(RegExp(r'/+$'), '');
    final folderName = cleanPath.split('/').last;
    final id = 'webdav_${server.id}_${cleanPath.hashCode}';

    // Check auto-expand.
    final autoExpand = await LibraryFoldersStore.isAutoExpandEnabled();
    if (autoExpand && _entries.isNotEmpty) {
      // Deep scan: recursively traverse subdirectories (up to 5 levels).
      final rootFolder = LibraryFolder(
        id: id,
        name: folderName,
        path: 'webdav:${server.id}$cleanPath',
        addedAt: DateTime.now(),
        source: LibraryFolderSource.webdav,
        networkServerId: server.id,
        networkPath: cleanPath,
        networkLabel: server.name,
      );
      final scanDepth = await FolderScanner.savedScanDepth();
      final scanner = FolderScanner(maxDepth: scanDepth);
      final expanded = await scanner.scan(rootFolder);
      if (expanded.isNotEmpty) {
        final expandedNames = expanded.map((e) => e.name).toSet();
        final existing = await LibraryFoldersStore.load();
        for (final old in existing) {
          if (old.parentId == id ||
              expandedNames.contains(old.name) ||
              _isChildOfRoot(old, rootFolder)) {
            await LibraryFoldersStore.remove(old.id);
          }
        }
        await LibraryFoldersStore.bulkAdd(expanded);
        await LibraryFoldersStore.saveScanRoot(rootFolder);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                AppLocalizations.of(context).webdavBookmarkedExpanded(
                    folderName, expanded.length, server.name),
              ),
            ),
          );
        }
        return;
      }
    }

    // Fallback: single card.
    final folder = LibraryFolder(
      id: id,
      name: folderName,
      path: 'webdav:${server.id}$cleanPath',
      addedAt: DateTime.now(),
      source: LibraryFolderSource.webdav,
      networkServerId: server.id,
      networkPath: cleanPath,
      networkLabel: server.name,
      yearHint: ParsedFileName.yearFromNames(
        _entries.map((e) => e.name),
      ),
    );
    await LibraryFoldersStore.add(folder);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)
                .webdavBookmarkAdded(folderName, server.name),
          ),
        ),
      );
    }
  }

  void _addServer() => _showServerDialog();

  void _editServer(WebDavServer server) => _showServerDialog(existing: server);

  Future<void> _deleteServer(WebDavServer server) async {
    await _webdav.deleteServer(server.id);
    await ServerAltStore.removeFor('webdav', server.id);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(
      SnackBar(
        content: Text(
          AppLocalizations.of(context).folderRemoved(server.name),
        ),
      ),
    );
    _loadServers();
  }

  void _showServerDialog({WebDavServer? existing}) {
    showDialog<void>(
      context: context,
      builder: (_) =>
          _ServerFormDialog(existing: existing, onSave: () => _loadServers()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final browsing = _browsing;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _goUp();
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text(browsing == null ? 'WebDAV' : _breadcrumbTitle(browsing)),
        leading: browsing != null
            ? IconButton(
                tooltip: 'Up',
                icon: const Icon(Icons.arrow_back),
                onPressed: _goUp,
              )
            : null,
        actions: [
          if (browsing != null && !_atBrowseRoot)
            IconButton(
              tooltip: AppLocalizations.of(context).webdavBookmarkHome,
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: _bookmarkCurrentFolder,
            ),
          if (browsing != null)
            IconButton(
              tooltip: AppLocalizations.of(context).webdavServerList,
              icon: const Icon(Icons.dns_outlined),
              onPressed: () => setState(() {
                _browsing = null;
                _path = '/';
                _loading = false;
              }),
            ),
          if (browsing != null)
            const BrowserViewMenu(),
        ],
      ),
      floatingActionButton: browsing == null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FloatingActionButton(
                  heroTag: 'webdav_refresh',
                  onPressed: _loadServers,
                  tooltip: 'Refresh',
                  child: const Icon(Icons.refresh),
                ),
                SizedBox(height: 12),
                FloatingActionButton(
                  heroTag: 'webdav_add',
                  onPressed: _addServer,
                  tooltip: AppLocalizations.of(context).webdavAddServer,
                  child: const Icon(Icons.add),
                ),
              ],
            )
          : null,
      body: TvOverscan(child: _body(context)),
    ),
    );
  }

  String _breadcrumbTitle(WebDavServer server) {
    if (_path == '/') return server.name;
    final folder = _path.replaceAll(RegExp(r'/+$'), '').split('/').last;
    return '${server.name} / $folder';
  }

  Widget _body(BuildContext context) {
    if (_loading) return Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_outlined, size: 64),
              SizedBox(height: 16),
              Text(
                AppLocalizations.of(context).genericError(_error!),
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              SizedBox(height: 16),
              FilledButton(
                onPressed: _atBrowseRoot ? _loadServers : _goUp,
                child: Text(AppLocalizations.of(context).commonRetry),
              ),
            ],
          ),
        ),
      );
    }
    if (_browsing == null) return _serverList(context);
    if (_entries.isEmpty) {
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
                    AppLocalizations.of(context).commonNothingHere,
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
    return RefreshIndicator(
      onRefresh: _onRefresh,
      child: ListenableBuilder(
        listenable: BrowserViewStore.instance,
        builder: (context, _) => BrowserViewStore.instance.isGrid
            ? _entryGrid(context)
            : ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: _entries.length,
                itemBuilder: (context, index) {
                  final entry = _entries[index];
                  final server = _browsing;
                  final meta = entry.isDirectory || server == null
                      ? null
                      : TmdService.instance
                          .metaFor('webdav_${server.id}${entry.path}');
                  return _WebDavTile(
                    entry: entry,
                    tmdbMeta: meta,
                    episode: _episodeFor(entry),
                    watched: !entry.isDirectory &&
                        _watchedKeys.contains(_watchedKeyFor(entry)),
                    onToggleWatched:
                        entry.isDirectory ? null : () => _toggleWatched(entry),
                    onTap: () => _openEntry(entry),
                    resumeProgress: ResumeProgressHelper.progressFor(
                        _watchedKeyFor(entry), _resumePositionsMs, _durationsMs),
                  );
                },
              ),
      ),
    );
  }

  /// The Grid view of the same folder: one tile per folder and per file.
  Widget _entryGrid(BuildContext context) {
    return BrowserEntryGrid(
      itemCount: _entries.length,
      itemBuilder: (context, index) {
        final entry = _entries[index];
        final server = _browsing;
        final meta = entry.isDirectory || server == null
            ? null
            : TmdService.instance.metaFor('webdav_${server.id}${entry.path}');
        final episode = _episodeFor(entry);
        final parsed = ParsedFileName.parse(entry.name);
        final code = parsed.isEpisode
            ? 'S${parsed.season.toString().padLeft(2, '0')}'
                'E${parsed.episode.toString().padLeft(2, '0')}'
            : '';
        final subtitle = [
          code,
          _WebDavTile.sizeLabel(entry.size),
        ].where((s) => s.isNotEmpty).join(' · ');
        final title = entry.isDirectory
            ? entry.name
            : (episode?.nameLabel.isNotEmpty == true
                ? episode!.nameLabel
                : meta?.movie.title.isNotEmpty == true
                    ? meta!.movie.title
                    : entry.name);
        return BrowserEntryCard(
          title: title,
          subtitle: subtitle,
          artworkUrl: entry.isDirectory
              ? null
              : (episode?.stillUrl() ??
                  meta?.movie.backdropUrl(width: 780) ??
                  posterUrlOf(meta)),
          fallbackIcon: entry.isDirectory
              ? Icons.folder
              : (parsed.isEpisode
                  ? Icons.movie_outlined
                  : Icons.play_circle_outline),
          fallbackColor: entry.isDirectory
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.secondary,
          watched: !entry.isDirectory &&
              _watchedKeys.contains(_watchedKeyFor(entry)),
          onToggleWatched: entry.isDirectory ? null : () => _toggleWatched(entry),
          onTap: () => _openEntry(entry),
        );
      },
    );
  }

  Widget _serverList(BuildContext context) {
    if (_servers.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_outlined, size: 48, color: Colors.white38),
            SizedBox(height: 12),
              Text(
                AppLocalizations.of(context).commonNothingYet,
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
          const _SectionHeader('Saved servers'),
          for (final server in _servers)
            TvTile(
              leading: const Icon(Icons.cloud),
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
            ),
        ],
      ),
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

class _WebDavTile extends StatelessWidget {
  const _WebDavTile({
    required this.entry,
    required this.tmdbMeta,
    required this.onTap,
    this.episode,
    this.watched = false,
    this.onToggleWatched,
    this.resumeProgress,
  });

  final WebDavEntry entry;
  final TmdMeta? tmdbMeta;
  final VoidCallback onTap;
  final TmdEpisode? episode;
  final bool watched;
  final VoidCallback? onToggleWatched;
  final double? resumeProgress;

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

    final stillUrl = episode?.stillUrl();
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
          SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            parsed.isEpisode
                ? (episode?.nameLabel.isNotEmpty == true
                    ? episode!.nameLabel
                    : tmdbMeta?.movie.title.isNotEmpty == true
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
          SizedBox(width: 6),
          const Icon(Icons.star, size: 13, color: Colors.amber),
          SizedBox(width: 2),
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
        if (sizeLabel(entry.size).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              sizeLabel(entry.size),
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
      thumbBuilder: (size) => EpisodeStillThumb(
      stillUrl: stillUrl,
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
        ],
      ),
      onTap: onTap,
    );
  }
}


class _ServerFormDialog extends StatefulWidget {
  const _ServerFormDialog({this.existing, this.onSave});

  final WebDavServer? existing;
  final VoidCallback? onSave;

  @override
  State<_ServerFormDialog> createState() => _ServerFormDialogState();
}

class _ServerFormDialogState extends State<_ServerFormDialog> {
  static final WebDavClient _webdav = WebDavClient.instance;

  late final TextEditingController _name;
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _path;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late final TextEditingController _alt;
  late final TextEditingController _headers;
  late _WebDavProtocol _protocol;
  late bool _allowSelfSigned;
  bool _testing = false;
  String? _resultMessage;
  bool? _resultSuccess;

  bool get _isHttps => _protocol == _WebDavProtocol.https;

  @override
  void initState() {
    super.initState();
    final s = widget.existing;
    _name = TextEditingController(text: s?.name ?? '');
    _username = TextEditingController(text: s?.username ?? '');
    _password = TextEditingController(text: '');
    _alt = TextEditingController(text: '');
    _headers = TextEditingController(
      text: s == null ? '' : formatHttpHeaderList(s.extraHeaders),
    );
    _allowSelfSigned = s?.allowSelfSigned ?? false;
    if (s != null) {
      ServerAltStore.altFor('webdav', s.id).then((a) {
        if (mounted) _alt.text = a ?? '';
      });
    }

    // Prefill host/port/path from an existing server URL so editing stays
    // round-trip clean.
    final uri = s == null ? null : Uri.tryParse(s.url);
    if (uri != null && uri.host.isNotEmpty) {
      _protocol = uri.scheme == 'https'
          ? _WebDavProtocol.https
          : _WebDavProtocol.http;
      _host = TextEditingController(text: uri.host);
      _port = TextEditingController(
        text: (uri.hasPort ? uri.port : (_isHttps ? 443 : 80)).toString(),
      );
      final p = uri.path.isEmpty || uri.path == '/' ? '' : uri.path;
      _path = TextEditingController(text: p.replaceAll(RegExp(r'/+$'), ''));
    } else {
      _protocol = _WebDavProtocol.http;
      _host = TextEditingController();
      _port = TextEditingController();
      _path = TextEditingController();
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _host.dispose();
    _port.dispose();
    _path.dispose();
    _username.dispose();
    _password.dispose();
    _alt.dispose();
    _headers.dispose();
    super.dispose();
  }

  void _setProtocol(_WebDavProtocol p) {
    setState(() {
      // Fill the protocol's default port only when the field is empty (fresh
      // form) or still holds the other protocol's auto-default from a toggle,
      // so a typed custom port is preserved.
      final current = _port.text.trim();
      final staleDefault = p == _WebDavProtocol.http ? '8443' : '8080';
      _protocol = p;
      if (current.isEmpty || current == staleDefault) {
        _port.text = p == _WebDavProtocol.http ? '8080' : '8443';
      }
    });
  }

  String? _validate() {
    if (_host.text.trim().isEmpty) return 'Host is required';
    final port = int.tryParse(_port.text.trim());
    if (port == null || port < 1 || port > 65535) {
      return 'Enter a valid port (1–65535)';
    }
    return null;
  }

  /// Builds `scheme://host:port/path` from the split fields.
  String _composedUrl() {
    final scheme = _isHttps ? 'https' : 'http';
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim());
    final path = _path.text.trim();
    var url = port == null ? '$scheme://$host' : '$scheme://$host:$port';
    if (path.isNotEmpty && path != '/') {
      url += path.startsWith('/') ? path : '/$path';
    }
    return url.replaceAll(RegExp(r'/+$'), '');
  }

  Future<void> _test() async {
    final error = _validate();
    if (error != null) {
      setState(() {
        _resultSuccess = false;
        _resultMessage = error;
      });
      return;
    }
    setState(() {
      _testing = true;
      _resultMessage = null;
      _resultSuccess = null;
    });
    final result = await _webdav.testConnection(
      url: _composedUrl(),
      username: _username.text.trim(),
      password: _password.text,
      allowSelfSigned: _allowSelfSigned,
      extraHeaders: parseHttpHeaderList(_headers.text),
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _resultSuccess = result.ok;
      _resultMessage = result.ok
          ? 'Connected'
          : (result.error ?? 'Connection failed');
    });
  }

  Future<void> _save() async {
    final error = _validate();
    if (error != null) {
      setState(() {
        _resultSuccess = false;
        _resultMessage = error;
      });
      return;
    }
    try {
      final saved = await _webdav.saveServer(
        id: widget.existing?.id,
        name: _name.text.trim(),
        url: _composedUrl(),
        username: _username.text.trim(),
        password: _password.text,
        allowSelfSigned: _allowSelfSigned,
        extraHeaders: parseHttpHeaderList(_headers.text),
      );
      await ServerAltStore.setAlt('webdav', saved.id, _alt.text);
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
        title: widget.existing == null ? 'Add server' : AppLocalizations.of(context).webdavEditServer,
        subtitle: AppLocalizations.of(context).webdavServerName,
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
                        label: AppLocalizations.of(context).webdavServerName,
                        hint: 'e.g. Home NAS',
                        icon: Icons.badge_outlined,
                        optional: true,
                      ),
                    ),
                    SizedBox(height: 14),
                    // Protocol segmented choice.
                    Row(
                      children: [
                        Expanded(
                          child: _protocolChoice(
                            context,
                            icon: Icons.language,
                            label: 'HTTP',
                            selected: !_isHttps,
                            onTap: () => _setProtocol(_WebDavProtocol.http),
                          ),
                        ),
                        SizedBox(width: 10),
                        Expanded(
                          child: _protocolChoice(
                            context,
                            icon: Icons.lock_outline,
                            label: 'HTTPS',
                            selected: _isHttps,
                            onTap: () => _setProtocol(_WebDavProtocol.https),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 14),
                    TvTextField(
                      controller: _host,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.next,
                      decoration: serverFieldDecoration(
                        context,
                        label: AppLocalizations.of(context).webdavHost,
                        hint: '192.168.1.16 or nas.local',
                        icon: Icons.lan_outlined,
                      ),
                    ),
                    SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          child: TvTextField(
                            controller: _port,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.next,
                            decoration: serverFieldDecoration(
                              context,
                              label: AppLocalizations.of(context).webdavPort,
                              hint: '8080',
                              icon: Icons.settings_ethernet,
                            ),
                          ),
                        ),
                        SizedBox(width: 14),
                        Expanded(
                          flex: 3,
                          child: TvTextField(
                            controller: _path,
                            textInputAction: TextInputAction.next,
                            decoration: serverFieldDecoration(
                              context,
                              label: AppLocalizations.of(context).webdavPath,
                              hint: '/dav',
                              icon: Icons.folder_open_outlined,
                              optional: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 14),
                    TvTextField(
                      controller: _alt,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.next,
                      decoration: serverFieldDecoration(
                        context,
                        label: AppLocalizations.of(context).serverAlternateUrl,
                        hint: AppLocalizations.of(context).serverAltUrlHint,
                        icon: Icons.swap_horiz_outlined,
                        optional: true,
                      ),
                    ),
                    SizedBox(height: 14),
                    TvTextField(
                      controller: _username,
                      autofillHints: const [AutofillHints.username],
                      textInputAction: TextInputAction.next,
                      decoration: serverFieldDecoration(
                        context,
                        label: AppLocalizations.of(context).webdavUsername,
                        hint: 'admin',
                        icon: Icons.person_outline,
                        optional: true,
                      ),
                    ),
                    SizedBox(height: 14),
                    ServerPasswordField(
                      icon: Icons.lock_outline,
                      controller: _password,
                      label: widget.existing?.hasPassword ?? false
                          ? AppLocalizations.of(context).webdavPasswordKeep
                          : AppLocalizations.of(context).webdavPassword,
                      hint: '••••••••',
                    ),
                    if (!_isHttps &&
                        (_username.text.trim().isNotEmpty ||
                            _password.text.isNotEmpty))
                      ServerResultBanner(
                        success: false,
                        margin: const EdgeInsets.only(top: 10),
                        message: AppLocalizations.of(context).serverHttpsInsecure,
                      ),
                    if (_isHttps)
                      SwitchListTile(
                        contentPadding: const EdgeInsets.only(top: 4),
                        controlAffinity: ListTileControlAffinity.leading,
                        dense: true,
                        activeThumbColor: theme.colorScheme.primary,
                        title: Text(
              AppLocalizations.of(context).webdavSelfSigned,
                            style: TextStyle(fontSize: 14)),
                        subtitle: Text(
                          AppLocalizations.of(context).serverTrustSelfSigned,
                          style: TextStyle(fontSize: 12),
                        ),
                        value: _allowSelfSigned,
                        onChanged: (v) => setState(() => _allowSelfSigned = v),
                      ),
                      // Custom headers (quick win #23) - for WebDAV behind a
                      // reverse proxy or Cloudflare Zero Trust with its own auth.
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: ServerTextField(
                          controller: _headers,
                          decoration: serverFieldDecoration(
                            context,
                            label: AppLocalizations.of(context).serverCustomHeaders,
                            hint: AppLocalizations.of(context).serverCustomHeadersHint,
                            icon: Icons.shield_outlined,
                            optional: true,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 12, top: 4),
                        child: Text(
                          AppLocalizations.of(context).serverCustomHeadersDesc,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.6),
                          ),
                        ),
                      ),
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
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.wifi_tethering, size: 16),
          label: Text(AppLocalizations.of(context).commonTest),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context).commonCancel),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: _save,
          icon: const Icon(Icons.check_rounded, size: 16),
          label: Text(AppLocalizations.of(context).commonSave),
        ),
      ],
    );
  }

  /// One half of the HTTP/HTTPS segmented protocol picker.
  Widget _protocolChoice(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final color = selected ? theme.colorScheme.primary : theme.colorScheme.outline;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: 0.15)
              : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color, width: selected ? 1.4 : 1),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: color),
            SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
                color: selected ? theme.colorScheme.primary : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
