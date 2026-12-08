import 'package:shared_preferences/shared_preferences.dart';

import '../models/video_item.dart';
import 'continue_watching.dart';
import 'resume_store.dart';
import 'watched_store.dart';

/// What one re-key call moved, per store.
typedef PathRekeyResult = ({
  int resume,
  int watched,
  int continueWatching,
});

/// Carries the user's path-keyed state across a file rename or move (quick
/// win #20), so the watched mark, the playhead and the Continue Watching
/// card follow the file instead of being silently dropped.
///
/// The three stores keep the file's identity: [WatchedStore] and
/// [ResumeStore] key on the same stable string the player uses as a resume
/// key (a local file's path), and [ContinueWatchingStore] persists the full
/// [VideoItem]. Callers hand us the old -> new mapping the native rename /
/// move actually performed.
Future<PathRekeyResult> rekeyPaths(Map<String, String> oldToNew) async {
  if (oldToNew.isEmpty) {
    return (resume: 0, watched: 0, continueWatching: 0);
  }
  final moved =
      await _rekeyResume(oldToNew);
  final watched = await _rekeyWatched(oldToNew);
  final cw = await _rekeyContinueWatching(oldToNew);
  return (resume: moved, watched: watched, continueWatching: cw);
}

/// [ResumeStore] keys are `resume_pos_ms_` + optionally `<engine>:` + the
/// video key, so a plain prefix rename is a key edit, not a value copy.
Future<int> _rekeyResume(Map<String, String> oldToNew) async {
  final prefs = await SharedPreferences.getInstance();
  const prefix = 'resume_pos_ms_';
  var moved = 0;
  for (final storeKey in prefs.getKeys().where((k) => k.startsWith(prefix))) {
    final rest = storeKey.substring(prefix.length);
    final colon = rest.indexOf(':');
    final engine = colon > 0 ? rest.substring(0, colon) : null;
    final key = colon > 0 ? rest.substring(colon + 1) : rest;
    final newKey = oldToNew[key];
    if (newKey == null || newKey == key || newKey.isEmpty) continue;
    final value = prefs.get(storeKey);
    if (value is! num) continue;
    // Merge-on-arrival: if the destination already holds a further-along
    // playhead, keep it and only clear the source. Otherwise the source
    // playhead wins.
    final destKey = prefix + (engine != null ? '$engine:$newKey' : newKey);
    final destValue = prefs.get(destKey);
    if (destValue is num && destValue >= value.toInt()) {
      await prefs.remove(storeKey);
      moved++;
      continue;
    }
    await prefs.remove(storeKey);
    await prefs.setInt(destKey, value.toInt());
    moved++;
  }
  return moved;
}

Future<int> _rekeyWatched(Map<String, String> oldToNew) async {
  final watched = await WatchedStore.load();
  var moved = 0;
  for (final key in watched) {
    final newKey = oldToNew[key];
    if (newKey == null || newKey == key || newKey.isEmpty) continue;
    // Destination already watched: keep it true, just clear the source.
    if (watched.contains(newKey)) {
      await WatchedStore.set(key, false);
      moved++;
      continue;
    }
    await WatchedStore.set(key, false);
    await WatchedStore.set(newKey, true);
    moved++;
  }
  return moved;
}

/// The entry is matched on any of `path` / `uri` / `resumeKey`, then rebuilt
/// through the JSON round-trip with only the identity fields replaced, so a
/// rename keeps the playhead, the artwork hint and the duration.
Future<int> _rekeyContinueWatching(Map<String, String> oldToNew) async {
  final entries = await ContinueWatchingStore.load();
  var moved = 0;
  for (final entry in entries) {
    final video = entry.video;
    final newPath = video.path == null ? null : oldToNew[video.path];
    final newUri = video.uri == null ? null : oldToNew[video.uri];
    final newKey = video.resumeKey == null
        ? null
        : oldToNew[video.resumeKey];
    if (newPath == null && newUri == null && newKey == null) continue;
    // A local file's resume key IS its path - both move together.
    final effectiveNewKey = newKey ?? (newPath != null && video.resumeKey == video.path ? newPath : null);
    if (effectiveNewKey == null || effectiveNewKey == video.resumeKey) continue;
    // Merge-on-arrival: if the destination already holds an entry at or past
    // this position, keep the destination entry and just clear the source.
    final dest = entries.firstWhere(
      (e) => e.video.resumeKey == effectiveNewKey || e.video.path == effectiveNewKey,
      orElse: () => entry,
    );
    if (dest != entry && dest.position >= entry.position) {
      await ContinueWatchingStore.remove(
        video.resumeKey ?? video.path ?? video.uri ?? '',
      );
      moved++;
      continue;
    }
    final map = video.toJson();
    if (newPath != null) map['path'] = newPath;
    if (newUri != null) map['uri'] = newUri;
    map['resumeKey'] = effectiveNewKey;
    final movedVideo = VideoItem.fromJson(map);
    // Re-save under the new identity (save de-duplicates by key) and drop the
    // old entry, keeping the position this entry already carried.
    await ContinueWatchingStore.remove(
      video.resumeKey ?? video.path ?? video.uri ?? '',
    );
    await ContinueWatchingStore.save(movedVideo, entry.position);
    moved++;
  }
  return moved;
}