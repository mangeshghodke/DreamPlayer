import 'package:dream_player/utils/stream_quality.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('StreamQuality tiers', () {
    test('labels match the user-facing tier names', () {
      expect(StreamQuality.original.label, 'Original');
      expect(StreamQuality.p1080.label, '1080p');
      expect(StreamQuality.p720.label, '720p');
      expect(StreamQuality.p480.label, '480p');
    });

    test('bitrate caps per tier', () {
      expect(StreamQuality.original.maxBitrateBps, isNull);
      expect(StreamQuality.p1080.maxBitrateBps, 8000000);
      expect(StreamQuality.p720.maxBitrateBps, 4000000);
      expect(StreamQuality.p480.maxBitrateBps, 1500000);
    });

    test('height caps per tier', () {
      expect(StreamQuality.original.heightPx, isNull);
      expect(StreamQuality.p1080.heightPx, 1080);
      expect(StreamQuality.p720.heightPx, 720);
      expect(StreamQuality.p480.heightPx, 480);
    });

    test('only the three tiers are transcoded', () {
      expect(StreamQuality.original.isTranscoded, isFalse);
      expect(StreamQuality.p1080.isTranscoded, isTrue);
      expect(StreamQuality.p720.isTranscoded, isTrue);
      expect(StreamQuality.p480.isTranscoded, isTrue);
    });
  });

  group('streamQualityForTranscodeUri', () {
    test('maps the MaxStreamingBitrate query value back to its tier', () {
      expect(
        streamQualityForTranscodeUri(
            'http://s/Videos/i/master.m3u8?MaxStreamingBitrate=4000000'),
        StreamQuality.p720,
      );
      expect(
        streamQualityForTranscodeUri(
            'http://s/Videos/i/master.m3u8?MaxStreamingBitrate=8000000'),
        StreamQuality.p1080,
      );
      expect(
        streamQualityForTranscodeUri(
            'http://s/Videos/i/master.m3u8?MaxStreamingBitrate=1500000'),
        StreamQuality.p480,
      );
    });

    test('null for a direct-play URL, an unknown bitrate, or null', () {
      expect(
        streamQualityForTranscodeUri('http://s/Videos/i/stream?static=true'),
        isNull,
      );
      expect(
        streamQualityForTranscodeUri(
            'http://s/Videos/i/master.m3u8?MaxStreamingBitrate=999'),
        isNull,
      );
      expect(streamQualityForTranscodeUri(null), isNull);
    });
  });

  group('isVideoQualityAvailable', () {
    test('audio items get no video tiers', () {
      expect(isVideoQualityAvailable('Audio'), isFalse);
      expect(isVideoQualityAvailable('Video'), isTrue);
      expect(isVideoQualityAvailable(null), isTrue);
    });
  });
}