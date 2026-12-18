import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/services/browser_media_intent.dart';

void main() {
  group('browser_media_intent', () {
    test('a direct .mkv link is an offer', () {
      expect(
        classifyMediaUrl(url: 'https://h.example/a.mkv', pageUrl: 'https://h.example/'),
        BrowserMediaIntent.offer,
      );
    });

    test('.m3u8 is a playlist offer, .ts segments are not', () {
      expect(
        classifyMediaUrl(url: 'https://v.example/i.m3u8', pageUrl: 'https://h.example/'),
        BrowserMediaIntent.offer,
      );
      expect(
        classifyMediaUrl(url: 'https://v.example/seg1.ts', pageUrl: 'https://h.example/'),
        BrowserMediaIntent.none,
      );
    });

    test('one offer per page per url - a replay floods nothing', () {
      final seen = <String>{};
      for (var i = 0; i < 300; i++) {
        classifyMediaUrl(
          url: 'https://v.example/seg$i.ts',
          pageUrl: 'https://h.example/',
          alreadyOffered: seen,
        );
      }
      expect(
        classifyMediaUrl(
          url: 'https://v.example/i.m3u8',
          pageUrl: 'https://h.example/',
          alreadyOffered: {'https://v.example/i.m3u8'},
        ),
        BrowserMediaIntent.none,
      );
    });

    test('an extensionless query-string link with an attachment media disposition is an offer', () {
      expect(
        classifyMediaUrl(
          url: 'https://r2.example/Avengers?X-Amz-Expires=28800',
          contentDisposition: 'attachment; filename="Avengers.2026.mkv"',
          pageUrl: 'https://r2.example/',
        ),
        BrowserMediaIntent.offer,
      );
    });

    test('data:, blob: and the page itself are never offers', () {
      expect(
        classifyMediaUrl(url: 'data:video/mp4;base64,AAAA', pageUrl: 'https://h.example/'),
        BrowserMediaIntent.none,
      );
      expect(
        classifyMediaUrl(url: 'blob:https://h.example/uuid', pageUrl: 'https://h.example/'),
        BrowserMediaIntent.none,
      );
      expect(
        classifyMediaUrl(
          url: 'https://h.example/watch/123',
          pageUrl: 'https://h.example/watch/123',
        ),
        BrowserMediaIntent.none,
      );
    });

    test('an image MIME with no media extension is not an offer', () {
      expect(
        classifyMediaUrl(
          url: 'https://h.example/pixel',
          contentType: 'image/gif',
          pageUrl: 'https://h.example/',
        ),
        BrowserMediaIntent.none,
      );
    });
  });

  group('isStreamSegment', () {
    test('the fragments a manifest pulls in are segments', () {
      for (final url in [
        'https://v.example/seg1.ts',
        'https://v.example/hls/00042.m4s',
        'https://v.example/audio/00017.aac',
        'https://v.example/cmaf/init.cmfv',
      ]) {
        expect(isStreamSegment(url), isTrue, reason: url);
      }
    });

    test('a manifest with a query string is not a segment', () {
      expect(isStreamSegment('https://v.example/i.m3u8?token=1'), isFalse);
    });

    test('a whole file is not a segment', () {
      for (final url in ['https://h.example/a.mkv', 'https://h.example/s.mp3']) {
        expect(isStreamSegment(url), isFalse, reason: url);
      }
    });
  });

  group('mediaOfferKindFor', () {
    test('a manifest is a playlist, a fragment is a file', () {
      expect(
        mediaOfferKindFor(url: 'https://v.example/i.m3u8'),
        MediaOfferKind.playlist,
      );
      expect(
        mediaOfferKindFor(url: 'https://v.example/seg1.ts'),
        MediaOfferKind.video,
      );
    });

    test('an audio file stays audio', () {
      expect(
        mediaOfferKindFor(url: 'https://h.example/track.flac'),
        MediaOfferKind.audio,
      );
    });

    test('the attachment filename names the kind when the URL does not', () {
      expect(
        mediaOfferKindFor(
          url: 'https://r2.example/Avengers?X-Amz-Expires=28800',
          contentDisposition: 'attachment; filename="Avengers.2026.mkv"',
        ),
        MediaOfferKind.video,
      );
    });
  });
}