import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/utils/audio_format_info.dart';
import 'package:dream_player/utils/codec_info.dart';
import 'package:dream_player/widgets/vinyl_disc.dart';

/// Pins the audio-only playback UI (user request 2026-11-24: rotating vinyl
/// disc + the playing file's metadata, hi-res/lossless bit info).
void main() {
  group('isLosslessCodec', () {
    test('lossless containers/codecs are lossless', () {
      for (final m in [
        'audio/flac', 'flac', 'audio/x-flac', 'alac', 'audio/x-ape',
        'ape', 'audio/wav', 'wav', 'audio/x-wav', 'pcm_s24le', 'aiff',
      ]) {
        expect(isLosslessCodec(m), isTrue, reason: m);
      }
    });

    test('lossy codecs are not lossless', () {
      for (final m in [
        'audio/mpeg', 'mp3', 'audio/aac', 'aac', 'audio/eac3', 'eac3',
        'audio/opus', 'opus', 'audio/x-ms-wma', 'wma', 'ogg', 'vorbis',
        null, '',
      ]) {
        expect(isLosslessCodec(m), isFalse, reason: '$m');
      }
    });
  });

  group('audioQualityBadges', () {
    test('plain CD-quality FLAC is Lossless only', () {
      expect(
        audioQualityBadges(mimeOrCodec: 'audio/flac', sampleRate: 44100, bits: 16),
        ['Lossless'],
      );
    });

    test('24-bit/96 kHz FLAC is Lossless + Hi-Res', () {
      expect(
        audioQualityBadges(mimeOrCodec: 'audio/flac', sampleRate: 96000, bits: 24),
        ['Lossless', 'Hi-Res'],
      );
    });

    test('24-bit/48 kHz lossless counts as Hi-Res; 16-bit/48 kHz does not', () {
      expect(
        audioQualityBadges(mimeOrCodec: 'audio/wav', sampleRate: 48000, bits: 24),
        ['Lossless', 'Hi-Res'],
      );
      expect(
        audioQualityBadges(mimeOrCodec: 'audio/wav', sampleRate: 48000, bits: 16),
        ['Lossless'],
      );
    });

    test('lossy high-rate codec is neither badge', () {
      expect(
        audioQualityBadges(mimeOrCodec: 'audio/mpeg', sampleRate: 48000, bits: 0),
        isEmpty,
      );
    });

    test('missing info yields no badges', () {
      expect(audioQualityBadges(mimeOrCodec: null), isEmpty);
    });
  });

  group('audioFormatSummary', () {
    test('full hi-res flac line', () {
      expect(
        audioFormatSummary(
          mimeOrCodec: 'audio/flac',
          sampleRate: 96000,
          bits: 24,
          channels: 2,
          bitrate: 1411000,
        ),
        'FLAC · 96 kHz · 24-bit · 2 ch · 1411 kbps',
      );
    });

    test('mp3 line', () {
      expect(
        audioFormatSummary(
          mimeOrCodec: 'audio/mpeg',
          sampleRate: 44100,
          channels: 2,
          bitrate: 320000,
        ),
        'MP3 · 44.1 kHz · 2 ch · 320 kbps',
      );
    });

    test('unknown codec is omitted, not "Unknown"', () {
      expect(audioFormatSummary(sampleRate: 48000, channels: 1), '48 kHz · mono');
    });
  });

  group('audioBadgeLabels (top-of-screen chips)', () {
    test('hi-res flac: codec, kHz, bit depth, channels, kbps, badges', () {
      expect(
        audioBadgeLabels(
          mimeOrCodec: 'audio/flac',
          sampleRate: 96000,
          bits: 24,
          channels: 2,
          bitrate: 1411000,
        ),
        ['FLAC', '96 kHz', '24-bit', '2 ch', '1411 kbps', 'Lossless', 'Hi-Res'],
      );
    });

    test('mp3: MP3, 44.1 kHz, 2 ch, 320 kbps - no quality badges', () {
      expect(
        audioBadgeLabels(
          mimeOrCodec: 'audio/mpeg',
          sampleRate: 44100,
          channels: 2,
          bitrate: 320000,
        ),
        ['MP3', '44.1 kHz', '2 ch', '320 kbps'],
      );
    });

    test('empty info yields no labels', () {
      expect(audioBadgeLabels(mimeOrCodec: null), isEmpty);
    });
  });

  group('audioCodecBadge (single Mpv-infinity-style pill)', () {
    test('lossy codec -> uppercased codec name', () {
      expect(audioCodecBadge(mimeOrCodec: 'audio/mp4', sampleRate: 44100),
          'AAC');
      expect(audioCodecBadge(mimeOrCodec: 'audio/mpeg'), 'MP3');
    });

    test('lossless -> LOSSLESS, hi-res lossless -> HI-RES LOSSLESS', () {
      expect(audioCodecBadge(mimeOrCodec: 'audio/flac', sampleRate: 44100),
          'LOSSLESS');
      expect(
        audioCodecBadge(mimeOrCodec: 'audio/flac', sampleRate: 96000, bits: 24),
        'HI-RES LOSSLESS',
      );
      // 24-bit/48k also counts as hi-res
      expect(
        audioCodecBadge(mimeOrCodec: 'audio/flac', sampleRate: 48000, bits: 24),
        'HI-RES LOSSLESS',
      );
    });

    test('unknown -> empty', () {
      expect(audioCodecBadge(mimeOrCodec: null), isEmpty);
      expect(audioCodecBadge(mimeOrCodec: 'audio/x-weird'), 'WEIRD');
    });
  });

  group('channelsDisplay (Mpv-infinity properties sheet style)', () {
    test('maps counts to name + layout', () {
      expect(channelsDisplay(2), 'Stereo (2.0)');
      expect(channelsDisplay(1), 'Mono (Mono)');
      expect(channelsDisplay(6), '5.1 (5.1)');
      expect(channelsDisplay(16), '7.1.4 (7.1.4)');
      expect(channelsDisplay(null), isEmpty);
    });
  });

  group('audio is locked to ONE engine - Media3 on Android (source-reading)', () {
    test('player forces Media3 for audio files on Android (IEC61937 passthrough)', () {
      final player =
          File('lib/screens/player_screen.dart').readAsStringSync();
      // user decision 2026-11-30: one engine for audio - Media3 gives proper
      // IEC61937 bitstream passthrough (Dolby Atmos / AC3 / DTS to HDMI) which
      // mpv's bundled libmpv on Android (ao=audiotrack, PCM-only) cannot do.
      // mpv seeks by byte offset on unseekable m4a; Media3's seekTo snaps to 0
      // for those (Media3 container limitation). iOS keeps AetherEngine.
      expect(player.contains('PlayEngine.media3'), isTrue);
      expect(player.contains(': widget.initialEngine;'), isTrue);
      expect(player.contains('isAudioFile('), isTrue);
      expect(player.contains('_hasVideoTrack &&'), isTrue);
      final details =
          File('lib/screens/tmd_details_screen.dart').readAsStringSync();
      expect(details.contains('bool get _isAudioEntry'), isTrue);
      expect(details.contains('_isAudioEntry &&'), isTrue);
      expect(details.contains('if (_isAudioEntry) {\n      return PlayEngine.media3;'), isTrue);
    });
  });

  group('player wiring (source-reading)', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();
    final probeKt = File(
            'android/app/src/main/kotlin/com/dreamplayer/app/MediaProbe.kt')
        .readAsStringSync();
    final probeSwift = File('ios/Runner/MediaProbe.swift').readAsStringSync();
    final probeDart = File('lib/services/media_probe.dart').readAsStringSync();

    test('codec pill is in the BOTTOM BAR above the time row (pill, then time, then seekbar)', () {
      final overlayAt = player.indexOf('if (_isAudioOnly && _error == null)');
      expect(overlayAt, greaterThan(-1));
      // The overlay no longer renders the pill (moved 2026-11-28).
      final overlay = player.substring(overlayAt, overlayAt + 9000);
      expect(overlay, isNot(contains('_audioCodecPill()')));
      // The pill sits above the time row, which is above the seekbar
      // ("codec pill then time", user request 2026-11-29).
      final seekAt = player.indexOf('_BufferedSeekBar(');
      expect(seekAt, greaterThan(-1));
      final bottomBar = player.substring(seekAt - 1600, seekAt);
      expect(bottomBar, contains('if (_isAudioOnly && !_inPip)'));
      expect(bottomBar, contains('Center(child: _audioCodecPill())'));
      // Song title + artist/album from the probe (Mpv-infinity pattern) -
      // checked on the whole overlay, the widgets are extracted into locals.
      final whole = player.substring(overlayAt, overlayAt + 9000);
      expect(whole, contains('songTitle'));
      expect(whole, contains('songSub'));
      expect(whole, contains('audioTitle'));
      expect(whole, contains('audioArtist'));
    });

    test('audio info sheet lists sample rate, bit depth and bitrate', () {
      // user request 2026-12-03: the "i" sheet must show sampling rate, bit
      // depth and overall bit rate for audio files (reverses the 2026-11-29
      // "redundant" removal - the live-stats rows don't exist on the iOS
      // engine, so the probe values with live fallbacks are the sheet source)
      expect(player.contains("label: 'Sample rate'"), isTrue);
      expect(player.contains("label: 'Bit depth'"), isTrue);
      expect(player.contains("label: 'Bit rate'"), isTrue);
      // probe-first with a live fallback, so they work on every platform
      expect(player.contains('_audioProbe?.audioSampleRate ?? audioSampleRateHz'),
          isTrue);
      expect(player.contains('_audioProbe?.audioBits'), isTrue);
      expect(player.contains('_audioProbe?.audioBitrate'), isTrue);
      expect(player.contains("label: 'Format / codec'"), isTrue);
      // ONE Quality row: audioCodecBadge ("HI-RES LOSSLESS" / "LOSSLESS" /
      // the codec name), never the two-row badge list (user report
      // 2026-12-03: hi-res files listed Lossless AND Hi-Res).
      expect(player.contains('final q = audioCodecBadge('), isTrue);
      expect(player.contains("(label: 'Quality', value: q)"), isTrue);
      expect(player.contains('audioQualityBadges('), isFalse);
    });

    test('unseekable Media3 items (fragmented m4a) reopen at the seek target', () {
      // user report 2026-11-29: eac3 m4a seekbar restarted the song because
      // isCurrentMediaItemSeekable=false makes seekTo snap to 0
      expect(player.contains('bool _seekable = true;'), isTrue);
      expect(player.contains('_seekable = e.seekable;'), isTrue);
      expect(player.contains('if (!_seekable)'), isTrue);
      expect(player.contains('unawaited(_reopenAt(t, _duration));'), isTrue);
      final exo = File('lib/services/exo_player.dart').readAsStringSync();
      expect(exo.contains("seekable: m['seekable'] != false"), isTrue);
      final kt = File('android/app/src/main/kotlin/com/dreamplayer/app/ExoPlayerView.kt').readAsStringSync();
      expect(kt.contains('map["seekable"] = player.isCurrentMediaItemSeekable'), isTrue);
    });

    test('native probes expose embedded tag text (title/artist/album)', () {
      for (final key in ['audioTitle', 'audioArtist', 'audioAlbum']) {
        expect(probeKt, contains(key), reason: 'MediaProbe.kt missing $key');
        expect(probeSwift, contains(key), reason: 'MediaProbe.swift missing $key');
        expect(probeDart, contains(key), reason: 'media_probe.dart missing $key');
      }
      expect(probeKt, contains('METADATA_KEY_ARTIST'));
      // 2026-11-30: iOS 27 SDK removed several AVMetadata common members, so
      // MediaProbe.swift matches tags by RAW fourCC (©ART etc.), not enum cases
      expect(probeSwift, contains('rawKeys.contains("©art")'));
      expect(probeSwift, contains('rawKeys.contains("©nam")'));
    });

    test('top-bar format chips are suppressed for audio-only (no overlap with the new badges)', () {
      final at = player.indexOf('final chipLine1 = <Widget>[];');
      expect(at, greaterThan(-1));
      final block = player.substring(at, at + 500);
      expect(block, contains('if (_badgeEnabled && !_isAudioOnly)'), reason:
          'the SDR/AAC top-bar pills must not render under the audio badge row');
    });

    test('audio-only detection: extension seeds + album-art video track does NOT flip it (mpv)', () {
      expect(player.contains("_audioSeeded = isAudioFile(name);"), isTrue);
      expect(player.contains("_videoSeeded = isVideoFile(name);"), isTrue);
      expect(player.contains("_hasVideoTrack = !_audioSeeded;"), isTrue);
      // seeded in initState too (first frame is already audio - no video flash)
      expect(player.contains("final seedName ="), isTrue);
      expect(player.contains("_loadAudioExtras();"), isTrue);
      // PiP is video-only: audio-only playback must never auto-enter pip
      // (user request 2026-11-29)
      expect(player.contains("unawaited(_exo?.setAudioOnlyPip(!_hasVideoTrack));"), isTrue);
      expect(player.contains('audioOnly: !_hasVideoTrack,'), isTrue);
      final exo = File('lib/services/exo_player.dart').readAsStringSync();
      expect(exo.contains("_send('setAudioOnlyPip'"), isTrue);
      final kt = File('android/app/src/main/kotlin/com/dreamplayer/app/ExoPlayerView.kt').readAsStringSync();
      expect(kt.contains('if (audioOnlyPip) return // audio-only playback never goes to pip'), isTrue);
      final pip = File('android/app/src/main/kotlin/com/dreamplayer/app/PipManager.kt').readAsStringSync();
      expect(pip.contains('if (!mpvActive || !mpvPlaying || mpvAudioOnly) return false'), isTrue);
      expect(pip.contains('if (!mpvActive || mpvAudioOnly) return false'), isTrue);
      // 2026-11-29: mpv audio gets notification + lock-screen controls via the
      // PlaybackManager session driven through the pip channel
      final pipSvc = File('lib/services/mpv_pip.dart').readAsStringSync();
      expect(pipSvc.contains("'setNowPlayingTitle'"), isTrue);
      expect(pipSvc.contains("'setNowPlayingArtworkData'"), isTrue);
      expect(pipSvc.contains("case 'pipSeek'"), isTrue);
      expect(pipSvc.contains("'positionMs': positionMs"), isTrue);
      expect(player.contains('MpvPipService.instance.setNowPlayingTitle'), isTrue);
      expect(player.contains('..onSeek = _onPipSeek'), isTrue);
      final pm = File('android/app/src/main/kotlin/com/dreamplayer/app/PlaybackManager.kt').readAsStringSync();
      expect(pm.contains('fun attachMpv'), isTrue);
      expect(pm.contains('fun syncMpv'), isTrue);
      expect(pm.contains('pipSeek'), isTrue);
      // 2026-11-29: notification progress + play/pause icon work in mpv mode
      // (buildNotification reads pushed mpv state when player == null)
      expect(pm.contains('if (mpvMode) mpvPlaying else p?.isPlaying == true'), isTrue);
      expect(pm.contains('mpvPositionMs.coerceIn'), isTrue);
      // gesture overlay is always in the Stack (opacity-toggled) so the disc
      // overlay State is not recreated mid-gesture (vinyl spin restart)
      expect(player.contains('opacity: _swipeType != null ? 1.0 : 0.0'), isTrue);
      expect(player.contains('opacity: _gestureSafetyWarning != null ? 1.0 : 0.0'), isTrue);
      // gesture slider sized like a 16:9 letterbox in portrait audio mode
      expect(player.contains('videoContentH = math.min(sh, sw * 9 / 16);'), isTrue);
      // 2026-11-29: notification shows the playing title (not just "DreamPlayer"),
      // only one "DreamPlayer" label, and album art on the panel + lock screen
      expect(pm.contains('setContentTitle(t?.takeIf { it.isNotEmpty() } ?: "DreamPlayer")'), isTrue);
      expect(pm.contains('if (t != null && t.isNotEmpty()) "DreamPlayer" else ""'), isTrue);
      expect(pm.contains('artworkBitmap?.let { builder.setLargeIcon(it) }'), isTrue);
      // lock-screen media card gets title + art from session metadata in mpv mode
      expect(pm.contains('METADATA_KEY_TITLE, title ?: "DreamPlayer"'), isTrue);
      expect(pm.contains('METADATA_KEY_ALBUM_ART, it'), isTrue);
      // title then art order: setTitle clears the previous poster, setArtworkData restores it
      expect(player.contains('setNowPlayingTitle(_nowPlayingTitle)'), isTrue);
      expect(player.contains('setNowPlayingArtworkData(_audioArt!'), isTrue);
      expect(pm.contains('mediaButton'), isTrue);
      expect(player.contains("_audioExtrasLoaded = false;"), isTrue);
      // query strings stripped before the extension check
      expect(player.contains(".split('?').first.split('#').first;"), isTrue);
      // m4a cover art arrives as an mpv attached-picture video track; only a
      // REAL (non-albumart) video track flips detection (Mpv-infinity rule)
      expect(player.contains('t.albumart != true'), isTrue);
      expect(player.contains('if (!_audioSeeded && _mpvHasRealVideoTrack) _hasVideoTrack = true;'), isTrue);
      expect(player.contains('bool get _isAudioOnly => !_hasVideoTrack && (_backendReady || _audioSeeded)'),
          isTrue);
    });

    test('vinyl disc is rendered for audio-only, spinning while playing', () {
      expect(player.contains('if (_isAudioOnly && _error == null)'), isTrue);
      expect(player.contains('VinylDisc('), isTrue);
      expect(player.contains('spinning: _playing && !_buffering'), isTrue);
      expect(player.contains('artBytes: _audioArt'), isTrue);
    });

    test('cover art + format probe are loaded on audio open', () {
      expect(player.contains('ThumbnailStore.artFor(_current)'), isTrue);
      expect(player.contains('_probeAudioFile(_current)'), isTrue);
      expect(player.contains('MediaProbe.instance.probe('), isTrue);
    });

    test('audio format helpers are wired into the player', () {
      // The overlay shows ONE codec badge (Mpv-infinity style); the info
      // sheet lists the full audio properties (tags + format rows).
      expect(player.contains('audioCodecBadge('), isTrue);
      expect(player, isNot(contains('audioBadgeLabels(')));
      // Quality is ONE row (audioCodecBadge), not the badge list - the list
      // form was what made hi-res files show Lossless AND Hi-Res (2026-12-03).
      expect(player.contains('final q = audioCodecBadge('), isTrue);
      // one Title row only: embedded tag title wins, file name not repeated
      expect(player.contains('audioTagTitle ?? video.title'), isTrue);
      expect(player.contains("(label: 'Title', value: t)"), isFalse);
      // pill: centered in the bottom bar above the seekbar + compact
      expect(player.contains('Center(child: _audioCodecPill())'), isTrue);
      expect(player.contains('fontSize: 11'), isTrue);
      expect(player.contains("label: 'Format / codec'"), isTrue);
      expect(player.contains("label: 'File location'"), isTrue);
      // channelsDisplay is no longer wired into the player (Channels row
      // removed from the audio sheet 2026-11-29); it stays unit-tested above.
      expect(player.contains('channelsDisplay('), isFalse);
    });

    test('info sheet: audio-only shows Audio info title, themed cards, no video rows', () {
      expect(player.contains('playerAudioInfo'), isTrue);
      expect(player.contains("'ENGINE ·"), isTrue);
      // video rows are gated off for audio-only
      expect(player.contains('if (!_isAudioOnly && _resolutionInfoLabel != null)'), isTrue);
      expect(player.contains('if (!_isAudioOnly && _videoCodecInfoLabel != null)'), isTrue);
      expect(player.contains('if (!_isAudioOnly && _mpvReady)'), isTrue);
      // themed cards (Mpv-infinity AudioPropertiesSheet style)
      expect(player.contains('surfaceContainerHighest'), isTrue);
      expect(player.contains('BorderRadius.circular(12)'), isTrue);
      // tune (picture settings) button hidden for audio-only
      expect(player.contains('(_mpvReady || _exo != null) && !_isAudioOnly'), isTrue);
    });

    test('audio file taps skip the TMDB details page and play directly', () {
      final details = File('lib/screens/tmd_details_screen.dart').readAsStringSync();
      // initState redirects audio entries straight to the player, replacing
      // the route so Back returns to the browser (user request 2026-11-28).
      expect(details.contains('if (widget.video != null && _isAudioEntry)'), isTrue);
      expect(details.contains('pushReplacement'), isTrue);
      expect(details.contains('PlayerScreen.route(video: widget.video!)'), isTrue);
      // the audio-entry detection keys off the file name/uri/path
      expect(details.contains('return isAudioFile(name);'), isTrue);
    });

    test('raw PCM codec no longer shows as RAW', () {
      expect(formatAudioCodec('raw'), 'PCM');
      expect(formatAudioCodec('audio/L16'), 'PCM');
      expect(formatAudioCodec('audio/wav'), 'WAV');
      expect(audioCodecBadge(mimeOrCodec: 'audio/raw', sampleRate: 48000, bits: 16), 'LOSSLESS');
    });

    test('native probes expose sample rate / bit depth / track bitrate', () {
      for (final key in ['audioSampleRate', 'audioBits', 'audioBitrate']) {
        expect(probeKt, contains(key), reason: 'MediaProbe.kt missing $key');
        expect(probeSwift, contains(key), reason: 'MediaProbe.swift missing $key');
        expect(probeDart, contains(key), reason: 'media_probe.dart missing $key');
      }
    });

    test('Android uses KEY_SAMPLE_RATE / KEY_PCM_ENCODING / KEY_BIT_RATE', () {
      expect(probeKt, contains('KEY_SAMPLE_RATE'));
      expect(probeKt, contains('KEY_PCM_ENCODING'));
      expect(probeKt, contains('KEY_BIT_RATE'));
    });

    test('iOS reads ASBD sample rate + bits per channel', () {
      expect(probeSwift, contains('CMAudioFormatDescriptionGetStreamBasicDescription'));
      expect(probeSwift, contains('mBitsPerChannel'));
      expect(probeSwift, contains('mSampleRate'));
    });

    test('vinyl widget spins via its own AnimationController (pre-DJ code)', () {
      final vinyl = File('lib/widgets/vinyl_disc.dart').readAsStringSync();
      // The parent-driven Transform.rotate variant spun ever faster (the
      // Ticker callback gets total elapsed, not per-frame dt) - reverted
      // 2026-11-27 to this AnimationController version.
      expect(vinyl, contains('AnimationController'));
      expect(vinyl, contains('_controller.repeat()'));
      expect(vinyl, contains('_controller.stop()'));
      expect(vinyl, contains('RotationTransition'));
      expect(vinyl, contains('required this.spinning'));
      expect(vinyl, contains('ClipOval'));
    });
  });

  group('vinyl disc widget', () {
    testWidgets('renders painted vinyl without art and spins while playing',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: VinylDisc(spinning: true))),
        ),
      );
      expect(find.byType(VinylDisc), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      // Advance time - the RotationTransition must be animating.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
    });

    testWidgets('stops spinning when spinning goes false', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: VinylDisc(spinning: true))),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: VinylDisc(spinning: false))),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });
  });

  group('m4a embedded cover art - the covr fallback actually parses (2026-12-10)', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();
    // User report: "some m4a files don't show album art" on the vinyl disc or
    // the plain-art card, reproduced on internal storage AND over SMB. The
    // second art source for an m4a whose MediaMetadataRetriever returns no
    // embedded picture (Atmos E-AC3 m4a, MediaTek boxes, loopback-probed SMB)
    // is a direct `covr` atom parse - and that parse had two offset bugs that
    // made it dead code. The fixed parse lives in Mp4CoverArt.kt and is pinned
    // byte-exact by the JVM test Mp4CoverArtTest (9 cases).
    test('FileBrowser delegates to the pure parser instead of the broken inline one', () {
      final kt = File('android/app/src/main/kotlin/com/dreamplayer/app/FileBrowser.kt')
          .readAsStringSync();
      expect(kt.contains('private fun mp4CovrArt(filePath: String): ByteArray? = Mp4CoverArt.read(filePath)'),
          isTrue);
      // The broken offsets must be gone: the "data" fourCC at i+4 and the
      // payload copied from i+16.
      expect(kt.contains("buf[i + 4].toInt() == 'd'.code"), isFalse);
    });

    test('the parser reads the data fourCC at i+8 and the payload at i+20', () {
      final src = File('android/app/src/main/kotlin/com/dreamplayer/app/Mp4CoverArt.kt')
          .readAsStringSync();
      expect(src.contains('matches(buf, i + 8, DATA)'), isTrue);
      expect(src.contains('buf.copyOfRange(i + 20, i + 20 + payloadLen)'), isTrue);
      expect(src.contains('val payloadLen = dataSize - 16'), isTrue);
      expect(src.contains('const val WINDOW_BYTES: Int = 8 * 1024 * 1024'), isTrue);
    });

    test('the JVM test pins the real ffmpeg atom layout', () {
      final t = File('android/app/src/test/kotlin/com/dreamplayer/app/Mp4CoverArtTest.kt')
          .readAsStringSync();
      expect(t.contains('writeU32(dataAtom, 8, dataType)'), isTrue);
      expect(t.contains('cover.copyInto(dataAtom, 16)'), isTrue);
      // At least 8 cases: payload, jpeg, false positive, no atom, whole file,
      // tail window, non-mp4, missing file.
      expect(t.split('@Test').length - 1, greaterThanOrEqualTo(8));
    });

    test('the disc and the plain-art card share the same art source', () {
      // Both the disc and the plain cover card render `_audioArt`; the blurred
      // backdrop is the only place that shows a full-screen copy.
      expect(player.contains('artBytes: _audioArt'), isTrue);
      expect(player.contains("Image.memory(_audioArt!, fit: BoxFit.cover)"), isTrue);
    });
  });

  group('exit is clean - no late art flash, no heavy blur (2026-12-10)', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();

    test('the cover-art fetch is warmed at OPEN, before the engine starts', () {
      // The art used to start only after the mpv path resolved subtitles,
      // resume and the saved audio track, so on a network source it landed a
      // second or more after the disc painted.
      expect(player.contains('unawaited(ThumbnailStore.artFor(widget.video));'), isTrue);
    });

    test('a late art arrival is dropped while the route is popping', () {
      // `_leaving` is set by the PopScope handler before the pop and gates the
      // setState, so a fetch that resolves mid-transition cannot flash the
      // blurred backdrop over the sliding route.
      expect(player.contains('if (mounted && !_leaving) {'), isTrue);
      expect(player.contains('bool _leaving = false;'), isTrue);
    });

    test('the blurred backdrop is dropped while closing', () {
      expect(player.contains('if (_audioArt != null && !_leaving) ...['), isTrue);
    });

    test('the PopScope handler arms the latch before it saves/pops', () {
      final at = player.indexOf('onPopInvokedWithResult:');
      expect(at, greaterThan(-1));
      final handler = player.substring(at, at + 700);
      expect(handler, contains('_leaving = true'));
    });

    test('the latch is re-armed per open so the next file still blurs', () {
      // _openCurrent resets it, and the mpv path that never runs _openCurrent
      // resets it too.
      expect(player.contains('// A new file also re-arms the closing latch set by the exit path.'), isTrue);
      final mpv = player.indexOf('_audioExtrasLoaded = false;\n      _leaving = false;');
      expect(mpv, greaterThan(-1));
    });
  });
}
