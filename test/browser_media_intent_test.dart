import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/services/browser_media_intent.dart';
import 'package:dream_player/utils/media_extensions.dart';

/// Reads a `private val NAME = listOf("a", "b", ...)` literal out of the Kotlin
/// mirror, so the lists can be compared rather than eyeballed.
List<String> _kotlinList(String source, String name) {
  final match = RegExp(
    'private val $name = listOf\\(([^)]*)\\)',
    dotAll: true,
  ).firstMatch(source);
  expect(match, isNotNull, reason: '$name not found in BrowserView.kt');
  return RegExp(
    '"([^"]*)"',
  ).allMatches(match!.group(1)!).map((m) => m.group(1)!).toList();
}

void main() {
  group('browser_media_intent', () {
    test('a direct .mkv link is an offer', () {
      expect(
        classifyMediaUrl(
          url: 'https://h.example/a.mkv',
          pageUrl: 'https://h.example/',
        ),
        BrowserMediaIntent.offer,
      );
    });

    test('.m3u8 is a playlist offer, .ts segments are not', () {
      expect(
        classifyMediaUrl(
          url: 'https://v.example/i.m3u8',
          pageUrl: 'https://h.example/',
        ),
        BrowserMediaIntent.offer,
      );
      expect(
        classifyMediaUrl(
          url: 'https://v.example/seg1.ts',
          pageUrl: 'https://h.example/',
        ),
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

    test(
      'an extensionless query-string link with an attachment media disposition is an offer',
      () {
        expect(
          classifyMediaUrl(
            url: 'https://r2.example/Avengers?X-Amz-Expires=28800',
            contentDisposition: 'attachment; filename="Avengers.2026.mkv"',
            pageUrl: 'https://r2.example/',
          ),
          BrowserMediaIntent.offer,
        );
      },
    );

    test('data:, blob: and the page itself are never offers', () {
      expect(
        classifyMediaUrl(
          url: 'data:video/mp4;base64,AAAA',
          pageUrl: 'https://h.example/',
        ),
        BrowserMediaIntent.none,
      );
      expect(
        classifyMediaUrl(
          url: 'blob:https://h.example/uuid',
          pageUrl: 'https://h.example/',
        ),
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

    // Every extension and MIME the Kotlin mirror in
    // android/.../BrowserView.kt mirrors, pinned here so one side cannot
    // drift from the other.
    test('every manifest extension is an offer, not a segment', () {
      for (final url in [
        'https://v.example/index.m3u8',
        'https://v.example/manifest.mpd',
        'https://v.example/play.strm',
      ]) {
        expect(
          classifyMediaUrl(url: url, pageUrl: 'https://h.example/'),
          BrowserMediaIntent.offer,
          reason: url,
        );
      }
    });

    test('every segment extension is excluded, and aac counts', () {
      for (final url in [
        'https://v.example/seg1.ts',
        'https://v.example/hls/00042.m4s',
        'https://v.example/audio/00017.aac',
        'https://v.example/cmaf/init.cmfv',
        'https://v.example/cmaf/init.cmfa',
      ]) {
        expect(
          classifyMediaUrl(url: url, pageUrl: 'https://h.example/'),
          BrowserMediaIntent.none,
          reason: url,
        );
      }
    });

    test('a media MIME offers an extensionless url', () {
      for (final type in [
        'video/mp4',
        'video/x-matroska',
        'audio/mp4',
        'application/mp4',
        'application/ogg',
        'application/x-matroska',
        'application/vnd.apple.mpegurl',
      ]) {
        expect(
          classifyMediaUrl(
            url: 'https://h.example/stream',
            contentType: type,
            pageUrl: 'https://h.example/',
          ),
          BrowserMediaIntent.offer,
          reason: type,
        );
      }
    });

    test(
      'an inline disposition names nothing, an attachment pdf is not media',
      () {
        expect(
          classifyMediaUrl(
            url: 'https://r2.example/x?X-Amz-Expires=1',
            contentDisposition: 'inline; filename="Avengers.2026.mkv"',
            pageUrl: 'https://r2.example/',
          ),
          BrowserMediaIntent.none,
        );
        expect(
          classifyMediaUrl(
            url: 'https://h.example/readme',
            contentDisposition: 'attachment; filename="readme.pdf"',
            pageUrl: 'https://h.example/',
          ),
          BrowserMediaIntent.none,
        );
      },
    );

    test('a percent-escaped or query-suffixed path keeps its extension', () {
      expect(
        classifyMediaUrl(
          url: 'https://h.example/a%2Emkv?token=1',
          pageUrl: 'https://h.example/',
        ),
        BrowserMediaIntent.offer,
      );
    });

    test('the page document matches with a different fragment', () {
      expect(
        classifyMediaUrl(
          url: 'https://h.example/watch/123#t=10',
          pageUrl: 'https://h.example/watch/123',
        ),
        BrowserMediaIntent.none,
      );
    });

    test('audio extensions are offers too', () {
      for (final ext in ['m4a', 'flac', 'opus', 'mka']) {
        expect(
          classifyMediaUrl(
            url: 'https://h.example/track.$ext',
            pageUrl: 'https://h.example/',
          ),
          BrowserMediaIntent.offer,
          reason: ext,
        );
      }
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
      for (final url in [
        'https://h.example/a.mkv',
        'https://h.example/s.mp3',
      ]) {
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

    // Every kManifestMimeTypes entry, so the playlist kind cannot silently
    // degrade to `video` for a manifest the URL does not name.
    test('a manifest MIME makes the kind a playlist', () {
      for (final type in [
        'application/vnd.apple.mpegurl',
        'application/x-mpegurl',
        'application/mpegurl',
        'application/dash+xml',
      ]) {
        expect(
          mediaOfferKindFor(
            url: 'https://v.example/manifest',
            contentType: type,
          ),
          MediaOfferKind.playlist,
          reason: type,
        );
      }
    });

    test('an audio MIME keeps the kind audio', () {
      expect(
        mediaOfferKindFor(
          url: 'https://h.example/stream',
          contentType: 'audio/mp4',
        ),
        MediaOfferKind.audio,
      );
    });
  });

  group('Kotlin mirror parity (source-reading)', () {
    // The Dart classifier and the Android interceptor decide independently, so
    // a list that drifts on one side offers (or misses) a link on that platform
    // only. Nothing else catches it.
    late String src;
    setUp(() {
      src = File(
        'android/app/src/main/kotlin/com/dreamplayer/app/BrowserView.kt',
      ).readAsStringSync();
    });

    test('the four extension lists match Dart exactly', () {
      expect(
        _kotlinList(src, 'BROWSER_VIDEO_EXTENSIONS'),
        unorderedEquals(videoExtensions),
      );
      expect(
        _kotlinList(src, 'BROWSER_AUDIO_EXTENSIONS'),
        unorderedEquals(audioExtensions),
      );
      expect(
        _kotlinList(src, 'BROWSER_MANIFEST_EXTENSIONS'),
        unorderedEquals(kManifestExtensions),
      );
      expect(
        _kotlinList(src, 'BROWSER_SEGMENT_EXTENSIONS'),
        unorderedEquals(kSegmentExtensions),
      );
    });

    test(
      'the channel is named by the TAB view id, read from creation params',
      () {
        // Reading the Android factory's own viewId instead is the one change
        // that silently breaks every command and event, so it is pinned.
        expect(src, contains('readTabId(creationParams, platformViewId)'));
        expect(
          src,
          contains(r'MethodChannel(messenger, "dreamplayer/browser_$tabId")'),
        );
        expect(
          src,
          contains(
            r'EventChannel(messenger, "dreamplayer/browser_events_$tabId")',
          ),
        );
        expect(src, contains('dreamplayer/browser'));
      },
    );

    test('the matcher runs first and a media offer is never blocked', () {
      expect(src, contains('blockUnlessMedia'));
      // blockUnlessMedia is what makes the media check win, and it must be
      // reached with the sniff's answer, not a constant.
      expect(src, contains('val decision = sniffDecision(url, null, null)'));
      expect(src, contains('shouldBlock(request, url, isMediaOffer)'));
    });

    test(
      'a block is a failure, and the Service Worker path has its own hook',
      () {
        expect(src, contains('ServiceWorkerControllerCompat'));
        expect(src, contains('blockedFailureResponse()'));
        // A 200 is the cached-success bug: the builder must never reach for the
        // empty 200 shape.
        expect(src, contains('failureBlock()'));
        expect(src, isNot(contains('emptyBlock()')));
      },
    );

    test('the handoff carries the cookie, the referer and the user agent', () {
      expect(src, contains('CookieManager'));
      expect(src, contains('headers["Cookie"] = cookie'));
      expect(src, contains('headers["Referer"] = pageUrl'));
      expect(src, contains('headers["User-Agent"] = handoffUserAgent'));
      // Read from WebSettings on the MAIN thread and mirrored, never read off
      // the interceptor thread.
      expect(src, contains('@Volatile private var handoffUserAgent'));
      expect(src, contains('handoffUserAgent = webView.settings.userAgentString'));
    });
  });
}
