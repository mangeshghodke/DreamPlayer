import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source-reading pins for the screenshot capture (quick win #16): the
/// capture is PixelCopy on the engine's SurfaceView (Android) or a frame
/// grab in AvPlayerView (iOS), never MediaMetadataRetriever (which returns
/// black frames for DV/HDR content - the documented trap).
void main() {
  late String kotlin;
  late String mpvKotlin;
  late String swift;
  late String dartExo;
  late String dartMpv;
  late String plist;

  setUpAll(() {
    kotlin = File(
      'android/app/src/main/kotlin/com/dreamplayer/app/ExoPlayerView.kt',
    ).readAsStringSync();
    mpvKotlin = File(
      'android/app/src/main/kotlin/com/dreamplayer/app/MpvSurfaceView.kt',
    ).readAsStringSync();
    swift = File('ios/Runner/AvPlayerView.swift').readAsStringSync();
    dartExo = File('lib/services/exo_player.dart').readAsStringSync();
    dartMpv = File('lib/services/mpv_surface_view.dart').readAsStringSync();
    plist = File('ios/Runner/Info.plist').readAsStringSync();
  });

  group('Android ExoPlayerView', () {
    test('captureFrame exists and uses PixelCopy', () {
      expect(kotlin, contains('"captureFrame" ->'));
      expect(kotlin, contains('android.graphics.PixelCopy'));
      expect(kotlin, contains('PixelCopy.request('));
    });

    test('the capture bails when the video surface is not a SurfaceView',
        () {
      // TextureView sink (Hardware SDR tone-mapping setting ON) has no
      // SurfaceView to copy - answer null instead of failing.
      final start = kotlin.indexOf('private fun captureFrame(');
      expect(start, greaterThan(0));
      final body = kotlin.substring(start, start + 1500);
      expect(body, contains('videoSurfaceView as? android.view.SurfaceView'));
      expect(body, contains('result.success(null)'));
    });

    test('the when-block routes to the capture methods', () {
      expect(kotlin, contains('"captureFrame" -> captureFrame(result)'));
      expect(kotlin, contains('"saveFrame" -> saveFrame(call, result)'));
    });

    test('saveFrame writes to MediaStore Pictures/DreamPlayer', () {
      expect(kotlin, contains('"saveFrame" ->'));
      expect(kotlin, contains('MediaStore.Images'));
      expect(kotlin, contains('Pictures/DreamPlayer'));
      expect(kotlin, contains('IS_PENDING'));
    });

    test('no MediaMetadataRetriever frame grab anywhere', () {
      // A CALL, not a mention: the comment explaining the ban is allowed to
      // name it.
      expect(kotlin, isNot(contains('getFrameAtTime(')));
    });
  });

  group('Dart controller surface', () {
    test('captureFrame / saveFrame on the interface and the controller', () {
      expect(dartExo, contains('Future<Uint8List?> captureFrame();'));
      expect(dartExo, contains('Future<bool> saveFrame(String path);'));
      expect(
        dartExo,
        contains(RegExp(r"invokeMethod<Uint8List>\('captureFrame'\)")),
      );
      expect(
        dartExo,
        contains(
          RegExp(r"invokeMethod<bool>\(\s*'saveFrame'"),
        ),
      );
    });
  });

  group('Android MpvSurfaceView', () {
    test('captureFrame and saveFrame exist on the mpv channel', () {
      expect(mpvKotlin, contains('"captureFrame" ->'));
      expect(mpvKotlin, contains('android.graphics.PixelCopy'));
      expect(mpvKotlin, contains('"saveFrame" ->'));
      expect(mpvKotlin, isNot(contains('getFrameAtTime(')));
    });

    test('the Dart mpv controller exposes the two methods', () {
      expect(
        dartMpv,
        contains(RegExp(r'captureFrame\(\)')),
      );
      expect(dartMpv, contains(RegExp(r'saveFrame\(')));
    });
  });

  group('iOS AvPlayerView', () {
    test('captureFrame grabs a frame, saveFrame writes to the library', () {
      expect(swift, contains('case "captureFrame":'));
      expect(swift, contains('AVAssetImageGenerator'));
      expect(swift, contains('case "saveFrame":'));
      expect(swift, contains('PHPhotoLibrary'));
    });

    test('the photo-library add permission is declared', () {
      expect(plist, contains('NSPhotoLibraryAddUsageDescription'));
    });
  });
}