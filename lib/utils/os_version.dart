import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const MethodChannel _deviceChannel = MethodChannel('dreamplayer/device');

int? _cachedOsMajor;

/// OS major version via the `dreamplayer/device` channel (Android: SDK int,
/// iOS: `UIDevice.systemVersion` major). Cached after the first call; null when
/// the channel is unavailable.
Future<int?> osMajorVersion() async {
  if (_cachedOsMajor != null) return _cachedOsMajor;
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return null;
  }
  try {
    final v = await _deviceChannel.invokeMethod<int>('osMajorVersion');
    _cachedOsMajor = v;
    return v;
  } catch (_) {
    return null;
  }
}

/// True when the device runs iOS 26+ - the floor of the AetherEngine MetalFX
/// upscale stage (`#available(iOS 26, ...)` in the engine), so the Settings
/// toggle is only offered where it can actually do something.
Future<bool> isIos26OrLater() async {
  if (defaultTargetPlatform != TargetPlatform.iOS) return false;
  final major = await osMajorVersion();
  return major != null && major >= 26;
}

String? _cachedBrowserUa;

String? _cachedCacertPath;

/// The path of the CA bundle the mpv engine should verify https with.
///
/// The mpv engine's bundled FFmpeg cannot read Android's per-user CA store,
/// so every https direct open failed with "SSL peer certificate ... not OK".
/// mpv's own `tls-ca-file` option is pointed at a real PEM bundle instead
/// (the fix Mpv∞ uses). Dart owns the copy through `rootBundle` - the APK's
/// AssetManager hides Flutter assets under a `flutter_assets/` prefix, so a
/// native `assets.open("assets/cacert.pem")` throws FileNotFoundException
/// (twice shipped). The copy is made once per install (size-checked) into the
/// app's support directory, and the path is cached. Null when the asset can't
/// be read - the caller then leaves mpv's default behaviour alone.
Future<String?> cacertPath() =>
    cacertPathWith(rootBundle.load, getApplicationSupportDirectory);

/// Test seam: [loadAsset] stands in for `rootBundle.load`, [supportDir] for
/// `getApplicationSupportDirectory`. Production callers use [cacertPath].
@visibleForTesting
Future<String?> cacertPathWith(
  Future<ByteData> Function(String asset) loadAsset,
  Future<Directory> Function() supportDir,
) async {
  if (_cachedCacertPath != null) return _cachedCacertPath;
  if (kIsWeb) return null;
  try {
    final data = await loadAsset('assets/cacert.pem');
    final dir = await supportDir();
    final file = File('${dir.path}/cacert.pem');
    if (!file.existsSync() || file.lengthSync() != data.lengthInBytes) {
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    }
    if (file.existsSync() && file.lengthSync() > 0) {
      _cachedCacertPath = file.path;
      return file.path;
    }
  } catch (_) {
    // A missing/corrupt asset must never break playback setup.
  }
  return null;
}

/// Drops the cached bundle path - for tests that copy again.
@visibleForTesting
void resetCacertCacheForTest() {
  _cachedCacertPath = null;
}

/// A browser User-Agent for the mpv engine's http requests, built WITHOUT
/// loading WebView (the native answer composes it from the installed WebView
/// package version - loading libwebviewchromium.so crashed the app on some
/// devices). Used as the default `User-Agent` for the mpv engine's http
/// requests: a device-browser UA is accepted by CDNs that blocklist ffmpeg's
/// `Lavf/…` (and by ones that check the UA version). Cached after the first
/// call; null when unavailable (non-Android, or the channel answer failed) -
/// callers fall back to [mpvBrowserUserAgent].
Future<String?> browserUserAgent() async {
  if (_cachedBrowserUa != null) return _cachedBrowserUa;
  if (defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    final ua = await _deviceChannel.invokeMethod<String>('browserUserAgent');
    if (ua != null && ua.isNotEmpty) {
      _cachedBrowserUa = ua;
      return ua;
    }
  } catch (_) {
    // notImplemented on iOS / older builds - fall through
  }
  return null;
}
