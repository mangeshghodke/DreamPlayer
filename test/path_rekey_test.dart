import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/models/video_item.dart';
import 'package:dream_player/services/continue_watching.dart';
import 'package:dream_player/services/path_rekey.dart';
import 'package:dream_player/services/resume_store.dart';
import 'package:dream_player/services/watched_store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final oldPath = '/storage/emulated/0/Movies/old.mkv';
  final newPath = '/storage/emulated/0/Movies/new.mkv';

  Future<void> seed() async {
    await WatchedStore.set(oldPath, true);
    await ResumeStore.save(
      oldPath,
      const Duration(minutes: 5),
      engine: 'media3',
    );
    await ContinueWatchingStore.save(
      VideoItem(
        id: 'v1',
        title: 'Oldboy',
        path: oldPath,
        resumeKey: oldPath,
        duration: const Duration(minutes: 97),
      ),
      const Duration(minutes: 5),
    );
  }

  test('a rename moves watched, resume and continue-watching', () async {
    await seed();
    final result = await rekeyPaths({oldPath: newPath});
    expect(result.watched, 1);
    expect(result.resume, 1);
    expect(result.continueWatching, 1);

    // The state answers under the NEW key...
    expect(await WatchedStore.isWatched(newPath), isTrue);
    expect(
      await ResumeStore.positionFor(newPath, engine: 'media3'),
      const Duration(minutes: 5),
    );
    final entries = await ContinueWatchingStore.load();
    expect(entries, hasLength(1));
    expect(entries.first.video.path, newPath);
    expect(entries.first.video.resumeKey, newPath);
    expect(entries.first.position, const Duration(minutes: 5));

    // ...and no longer under the old one.
    expect(await WatchedStore.isWatched(oldPath), isFalse);
    expect(await ResumeStore.positionFor(oldPath, engine: 'media3'), isNull);
  });

  test('an unrelated mapping changes nothing', () async {
    await seed();
    final result = await rekeyPaths({'/somewhere/else.mkv': '/other.mkv'});
    expect(result.watched, 0);
    expect(result.resume, 0);
    expect(result.continueWatching, 0);
    expect(await WatchedStore.isWatched(oldPath), isTrue);
    expect(
      await ResumeStore.positionFor(oldPath, engine: 'media3'),
      const Duration(minutes: 5),
    );
    final entries = await ContinueWatchingStore.load();
    expect(entries.first.video.path, oldPath);
  });

  test('an empty mapping is a no-op', () async {
    await seed();
    final result = await rekeyPaths(const {});
    expect(result.watched, 0);
    expect(result.resume, 0);
    expect(result.continueWatching, 0);
  });

  test('re-keys a folderbookmark-style resume key by its tail', () async {
    final oldKey = 'folderbookmark:server-7:/Movies/old.mkv';
    final newKey = 'folderbookmark:server-7:/Movies/new.mkv';
    await WatchedStore.set(oldKey, true);
    await ResumeStore.save(oldKey, const Duration(minutes: 3), engine: 'mpv');
    await ContinueWatchingStore.save(
      VideoItem(
        id: 'v2',
        title: 'Show',
        path: oldKey,
        resumeKey: oldKey,
        duration: const Duration(minutes: 22),
      ),
      const Duration(minutes: 3),
    );
    final result = await rekeyPaths({oldKey: newKey});
    expect(result.watched, 1);
    expect(result.resume, 1);
    expect(result.continueWatching, 1);
    expect(await WatchedStore.isWatched(newKey), isTrue);
    expect(
      await ResumeStore.positionFor(newKey, engine: 'mpv'),
      const Duration(minutes: 3),
    );
    final entries = await ContinueWatchingStore.load();
    expect(entries.first.video.resumeKey, newKey);
  });

  test('keeps the further-along resume when the destination already has one',
      () async {
    await WatchedStore.set(oldPath, true);
    await ResumeStore.save(oldPath, const Duration(minutes: 5), engine: 'media3');
    await ResumeStore.save(newPath, const Duration(minutes: 40), engine: 'media3');
    await ContinueWatchingStore.save(
      VideoItem(id: 'v1', title: 'Oldboy', path: oldPath, resumeKey: oldPath,
          duration: const Duration(minutes: 97)),
      const Duration(minutes: 5),
    );
    await ContinueWatchingStore.save(
      VideoItem(id: 'v2', title: 'Other', path: newPath, resumeKey: newPath,
          duration: const Duration(minutes: 97)),
      const Duration(minutes: 40),
    );
    final result = await rekeyPaths({oldPath: newPath});
    // Destination already further along: keep its playhead, count as moved
    // (source state migrated away) but destination win.
    expect(result.resume, 1);
    expect(await ResumeStore.positionFor(newPath, engine: 'media3'),
        const Duration(minutes: 40));
    expect(await ResumeStore.positionFor(oldPath, engine: 'media3'), isNull);
  });

  test('keeps watched true when the destination was already watched', () async {
    await WatchedStore.set(oldPath, true);
    await WatchedStore.set(newPath, true);
    final result = await rekeyPaths({oldPath: newPath});
    expect(result.watched, 1);
    expect(await WatchedStore.isWatched(newPath), isTrue);
    expect(await WatchedStore.isWatched(oldPath), isFalse);
  });
}