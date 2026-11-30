import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/services/metadata_check_store.dart';

/// Pins for the Discord bug list of 2026-11-30:
///  1. Settings option to disable the metadata check (direct playback).
///  2. D-pad focus on the details-screen engine buttons (TvFocusWrap on TV).
///  3. (top-right nav during m4a is on-device; the buttons are _TvControlButton)
///  4. Vinyl rotation smoothness (RepaintBoundary + capped image decode).
///  5. Audio-decoder badge shows "Passthrough" when bitstreaming to an AVR.
///  6. Embedded poster fallback parses the MP4 covr atom on boxes whose
///     MediaMetadataRetriever returns no picture.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final root = Directory.current.path;
  String read(String p) => File('$root/$p').readAsStringSync();

  test('MetadataCheckStore: pref key, default ON, persists', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await MetadataCheckStore.load(), isTrue); // default: check metadata
    await MetadataCheckStore.save(false);
    expect(await MetadataCheckStore.load(), isFalse);
    expect(MetadataCheckStore.prefsKey, 'dreamplayer.metadataCheck');
  });

  test('details screen skips metadata lookup when the pref is OFF', () {
    final s = read('lib/screens/tmd_details_screen.dart');
    expect(s, contains('MetadataCheckStore.load()'));
    // audio already skips; video skips when check is off -> pushReplacement player
    expect(s, contains('_isAudioEntry'));
    expect(s, contains('if (mounted && !check)'));
    expect(s, contains('PlayerScreen.route(video: widget.video!)'));
  });

  test('Settings shows the metadata-check toggle in the Metadata section', () {
    final s = read('lib/screens/settings_screen.dart');
    expect(s, contains('MetadataCheckStore.load()'));
    expect(s, contains('Check online metadata before playback'));
    expect(s, contains('MetadataCheckStore.save(value)'));
    expect(s, contains('_metadataCheck'));
  });

  test('engine buttons get TvFocusWrap on TV (D-pad focus ring + traversal)', () {
    final s = read('lib/screens/tmd_details_screen.dart');
    expect(s, contains('Widget _tvWrap(Widget child) => isTvMode(context)'));
    expect(s, contains('TvFocusWrap(margin: EdgeInsets.zero, child: child)'));
    // the MPV engine button and the Play buttons are wrapped
    expect(s, contains('child: _tvWrap(hasResume'));
    expect(s, contains('_tvWrap(FilledButton.icon('));
  });

  test('vinyl disc is rasterized once (RepaintBoundary) and image decode capped', () {
    final s = read('lib/widgets/vinyl_disc.dart');
    expect(s, contains('RepaintBoundary'));
    expect(s, contains('cacheWidth: size.ceil()'));
    expect(s, contains('cacheHeight: size.ceil()'));
    // still spins via its own AnimationController
    expect(s, contains('RotationTransition'));
    expect(s, contains('_controller.repeat()'));
  });

  test('audio decoder badge shows Passthrough when bitstreaming (no decoder)', () {
    final s = read('lib/screens/player_screen.dart');
    expect(s, contains("else if (_liveAudioPassthrough)"));
    expect(s, contains("'Passthrough (a decode)'"));
    // mpv path already had it
    expect(s, contains("'Passthrough (a decode)'"));
  });

  test('Android parses the MP4 covr atom as a cover-art fallback', () {
    final kt = read('android/app/src/main/kotlin/com/dreamplayer/app/FileBrowser.kt');
    expect(kt, contains('private fun mp4CovrArt(filePath: String): ByteArray?'));
    expect(kt, contains('private fun parseCovr(buf: ByteArray): ByteArray?'));
    expect(kt, contains('"covr".toByteArray(Charsets.US_ASCII)'));
    expect(kt, contains('return mp4CovrArt(localPath)'));
    // temp-file path (getThumbnailFile) goes through embeddedArt -> fallback
    expect(kt, contains('embeddedArt(filePath, null, null)'));
  });
}
