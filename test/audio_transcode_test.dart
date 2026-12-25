import 'dart:io';
import 'package:dream_player/l10n/app_localizations.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/services/audio_transcode_store.dart';
import 'package:dream_player/widgets/ac3_volume_controls.dart';

/// Issue #70: "Transcode audio to AC3 (Dolby Digital)" for HDMI receivers that
/// only support AC3. The Android Media3 path re-encodes decoded PCM to AC3 via
/// a minimal FFmpeg AC3-encoder JNI lib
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

  group('AudioTranscodeAllStore', () {
    test('pref key, default off, persists', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await AudioTranscodeAllStore.load(), isFalse);
      await AudioTranscodeAllStore.save(true);
      expect(await AudioTranscodeAllStore.load(), isTrue);
      expect(
        AudioTranscodeAllStore.prefsKey,
        'dreamplayer.audioTranscodeAllFormats',
      );
    });
  });

  group('Ac3VolumeConfig & Ac3VolumeStore', () {
    test('defaults, clamping, mute, linear gains and summary', () async {
      SharedPreferences.setMockInitialValues({});
      final loadedDefault = await Ac3VolumeStore.load();
      expect(loadedDefault.isDefault, isTrue);
      expect(loadedDefault.summaryLabel(), 'Default (0 dB)');

      final g0 = loadedDefault.linearGains();
      expect(g0.front, closeTo(1.0, 1e-6));
      expect(g0.center, closeTo(1.0, 1e-6));
      expect(g0.surround, closeTo(1.0, 1e-6));
      expect(g0.lfe, closeTo(1.0, 1e-6));

      const boosted = Ac3VolumeConfig(
        allDb: 6.0,
        centerDb: 6.0,
        surroundMuted: true,
      );
      await Ac3VolumeStore.save(boosted);
      final reloaded = await Ac3VolumeStore.load();
      expect(reloaded.allDb, 6.0);
      expect(reloaded.centerDb, 6.0);
      expect(reloaded.surroundMuted, isTrue);
      expect(reloaded.summaryLabel(), 'All +6 dB · C +6 dB · S Mute');

      final g1 = reloaded.linearGains();
      expect(g1.front, closeTo(1.99526, 1e-3)); // +6 dB
      expect(g1.center, closeTo(3.98107, 1e-3)); // +12 dB
      expect(g1.surround, 0.0); // muted
      expect(g1.lfe, closeTo(1.99526, 1e-3));

      final mutedAll = boosted.copyWith(allMuted: true);
      final g2 = mutedAll.linearGains();
      expect(g2.front, 0.0);
      expect(g2.center, 0.0);
      expect(g2.surround, 0.0);
      expect(g2.lfe, 0.0);
      expect(mutedAll.summaryLabel(), 'All Muted');
    });
  });

  group('Ac3VolumeControls D-pad & layout', () {
    testWidgets('omits +/- buttons; Left/Right adjust while Up/Down move focus',
        (tester) async {
      var latest = Ac3VolumeConfig.defaults;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) => Ac3VolumeControls(
                  config: latest,
                  transcodeAllFormats: true,
                  onChanged: (next) => setState(() => latest = next),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.remove), findsNothing);
      expect(find.byIcon(Icons.add), findsNothing);
      expect(find.byType(Slider), findsNWidgets(4));
      expect(
        find.text('Applies to all audio formats (transcoded to AC-3).'),
        findsOneWidget,
      );

      // Focus the first _DpadChannelSlider deterministically via its
      // AnimatedContainer child (which sits directly under our Focus node and
      // above ExcludeFocus).
      final firstContainer = find
          .ancestor(
            of: find.byType(SliderTheme).first,
            matching: find.byType(AnimatedContainer),
          )
          .first;
      Focus.of(tester.element(firstContainer)).requestFocus();
      await tester.pump();
      expect(Focus.of(tester.element(firstContainer)).hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(latest.allDb, 1.0);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(latest.allDb, 0.0);

      // Up/Down must move focus to another UI control without changing value.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(latest.allDb, 0.0);
      expect(latest.frontDb, 0.0);
      expect(Focus.of(tester.element(firstContainer)).hasFocus, isFalse);

      // Re-focus and test D-pad Up moves back to All Channels Mute button.
      Focus.of(tester.element(firstContainer)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(latest.allDb, 0.0);
      expect(Focus.of(tester.element(firstContainer)).hasFocus, isFalse);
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
      // little-endian header (native uint16_t): Pa=0xF872 -> [0x72, 0xF8]
      expect(enc, contains('0x72.toByte()'));
      expect(enc, contains('System.loadLibrary("ac3enc")'));
      expect(enc, contains('AV_CODEC_ID_AC3'));
      final c = read('android/app/src/main/cpp/ac3enc_jni.c');
      expect(c, contains('avcodec_find_encoder(AV_CODEC_ID_AC3)'));
      expect(c, contains('AV_SAMPLE_FMT_S32P')); // ac3_fixed accepts S32P, not S16P
      final cmake = read('android/app/src/main/cpp/CMakeLists.txt');
      // PR #73 added the TrueHD decoder JNI next to the AC3 encoder
      expect(cmake, contains('add_library(ac3enc SHARED ac3enc_jni.c truehd_jni.c)'));
      // Regression pin (2026-12-03): Media3 already splits TrueHD into
      // per-sample access units; routing them through FFmpeg's MLP
      // parser emitted ZERO packets, so the decoder never ran and TrueHD
      // files hung in BUFFERING forever. Samples must go straight to
      // avcodec_send_packet. Comments are stripped so the note in the header
      // about WHY the parser was removed cannot satisfy or break the pin.
      final truehdRaw = read('android/app/src/main/cpp/truehd_jni.c');
      final truehd =
          truehdRaw.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '').replaceAll(RegExp(r'//[^\n]*'), '');
      expect(truehd, contains('decode_one_packet(d, (const uint8_t *)in, length'));
      expect(truehd, isNot(contains('av_parser_parse2')));
      expect(cmake, contains('target_link_libraries(ac3enc avcodec swresample avutil'));
    });

    test('ffmpeg ac3 build script pins encoder+truehd+swresample build for both ABIs', () {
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

    // 2026-12-09 regression (contributor's Amlogic/Android-11 box, worked in
    // PR #73, broke in the v0.5.9 release): the deadlock watchdog counted
    // EVERY failed drain as a deadlock. drainPending returns false whenever
    // the AC3 AudioTrack's buffer is momentarily full, which is normal start-up
    // backpressure on any box where Media3's decoder fills ahead of the
    // bitstream - so a HEALTHY track was force-downgraded to PCM mid-playback
    // and the AVR stopped receiving AC3. Liveness must be proven, not assumed.
    test('the AC3 deadlock watchdog proves liveness before falling back to PCM',
        () {
      final sink = read('android/app/src/main/kotlin/com/dreamplayer/app/Ac3TranscodeSink.kt');
      // The AudioTrack's playback head is the liveness signal: a track that
      // advances it is consuming audio even while its queue is full.
      expect(sink, contains('playbackHeadPosition'));
      // An advancing head resets the streak instead of counting toward it.
      final start = sink.indexOf('private fun checkAudioDeadlock');
      expect(start, greaterThan(0));
      final body = sink.substring(start, start + 1800);
      expect(body, contains('failStreak = 0'));
      // A frozen head needs BOTH a streak AND a minimum elapsed time, so a
      // slow HAL ramp (seconds) can never look like a deadlock.
      expect(body, contains('elapsedRealtime'));
      expect(body, contains('frozenFor'));
    });

    test('settings exposes the toggle (Android only) in the Audio section', () {
      final s = read('lib/screens/settings_screen.dart');
      expect(s, contains('settingsTranscodeAc3'));
      expect(s, contains('settingsTranscodeAll'));
      expect(s, contains('AudioTranscodeStore.save(value)'));
      expect(s, contains('AudioTranscodeAllStore.save(value)'));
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
      expect(s, contains('settingsTranscodeAc3'));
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
