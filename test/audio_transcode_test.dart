import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/services/audio_transcode_store.dart';

/// Issue #70: "Transcode audio to AC3 (Dolby Digital)" for HDMI receivers that
/// only support AC3. The Android Media3 path re-encodes decoded PCM to AC3 via
/// a minimal FFmpeg AC3-encoder JNI lib (same encoder as Kodi's AEEncoderFFmpeg)
/// and writes it IEC61937-packed to an AudioTrack; AC3 bitstreams still pass
/// through untouched. Pins the whole chain.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AudioTranscodeStore', () {
    test('pref key, default off, persists', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await AudioTranscodeStore.load(), isFalse);
      await AudioTranscodeStore.save(true);
      expect(await AudioTranscodeStore.load(), isTrue);
      expect(AudioTranscodeStore.prefsKey, 'dreamplayer.audioTranscodeAc3');
    });
  });

  group('native wiring (source-reading)', () {
    final root = Directory.current.path;
    String read(String p) => File('$root/$p').readAsStringSync();

    test('PlayerCodecs: transcode active only with pref + HDMI (or debug force)', () {
      final kt = read('android/app/src/main/kotlin/com/dreamplayer/app/PlayerCodecs.kt');
      expect(kt, contains('flutter.dreamplayer.audioTranscodeAc3'));
      expect(kt, contains('fun transcodeAc3Active(context: Context): Boolean'));
      expect(kt, contains('hasHdmiOutput(context)'));
      expect(kt, contains('audioTranscodeAc3Force')); // test escape hatch
      // AC3 and DTS can pass through when transcoding:
      expect(kt, contains('fun passthroughFormatWithTranscode('));
      expect(kt, contains('mimeType == MimeTypes.AUDIO_AC3'));
      expect(kt, contains('mimeType == MimeTypes.AUDIO_DTS'));
      // selector uses the effective rule
      expect(kt, contains('effectivePassthroughFormat(context, mimeType)'));
    });

    test('DreamRenderersFactory wraps the audio sink when transcoding is active', () {
      final f = read('android/app/src/main/kotlin/com/dreamplayer/app/DreamRenderersFactory.kt');
      expect(f, contains('if (PlayerCodecs.transcodeAc3Active(context))'));
      expect(f, contains('Ac3TranscodeSink(context, base)'));
    });

    test('Ac3TranscodeSink: PCM -> AC3 encoder -> IEC61937 AudioTrack; bitstreams delegate', () {
      final sink = read('android/app/src/main/kotlin/com/dreamplayer/app/Ac3TranscodeSink.kt');
      expect(sink, contains('AudioFormat.ENCODING_IEC61937'));
      expect(sink, contains('Ac3Encoder.nativeEncode('));
      expect(sink, contains('packAc3Iec61937('));
      expect(sink, contains('ForwardingAudioSink')); // bitstream passthrough via delegate
    });

    test('IEC packer + JNI encoder exist and CMake links the prebuilt ac3-only ffmpeg', () {
      final enc = read('android/app/src/main/kotlin/com/dreamplayer/app/Ac3Encoder.kt');
      expect(enc, contains('fun packAc3Iec61937(frame: ByteArray): ByteArray'));
      // little-endian header (native uint16_t like Kodi): Pa=0xF872 -> [0x72, 0xF8]
      expect(enc, contains('0x72.toByte()'));
      expect(enc, contains('System.loadLibrary("ac3enc")'));
      expect(enc, contains('AV_CODEC_ID_AC3'));
      final c = read('android/app/src/main/cpp/ac3enc_jni.c');
      expect(c, contains('avcodec_find_encoder(AV_CODEC_ID_AC3)'));
      expect(c, contains('AV_SAMPLE_FMT_S32P')); // ac3_fixed accepts S32P, not S16P
      final cmake = read('android/app/src/main/cpp/CMakeLists.txt');
      // PR #73 added the TrueHD decoder JNI next to the AC3 encoder
      expect(cmake, contains('add_library(ac3enc SHARED ac3enc_jni.c truehd_jni.c)'));
      expect(cmake, contains('target_link_libraries(ac3enc avcodec swresample avutil'));
    });

    test('ffmpeg ac3 build script pins encoder + truehd decoder for both ABIs', () {
      final sh = read('tool/build_ffmpeg_ac3.sh');
      expect(sh, contains('--disable-everything --enable-encoder=ac3_fixed'));
      expect(sh, contains('--enable-decoder=truehd,mlp --enable-parser=mlp'));
      expect(sh, contains('arm64-v8a'));
      expect(sh, contains('armeabi-v7a'));
    });

    test('release.yml builds the ac3 ffmpeg libs before the APKs', () {
      final yml = read('.github/workflows/release.yml');
      final at = yml.indexOf('build_ffmpeg_ac3.sh');
      expect(at, greaterThan(-1));
      expect(at, lessThan(yml.indexOf('flutter build apk --release')));
    });

    test('settings exposes the toggle (Android only) in the Audio section', () {
      final s = read('lib/screens/settings_screen.dart');
      expect(s, contains("title: const Text('Transcode audio to AC3 (Dolby Digital)')"));
      expect(s, contains('AudioTranscodeStore.save(value)'));
      expect(s, contains('if (defaultTargetPlatform == TargetPlatform.android)'));
      expect(s, contains('_audioTranscodeAc3'));
    });
  });

  // 2026-11-30: MPV no longer does audio-spdif passthrough or AC3 transcode.
  // Audio uses Media3 on all platforms (Media3 has proper IEC61937
  // AudioTrack passthrough; mpv's bundled libmpv on Android uses `ao=audiotrack`
  // which is PCM-only and cannot take IEC61937 bitstream frames). `_mpvSpdifAndAf`
  // always returns `('', '')` - MPV decodes everything to PCM.
  group('mpv audio-spdif passthrough (never - PCM only on MPV)', () {
    final root = Directory.current.path;
    final src = File('$root/lib/screens/player_screen.dart').readAsStringSync();

    test('_mpvSpdifAndAf always returns empty (PCM only, no passthrough)', () {
      expect(src, contains("Future<(String, String)> _mpvSpdifAndAf() async => ('', '');"));
      // MPV never sets audio-spdif or af - ao=audiotrack is PCM-only
      expect(src, isNot(contains("await platform.setProperty('audio-spdif',")));
      expect(src, isNot(contains("await platform.setProperty('af',")));
      expect(src, isNot(contains("lavcac3enc")));
    });

    test('audio stays on Media3 for passthrough (not MPV)', () {
      // Audio is locked to Media3: _engine = PlayEngine.media3 for isAudioFile
      expect(src.contains('late final PlayEngine _engine = isAudioFile('), isTrue);
      expect(src.contains('? PlayEngine.media3'), isTrue);
      expect(src, isNot(contains('Platform.isAndroid ? PlayEngine.mpv : PlayEngine.media3')));
    });

    test('HDMI gate still exists in tv_helper (Media3 transcode path uses it)', () {
      final tv = File('$root/lib/utils/tv_helper.dart').readAsStringSync();
      expect(tv, contains("invokeMethod<bool>('hasHdmiAudioOutput')"));
      expect(tv, contains('Future<bool> hasHdmiAudioOutput()'));
    });

    test('AC3-transcode and passthrough toggles shown on all Android (HDMI checked at runtime)', () {
      final s = File('$root/lib/screens/settings_screen.dart').readAsStringSync();
      // rows gated on Android only (not isTv) - some HDMI boxes aren't
      // detected as TV by isTvMode; native side checks HDMI at runtime.
      expect(s, contains('if (defaultTargetPlatform == TargetPlatform.android)'));
      expect(s, contains('Transcode audio to AC3 (Dolby Digital)'));
      expect(s, contains('settingsAudioPassthrough'));
    });

    test('Media3 has its own Ac3TranscodeSink for the Media3 engine path', () {
      final kt = File('$root/android/app/src/main/kotlin/com/dreamplayer/app/DreamRenderersFactory.kt').readAsStringSync();
      expect(kt, contains('Ac3TranscodeSink'));
      // player_screen.dart should NOT reference Ac3TranscodeSink (that's Media3/native)
      expect(src.contains('Ac3TranscodeSink'), isFalse);
    });
  });
}
