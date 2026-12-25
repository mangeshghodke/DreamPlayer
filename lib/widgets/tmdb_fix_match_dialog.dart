import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/metadata_search.dart';
import '../services/tmdb_client.dart';
import 'cached_image.dart';
import 'tv_text_field.dart';

/// What a Fix match dialog returns: the pinned title plus the optional season
/// the user picked (or that was auto-matched from the folder name). [season]
/// null means "series only / movie" - no [TmdMeta.folderSeason].
class TmdbFixMatchPick {
  const TmdbFixMatchPick({required this.movie, this.season});

  final TmdMovie movie;
  final int? season;
}

/// Shared Fix match / Get Info dialog (issue #22): title search, Movie/TV
/// toggle, **id lookup** when the query is numeric (movie and TV ids are
/// separate namespaces - both are probed and shown), and a **season picker**
/// for multi-season shows so "Railgun S" can pin to Season 2 instead of only
/// the main show. When [folderName] uniquely matches one season, that season
/// is returned immediately without the extra step.
///
/// Search runs across every configured metadata provider (TMDB, TheTVDB) and
/// shows one merged, de-duplicated result list - the user adds their own API
/// keys in Settings → Metadata and never picks a provider here.
///
/// Returns null on cancel.
Future<TmdbFixMatchPick?> showTmdbFixMatchDialog(
  BuildContext context, {
  String? initialQuery,
  int? initialYear,
  TmdKind? initialKind,
  String? folderName,
}) {
  return showDialog<TmdbFixMatchPick>(
    context: context,
    builder: (context) => TmdbFixMatchDialog(
      initialQuery: initialQuery,
      initialYear: initialYear,
      initialKind: initialKind,
      folderName: folderName,
    ),
  );
}

class TmdbFixMatchDialog extends StatefulWidget {
  const TmdbFixMatchDialog({
    super.key,
    this.initialQuery,
    this.initialYear,
    this.initialKind,
    this.folderName,
  });

  final String? initialQuery;
  final int? initialYear;
  final TmdKind? initialKind;
  final String? folderName;

  @override
  State<TmdbFixMatchDialog> createState() => _TmdbFixMatchDialogState();
}

class _TmdbFixMatchDialogState extends State<TmdbFixMatchDialog> {
  final _controller = TextEditingController();
  final _search = MetadataSearch();

  List<TmdMovie>? _results;
  bool _searching = false;
  int _searchGeneration = 0;
  bool _noKey = false;
  String? _error;
  late TmdKind _kind;

  /// Season-picker step: non-null once a multi-season TV show is selected.
  TmdMovie? _seasonFor;
  Map<int, String> _seasonNames = const {};
  bool _loadingSeasons = false;

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initialQuery ?? '';
    _kind = widget.initialKind ?? TmdKind.movie;
    if (_controller.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runSearch();
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final query = _controller.text.trim();
    final generation = ++_searchGeneration;
    if (query.isEmpty) return;
    setState(() {
      _searching = true;
      _results = null;
      _error = null;
      _noKey = false;
      _seasonFor = null;
    });
    try {
      if (!await _search.hasAnyProvider) {
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _searching = false;
          _results = null;
          _noKey = true;
        });
        return;
      }
      final results = <TmdMovie>[];
      if (RegExp(r'^\d{1,10}$').hasMatch(query)) {
        final id = int.parse(query);
        results.addAll(await _search.byId(id, _kind));
      }
      final byTitle = await _search.search(
        query,
        year: widget.initialYear,
        kind: _kind,
      );
      // byId and byTitle can surface the same title; keep the first hit.
      final seen = <String>{};
      results.addAll(byTitle);
      results.removeWhere((m) => !seen.add('${m.kind.name}:${m.id}'));
      if (!mounted || generation != _searchGeneration) return;
      setState(() => _results = results);
    } catch (e) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() => _error = 'Search failed: $e');
    } finally {
      if (mounted && generation == _searchGeneration) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _onPickShow(TmdMovie movie) async {
    if (movie.kind != TmdKind.tv) {
      Navigator.of(context).pop(TmdbFixMatchPick(movie: movie));
      return;
    }
    setState(() {
      _loadingSeasons = true;
      _error = null;
    });
    Map<int, String> names;
    try {
      names = await _search.seasonNames(movie);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingSeasons = false;
        _error = 'Could not load seasons: $error';
      });
      return;
    }
    if (!mounted) return;
    final seasons = names;
    if (seasons.length <= 1) {
      // Single season (or no names) - no picker needed.
      Navigator.of(context).pop(
        TmdbFixMatchPick(
        movie: movie,
        season: seasons.isEmpty ? null : seasons.keys.first,
        ),
      );
      return;
    }
    final auto = widget.folderName?.trim();
    final autoSeason = (auto == null || auto.isEmpty)
        ? null
        : TmdService.matchFolderToSeasonName(auto, names);
    if (autoSeason != null && names.containsKey(autoSeason)) {
      // Folder name uniquely identifies a season (suffix / exact match) -
      // skip the extra tap (issue #22 Railgun S → Season 2).
      Navigator.of(
        context,
      ).pop(TmdbFixMatchPick(movie: movie, season: autoSeason));
      return;
    }
    setState(() {
      _seasonFor = movie;
      _seasonNames = names;
      _loadingSeasons = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final title = _seasonFor != null
        ? 'Choose season'
        : l10n.detailsGetInfo;
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_seasonFor != null) ...[
                Text(
                  _seasonFor!.title,
                  style: Theme.of(context).textTheme.titleSmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _seasonNames.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.live_tv),
                          title: Text(
                            AppLocalizations.of(context).fixWholeSeries,
                          ),
                          subtitle: Text(
                            AppLocalizations.of(context).fixNoSpecificSeason,
                          ),
                          onTap: () => Navigator.of(context).pop(
                            TmdbFixMatchPick(movie: _seasonFor!, season: null),
                          ),
                        );
                      }
                      final ordered = _seasonNames.entries.toList()
                        ..sort((a, b) => a.key.compareTo(b.key));
                      final entry = ordered[index - 1];
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          entry.key == 0
                              ? Icons.theaters
                              : Icons.movie_filter,
                          color: colorScheme.primary,
                        ),
                        title: Text(
                          entry.key == 0
                              ? 'Specials · ${entry.value}'
                              : 'Season ${entry.key} · ${entry.value}',
                        ),
                        onTap: () => Navigator.of(context).pop(
                            TmdbFixMatchPick(
                                movie: _seasonFor!, season: entry.key,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ] else ...[
                TvTextField(
                  controller: _controller,
                  autofocus: true,
                  onSubmitted: (_) => _runSearch(),
                  decoration: InputDecoration(
                    hintText: '${l10n.detailsSearchTitle} or id',
                    prefixIcon: const Icon(Icons.search),
                  ),
                ),
                const SizedBox(height: 8),
                SegmentedButton<TmdKind>(
                  segments: [
                    ButtonSegment(
                      value: TmdKind.tv,
                      label: Text(AppLocalizations.of(context).detailsTvSeries),
                    ),
                    ButtonSegment(
                      value: TmdKind.movie,
                      label: Text(AppLocalizations.of(context).detailsMovie),
                    ),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (sel) =>
                      setState(() => _kind = sel.first),
                ),
                const SizedBox(height: 8),
                if (_searching || _loadingSeasons)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child:
                        Center(child: CircularProgressIndicator()),
                  )
                else if (_noKey)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Enable a metadata provider in Settings → Metadata to '
                      'search - add a TMDB or TheTVDB API key, or turn on '
                      'AVDb or r18.dev (no key needed).',
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(color: colorScheme.onSurfaceVariant),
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
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(l10n.detailsNoResults),
                    )
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            MediaQuery.sizeOf(context).height * 0.4,
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _results!.length,
                        itemBuilder: (context, index) {
                          final movie = _results![index];
                          return ListTile(
                            leading: movie.posterUrl(width: 92) != null
                                ? CachedImage(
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
                            onTap: () => _onPickShow(movie),
                          );
                        },
                      ),
                    ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_seasonFor != null)
          TextButton(
            onPressed: () => setState(() => _seasonFor = null),
            child: Text(l10n.commonCancel),
          )
        else
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.commonCancel),
          ),
      ],
    );
  }
}
