import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel _deviceChannel = MethodChannel('dreamplayer/device');

/// Native Android TV / Fire TV detection result, cached after first resolve.
/// `null` until [initTvMode] completes (falls back to the width heuristic).
bool? _nativeTv;

/// Starts the native TV detection on Android. Best-effort: on failure the
/// width heuristic in [isTvMode] keeps working.
Future<void> initTvMode() async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    _nativeTv = false;
    return;
  }
  try {
    final result = await _deviceChannel.invokeMethod<bool>('isTv');
    _nativeTv = result ?? false;
  } catch (_) {
    // `dreamplayer/device` missing (non-Android): keep `_nativeTv` null and let
    // the width heuristic in [isTvMode] decide.
  }
}

/// Whether the app is running on an Android TV / Fire TV device.
///
/// Prefers the native check (Android TV ui mode, leanback/Fire TV feature
/// flags - the standard TV-box detection), falling back to the screen
/// width heuristic (960dp+ landscape) until [initTvMode] resolves and on
/// non-Android platforms.
bool isTvMode(BuildContext context) {
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  if (_nativeTv != null) return _nativeTv!;
  return _wideScreen();
}

/// Width (logical pixels) at which a window counts as WIDE.
///
/// 760 is the app's single wide-screen line: the home grid steps from 2 to 4
/// columns at the same width (`LayoutStore.autoColumnsForWidth`), so one
/// number covers both instead of two thresholds that drift apart.
const double kWideScreenWidth = 760;

/// Whether the current window is at least [kWideScreenWidth] wide.
///
/// Width, not device type: a phone in landscape crosses it and gets the
/// two-pane Settings, while an iPad's Split View half falls below it and keeps
/// the single-column accordion. Reads [MediaQuery], so rotation and a Split
/// View resize re-evaluate on their own with no orientation listener.
bool isWideScreen(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kWideScreenWidth;

bool _wideScreen() {
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  return view.physicalSize.width / view.devicePixelRatio >= 960;
}

/// SharedPreferences key for the audio passthrough toggle.
const kAudioPassthroughKey = 'dreamplayer.audioPassthrough';

/// Whether audio passthrough is enabled (Android only).
///
/// When enabled AND an HDMI output is detected, ExoPlayer routes
/// compressed surround formats (AC3, E-AC3, DTS, DTS-HD, TrueHD)
/// through AudioTrack passthrough mode - the encoded bitstream goes
/// to the TV / soundbar / AVR for decoding.
Future<bool> isAudioPassthroughEnabled() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(kAudioPassthroughKey) ?? false;
}

/// Whether an HDMI audio output (TYPE_HDMI / ARC / EARC) is currently
/// connected (Android only). The MPV AC3-transcode path
/// (`af=lavcac3enc` + `audio-spdif=ac3`) is only safe when the AO can take
/// IEC61937, i.e. on HDMI - so it is gated on this, mirroring
/// `PlayerCodecs.transcodeAc3Active` on the Media3 side.
Future<bool> hasHdmiAudioOutput() async {
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    final r = await _deviceChannel.invokeMethod<bool>('hasHdmiAudioOutput');
    return r ?? false;
  } catch (_) {
    return false;
  }
}

/// Native Android TV / Fire TV check straight from the `dreamplayer/device`
/// channel (isTvBox: TV ui mode, leanback / Fire TV feature flags). Used to
/// gate the HDMI-only MPV audio paths (spdif passthrough, lavcac3enc
/// transcode) to TV - phones can misreport TYPE_HDMI (USB-C alt mode), which
/// would otherwise stall playback.
Future<bool> nativeIsTvDevice() async {
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    return await _deviceChannel.invokeMethod<bool>('isTv') ?? false;
  } catch (_) {
    return false;
  }
}

/// SharedPreferences key for the swipe-gestures toggle.
const kSwipeGesturesKey = 'dreamplayer.swipeGestures';

/// Whether vertical swipe gestures (brightness/volume) are enabled in the
/// player. Default true (on for phones/tablets, never fires on TV).
Future<bool> areSwipeGesturesEnabled() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(kSwipeGesturesKey) ?? true;
}

/// SharedPreferences key for the picture-in-picture auto-entry toggle.
const kPipEnabledKey = 'dreamplayer.pipEnabled';



/// Whether leaving the app while a video plays auto-enters picture-in-
/// picture. Default true. Only the automatic HOME/recents entry respects
/// this - the player ⋮-sheet row is an explicit user action and always
/// enters.
Future<bool> isPipEnabled() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(kPipEnabledKey) ?? true;
}
