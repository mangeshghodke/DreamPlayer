import 'dart:io';

import 'package:dream_player/services/lrclib_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LrclibClient.parseGetResponse', () {
    test('returns synced + plain lyrics', () {
      final res = LrclibClient.parseGetResponse(
          '{"syncedLyrics":"[00:01.00]hello\\n[00:05.00]world","plainLyrics":"hello\\nworld"}');
      expect(res, isNotNull);
      expect(res!.synced, contains('[00:01.00]hello'));
      expect(res.plain, 'hello\nworld');
    });

    test('blank fields become null, non-map body yields null', () {
      final res = LrclibClient.parseGetResponse(
          '{"syncedLyrics":"  ","plainLyrics":""}');
      expect(res?.synced, isNull);
      expect(res?.plain, isNull);
      expect(() => LrclibClient.parseGetResponse('not json'), throwsA(isA<FormatException>()));
      expect(LrclibClient.parseGetResponse('[1,2]'), isNull);
    });
  });

  group('LrclibClient.parseSearchResponse', () {
    test('first entry with synced lyrics wins over plain-only entries', () {
      final res = LrclibClient.parseSearchResponse(
          '[{"plainLyrics":"only plain"},{"syncedLyrics":"[00:02.00]found it","plainLyrics":"found it"}]');
      expect(res?.synced, contains('[00:02.00]found it'));
      expect(res?.plain, 'found it');
    });

    test('falls back to first plain-only entry', () {
      final res = LrclibClient.parseSearchResponse(
          '[{"plainLyrics":""},{"plainLyrics":"some words"}]');
      expect(res?.synced, isNull);
      expect(res?.plain, 'some words');
    });

    test('empty list yields null', () {
      expect(LrclibClient.parseSearchResponse('[]'), isNull);
      expect(LrclibClient.parseSearchResponse('{}'), isNull);
    });
  });

  group('player wiring (source-reading)', () {
    test('online LRCLIB fallback fires when no embedded lyrics; button uses _hasLyrics', () {
      final player = File('lib/screens/player_screen.dart').readAsStringSync();
      expect(player.contains('unawaited(_maybeFetchOnlineLyrics(video, probe))'), isTrue);
      expect(player.contains('LrclibClient.instance.fetchFor('), isTrue);
      expect(player.contains('if (_hasLyrics) ...['), isTrue);
      expect(player.contains('_showLyrics && _hasLyrics'), isTrue);
      expect(player.contains('synced: _hasSyncedLyrics'), isTrue);
      expect(player.contains('_nameGuess(video)'), isTrue);
      final client = File('lib/services/lrclib_client.dart').readAsStringSync();
      expect(client.contains('https://lrclib.net/api/get'), isTrue);
      expect(client.contains('https://lrclib.net/api/search'), isTrue);
      expect(client.contains('dreamplayer.onlineLyrics'), isTrue);
    });
  });
}
