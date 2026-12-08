import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/services/screenshot_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // A real (1x1) PNG so Image.memory-style consumers can decode it.
  final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dreamplayer_shot');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async {
      if (call.method == 'getTemporaryDirectory') return tempDir.path;
      return null;
    });
    // Share has no platform in a test isolate - always throw, so the
    // never-throws contract is pinned.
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

  group('cachePng', () {
    test('writes a readable PNG under the temp dir', () async {
      final file = await ScreenshotCapture.cachePng(pngBytes);
      expect(file, isNotNull);
      expect(file!.path, startsWith(tempDir.path));
      expect(file.path.split('/').last, startsWith('screenshot_'));
      expect(file.path, endsWith('.png'));
      expect(file.readAsBytesSync(), pngBytes);
    });
  });

  group('sharePng', () {
    test('false when the share sheet cannot open (never throws)', () async {
      final file = await ScreenshotCapture.cachePng(pngBytes);
      expect(file, isNotNull);
      expect(await ScreenshotCapture.sharePng(file!), isFalse);
    });
  });
}