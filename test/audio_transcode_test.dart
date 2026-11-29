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
      // only AC3 passes through when transcoding:
      expect(kt, contains('fun passthroughFormatWithTranscode('));
      expect(kt, contains('if (transcodeActive) return mimeType == MimeTypes.AUDIO_AC3'));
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
      expect(enc, contains('0xF8.toByte()'));
      expect(enc, contains('System.loadLibrary("ac3enc")'));
      expect(enc, contains('AV_CODEC_ID_AC3'));
      final c = read('android/app/src/main/cpp/ac3enc_jni.c');
      expect(c, contains('avcodec_find_encoder(AV_CODEC_ID_AC3)'));
      expect(c, contains('AV_SAMPLE_FMT_S32P')); // ac3_fixed accepts S32P, not S16P
      final cmake = read('android/app/src/main/cpp/CMakeLists.txt');
      expect(cmake, contains('add_library(ac3enc SHARED ac3enc_jni.c)'));
      expect(cmake, contains('target_link_libraries(ac3enc avcodec avutil'));
    });

    test('ffmpeg ac3 build script pins encoder-only build for both ABIs', () {
      final sh = read('tool/build_ffmpeg_ac3.sh');
      expect(sh, contains('--disable-everything --enable-encoder=ac3_fixed'));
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

  // 2026-11-29: MPV must passthrough bitstream audio on HDMI with the FULL
  // codec list, never `ac3` alone (user report: AC3/DTS/E-AC3 played as stereo
  // on MPV after 45bdd5f removed audio-spdif; the ac3-only list was what broke
  // DV/Atmos before). mpv falls back to PCM when the AO cannot take IEC61937.
  group('mpv audio-spdif passthrough (full list, never ac3-only)', () {
    final root = Directory.current.path;
    final src = File('$root/lib/screens/player_screen.dart').readAsStringSync();

    test('audio-spdif set to the full bitstream list, gated on the passthrough pref', () {
      expect(src, contains("'ac3,eac3,dts,dts-hd,truehd'"));
      expect(src, contains("passthrough ? 'ac3,eac3,dts,dts-hd,truehd' : ''"));
      expect(src, contains('isAudioPassthroughEnabled()'));
    });

    test('set before player.open (in _initMpvVideoOutput), never ac3-only', () {
      final init = src.indexOf('Future<void> _initMpvVideoOutput');
      final open = src.indexOf('await player.open(', init);
      final spdif = src.indexOf("'audio-spdif'", init);
      expect(spdif, greaterThan(init));
      expect(spdif, lessThan(open), reason: 'audio-spdif must be set before open so the track inits in passthrough mode');
      // the forbidden narrowing is only ever mentioned as forbidden
      expect(src, isNot(contains("'audio-spdif', 'ac3'")));
      expect(src, contains('NEVER'));
    });

    test('MPV does AC3 transcode itself via lavcac3enc when toggle+HDMI (no engine switch)', () {
      final ps = File('$root/lib/screens/player_screen.dart').readAsStringSync();
      // shared decision helper
      expect(ps, contains('Future<(String, String)> _mpvSpdifAndAf()'));
      // transcode on + HDMI -> ac3-only spdif + lavcac3enc af (mpv manual AUDIO
      // FILTERS: lavcac3enc re-encodes PCM->AC3 via libavcodec, tospdif=yes)
      expect(ps, contains("? 'ac3'"));
      expect(ps, contains("'lavcac3enc=tospdif=yes:bitrate=640'"));
      expect(ps, contains('final hdmi = await hasHdmiAudioOutput();'));
      // TV-only: on non-TV, NO spdif and NO af at all (pure PCM) - phones can
      // misreport TYPE_HDMI (USB-C alt mode) and would otherwise stall
      // (passthrough or lavcac3enc into an AO that cannot take IEC61937).
      expect(ps, contains('final tv = Platform.isAndroid && await nativeIsTvDevice();'));
      expect(ps, contains("if (!tv) return ('', '');"));
      expect(ps, contains('final transcode = ac3Transcode && hdmi;'));
      // helper exists in tv_helper
      final tvh = File('$root/lib/utils/tv_helper.dart').readAsStringSync();
      expect(tvh, contains("invokeMethod<bool>('isTv')"));
      // transcode off -> full bitstream list (never ac3-only), af cleared
      expect(ps, contains("passthrough ? 'ac3,eac3,dts,dts-hd,truehd' : ''"));
      expect(ps, contains("await platform.setProperty('af', af);"));
      // both audio-spdif and af are set pre-open
      expect(ps, contains("await platform.setProperty('audio-spdif', spdif);"));
      // engine is final again - audio stays on mpv, mpv transcodes itself
      expect(ps, contains('late final PlayEngine _engine = isAudioFile('));
      expect(ps, isNot(contains('_engine = PlayEngine.media3;')));
    });

    test('HDMI gate is exposed on dreamplayer/device + Dart helper', () {
      final ma = File('$root/android/app/src/main/kotlin/com/dreamplayer/app/MainActivity.kt').readAsStringSync();
      expect(ma, contains('"hasHdmiAudioOutput" -> result.success(PlayerCodecs.hasHdmiOutput(this))'));
      final tv = File('$root/lib/utils/tv_helper.dart').readAsStringSync();
      expect(tv, contains("invokeMethod<bool>('hasHdmiAudioOutput')"));
      expect(tv, contains('Future<bool> hasHdmiAudioOutput()'));
    });

    test('AC3-transcode and passthrough toggles are TV-only in Settings', () {
      final s = File('$root/lib/screens/settings_screen.dart').readAsStringSync();
      // both rows gated on isTv (hidden on phones - they need HDMI)
      expect(s, contains('if (defaultTargetPlatform == TargetPlatform.android && isTv)'));
      expect(s, contains('Transcode audio to AC3 (Dolby Digital)'));
      expect(s, contains('settingsAudioPassthrough'));
    });

    test('ac3-only spdif is only allowed WITH lavcac3enc in the af chain', () {
      // transcode on -> ac3 spdif + lavcac3enc af (mpv encodes everything to
      // AC3, so narrowing is safe); transcode off -> full list, af cleared.
      // A bare ac3-only list without the encoder stalled DV/Atmos (45bdd5f).
      expect(src.contains("transcode ? 'ac3'") || src.contains("? 'ac3'"), isTrue);
      final helper = src.substring(src.indexOf('_mpvSpdifAndAf'));
      expect(helper.contains("'lavcac3enc=tospdif=yes:bitrate=640'"), isTrue);
      expect(helper.contains("? 'lavcac3enc=tospdif=yes:bitrate=640'"), isTrue);
      // Media3 still has its own transcode sink for the Media3 engine path
      expect(src.contains('Ac3TranscodeSink'), isFalse); // player_screen shouldn't reference it
      final kt = File('$root/android/app/src/main/kotlin/com/dreamplayer/app/DreamRenderersFactory.kt').readAsStringSync();
      expect(kt, contains('Ac3TranscodeSink'));
    });
  });
}
