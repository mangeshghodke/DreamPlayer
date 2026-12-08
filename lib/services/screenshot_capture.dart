import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Frame capture for the player screenshot row (quick win #16).
///
/// The capture itself is native - PixelCopy on the engine's SurfaceView
/// (Android ExoPlayerView / MpvSurfaceView) or a frame grab in AvPlayerView
/// (iOS) - because `MediaMetadataRetriever.getFrameAtTime` returns black
/// frames for DV/HDR content. The engine dispatch lives on the controllers
/// (`ExoPlayerController.captureFrame` / `MpvSurfaceViewController
/// .captureFrame`, which also own the photo-library `saveFrame`); this
/// service owns the Dart side that follows: the temp PNG cache and the
/// share sheet.
class ScreenshotCapture {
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