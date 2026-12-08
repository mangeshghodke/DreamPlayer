import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Frame capture for the player screenshot row (quick win #16).
///
/// The capture itself is native - PixelCopy on the engine's SurfaceView
/// (Android ExoPlayerView / MpvSurfaceView) or a frame grab in AvPlayerView
/// (iOS) - because `MediaMetadataRetriever.getFrameAtTime` returns black
/// frames for DV/HDR content. This service only owns the Dart side: dispatch
/// to the active engine's channel, cache the PNG, hand it to the photo
/// library or the share sheet.
class ScreenshotCapture {
  /// Captures the displayed video frame from the engine's video [channel]
  /// (`dreamplayer/exo_<id>` or `dreamplayer/mpv_<id>`). Null when the
  /// capture is unavailable (no SurfaceView to copy - PiP, the TextureView
  /// surface used by Hardware SDR tone-mapping, the iOS software playback
  /// path) or fails; the caller turns null into an honest message.
  static Future<Uint8List?> captureVideoFrame({
    required MethodChannel channel,
  }) async {
    try {
      final bytes = await channel.invokeMethod<Uint8List>('captureFrame');
      if (bytes == null || bytes.isEmpty) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// Writes [bytes] as `screenshot_<epochms>.png` under the temp dir, where
  /// the photo-library save and the share sheet can both read it. Null on
  /// any filesystem failure.
  static Future<File?> cachePng(Uint8List bytes) async {
    try {
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/screenshot_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes, flush: true);
      return file;
    } catch (_) {
      return null;
    }
  }

  /// Saves [path] (a PNG written by [cachePng]) to the photo library through
  /// the active engine's channel (Android MediaStore, iOS PHPhotoLibrary).
  /// False on a denial or a failure - never throws.
  static Future<bool> saveToPhotos({
    required MethodChannel channel,
    required String path,
  }) async {
    try {
      final ok = await channel.invokeMethod<bool>(
        'saveFrame',
        {'path': path},
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// Opens the platform share sheet with [png] attached. False when the
  /// sheet cannot open - never throws.
  static Future<bool> sharePng(File png) async {
    try {
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(png.path)],
          subject: 'DreamPlayer screenshot',
        ),
      );
      return result.status != ShareResultStatus.dismissed;
    } catch (_) {
      return false;
    }
  }

  /// Web has no platform capture, so the row is pointless there.
  static bool get isSupported => !kIsWeb;
}