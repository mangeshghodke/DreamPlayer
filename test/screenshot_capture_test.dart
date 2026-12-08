import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/services/screenshot_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
  const exoChannel = MethodChannel('dreamplayer/exo_1');
  const mpvChannel = MethodChannel('dreamplayer/mpv_1');
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dreamplayer_shot');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async {
      if (call.method == 'getTemporaryDirectory') return tempDir.path;
      return null;
    });
    // Share has no platform in a test isolate - always throw.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
      throw PlatformException(code: 'no_platform');
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  void mockExo(Uint8List? answer, {bool throwOnCall = false}) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(exoChannel, (call) async {
      expect(call.method, 'captureFrame');
      if (throwOnCall) throw PlatformException(code: 'capture_failed');
      return answer;
    });
  }

  group('captureVideoFrame', () {
    test('returns the engine bytes when the channel answers', () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      mockExo(bytes);
      final out = await ScreenshotCapture.captureVideoFrame(
        channel: exoChannel,
      );
      expect(out, bytes);
    });

    test('the mpv engine is asked on its own channel', () async {
      var called = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mpvChannel, (call) async {
        called = true;
        return Uint8List.fromList([9]);
      });
      final out = await ScreenshotCapture.captureVideoFrame(
        channel: mpvChannel,
      );
      expect(called, isTrue);
      expect(out, isNotNull);
    });

    test('null (not a crash) when the capture throws', () async {
      mockExo(null, throwOnCall: true);
      expect(
        await ScreenshotCapture.captureVideoFrame(channel: exoChannel),
        isNull,
      );
    });

    test('null when the engine reports no frame', () async {
      mockExo(null);
      expect(
        await ScreenshotCapture.captureVideoFrame(channel: exoChannel),
        isNull,
      );
    });
  });

  group('cachePng', () {
    test('writes a readable PNG under the temp dir', () async {
      final png = Uint8List.fromList(
          [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3]);
      final file = await ScreenshotCapture.cachePng(png);
      expect(file, isNotNull);
      expect(file!.path, startsWith(tempDir.path));
      expect(file.path.split('/').last, startsWith('screenshot_'));
      expect(file.path, endsWith('.png'));
      expect(file.readAsBytesSync(), png);
    });
  });

  group('saveToPhotos', () {
    test('true on a truthy answer, false on a failure (never throws)',
        () async {
      final png = Uint8List.fromList([1, 2, 3]);
      final file = await ScreenshotCapture.cachePng(png);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(exoChannel, (call) async {
        expect(call.method, 'saveFrame');
        expect(call.arguments['path'], file!.path);
        return true;
      });
      expect(
        await ScreenshotCapture.saveToPhotos(channel: exoChannel, path: file!.path),
        isTrue,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(exoChannel, (call) async {
        throw PlatformException(code: 'save_failed');
      });
      expect(
        await ScreenshotCapture.saveToPhotos(channel: exoChannel, path: file.path),
        isFalse,
      );
    });
  });

  group('sharePng', () {
    test('false when the share sheet cannot open (never throws)', () async {
      final png = Uint8List.fromList([1, 2, 3]);
      final file = await ScreenshotCapture.cachePng(png);
      expect(file, isNotNull);
      expect(await ScreenshotCapture.sharePng(file!), isFalse);
    });
  });
}