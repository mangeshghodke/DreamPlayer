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
    // decode at PHYSICAL render size (logical x DPR), else art is low-quality
    // on hi-DPI screens (Discord report 2026-11-30)
    expect(s, contains('MediaQuery.devicePixelRatioOf(context)'));
    expect(s, contains('cacheWidth: px'));
    expect(s, contains('final px = (size * dpr).ceil();'));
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

  test('TV focus uses scale+tint, NO blue ring (Nova/Just Player style)', () {
    final tile = read('lib/widgets/tv_tile.dart');
    expect(tile.contains('border: Border.all('), isFalse);
    expect(tile.contains('boxShadow'), isFalse);
    expect(tile.contains('AnimatedScale'), isTrue);
    final ps = read('lib/screens/player_screen.dart');
    final btn = ps.substring(ps.indexOf('class _TvControlButtonState'));
    expect(btn.contains('border: Border.all('), isFalse);
    expect(btn.contains('boxShadow'), isFalse);
    expect(btn.contains('alwaysShowHighlight'), isTrue);
    final tf = read('lib/widgets/tv_text_field.dart');
    expect(tf.contains('border: Border.all('), isFalse);
    expect(tf.contains('boxShadow'), isFalse);
    // on TV, autofocus targets the outer D-pad node, not the IME-opening inner
    expect(tf, contains('autofocus: widget.autofocus && !tv'));
    expect(tf, contains('autofocus: widget.autofocus,'));
  });

  test('search/login fields are TV-safe (TvTextField, no IME trap on TV)', () {
    final smb = read('lib/screens/smb_screen.dart');
    expect(smb, contains('TvTextField('));
    expect(smb, contains('autofocus: !isTvMode(context)'));
  });

  test('Android parses the MP4 covr atom as a cover-art fallback', () {
    // The parse moved to Mp4CoverArt.kt (2026-12-10) so it is JVM-testable:
    // the inline version checked the atom's SIZE field for the "data" fourCC
    // and never matched, so an m4a whose extractor returns no embedded
    // picture showed no album art at all. See Mp4CoverArtTest.
    final kt = read('android/app/src/main/kotlin/com/dreamplayer/app/FileBrowser.kt');
    expect(kt, contains('private fun mp4CovrArt(filePath: String): ByteArray? = Mp4CoverArt.read(filePath)'));
    expect(kt, contains('return mp4CovrArt(localPath)'));
    // temp-file path (getThumbnailFile) goes through embeddedArt -> fallback
    expect(kt, contains('embeddedArt(filePath, null, null)'));
    final pure = read('android/app/src/main/kotlin/com/dreamplayer/app/Mp4CoverArt.kt');
    expect(pure, contains('"covr".toByteArray(Charsets.US_ASCII)'));
    expect(pure, contains('matches(buf, i + 8, DATA)'));
  });
}
