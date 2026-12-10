import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:dream_player/utils/remote_head_fetch.dart';

/// Remote audio metadata (embedded tags + cover art) must be read from the
/// FILE ITSELF for every source - local, content://, smb://, http(s) (WebDAV,
/// Jellyfin, UPnP), ftp(s) - not just local files. TMDB stays video-only by
/// design, so audio never resolves there; the in-file metadata is the only
/// source. These tests pin the wiring: pure helpers are unit-tested, the
/// native/Dart plumbing is pinned by reading the sources (the player screen
/// needs a live platform view, so it cannot be pumped as a widget).
void main() {
  group('needsTempDownload', () {
    test('ftp/sftp need a Dart-side temp download', () {
      expect(needsTempDownload('ftp://nas/music/a.flac', false), isTrue);
      expect(needsTempDownload('ftps://nas/a.mp3', false), isTrue);
      expect(needsTempDownload('sftp://nas/a.wav', false), isTrue);
    });

    test('self-signed http needs it, plain http and smb do not', () {
      expect(needsTempDownload('https://nas:5006/a.m4a', true), isTrue);
      expect(needsTempDownload('http://nas:8096/a.flac', true), isTrue);
      expect(needsTempDownload('https://nas:5006/a.m4a', false), isFalse);
      expect(needsTempDownload('http://192.168.1.16:8096/a.mkv', false), isFalse);
      expect(needsTempDownload('smb://srv/share/a.flac', false), isFalse);
      expect(needsTempDownload('/storage/emulated/0/a.mp3', false), isFalse);
      expect(needsTempDownload(null, false), isFalse);
    });
  });

  group('extensionOf', () {
    test('extracts a lowercased dot-extension from uris and paths', () {
      expect(extensionOf('smb://srv/share/Album/Song.M4A'), '.m4a');
      expect(extensionOf('https://x/y/track.flac?token=abc'), '.flac');
      expect(extensionOf('/storage/emulated/0/Music/song.mp3#frag'), '.mp3');
      expect(extensionOf('https://x/y/noext'), '');
      expect(extensionOf('https://x/y/dot.'), '');
    });
  });

  group('smbServerIdFromResumeKey', () {
    test('parses smb:<serverId>/<share>/<path>', () {
      expect(smbServerIdFromResumeKey('smb:abc123/Movies/song.flac'), 'abc123');
      expect(smbServerIdFromResumeKey('smb:abc123'), 'abc123');
      expect(smbServerIdFromResumeKey('webdav_x/y'), isNull);
      expect(smbServerIdFromResumeKey(null), isNull);
      expect(smbServerIdFromResumeKey('smb:/share/x'), isNull);
    });
  });

  group('source pins: remote audio metadata wiring', () {
    test('ThumbnailStore has no Dart-side remote gate and passes source args', () {
      final src = File('lib/services/thumbnail_store.dart').readAsStringSync();
      // The old `_isRemote`/`_isLocal` early-return gate is gone.
      expect(src.contains('_isRemote('), isFalse);
      expect(src.contains('_isLocal('), isFalse);
      // Remote sources go through the channel with auth headers + resume key,
      // and the temp-download fallback for ftp/self-signed https is wired.
      expect(src.contains('needsTempDownload('), isTrue);
      expect(src.contains('getThumbnailFile'), isTrue);
      expect(src.contains('fetchHeadTailTempFile'), isTrue);
      expect(src.contains('headers: item.httpHeaders'), isTrue);
      expect(src.contains('resumeKey: item.resumeKey'), isTrue);
    });

    test('FileBrowserService sends headers/resumeKey and exposes getThumbnailFile', () {
      final src = File('lib/services/file_browser.dart').readAsStringSync();
      expect(src.contains("'getThumbnailFile'"), isTrue);
      expect(src.contains("'resumeKey': resumeKey"), isTrue);
      expect(src.contains("'headers': headers"), isTrue);
      expect(src.contains("'allowSelfSigned': allowSelfSigned"), isTrue);
    });

    test('MediaProbe passes resumeKey and temp-downloads head+tail', () {
      final src = File('lib/services/media_probe.dart').readAsStringSync();
      expect(src.contains("'resumeKey': resumeKey"), isTrue);
      expect(src.contains('fetchHeadTailTempFile'), isTrue);
    });

    test('player screen probes audio files from any source', () {
      final src = File('lib/screens/player_screen.dart').readAsStringSync();
      expect(src.contains('ThumbnailStore.artFor(_current)'), isTrue);
      expect(src.contains('needsTempDownload(uri, video.allowSelfSigned)'), isTrue);
      expect(src.contains('resumeKey: video.resumeKey'), isTrue);
    });

    test('Android getThumbnail reads smb via loopback, http with headers, temp files', () {
      final src = File('android/app/src/main/kotlin/com/dreamplayer/app/FileBrowser.kt').readAsStringSync();
      expect(src.contains('"getThumbnailFile"'), isTrue);
      expect(src.contains('SmbHttpProxy.start('), isTrue);
      expect(src.contains('SmbHttpProxy.stop('), isTrue);
      expect(src.contains('it.setDataSource(httpUri, headers ?: emptyMap())'), isTrue);
      expect(src.contains('it.setDataSource(httpUrl, headers ?: emptyMap())'), isTrue);
    });

    test('Android MediaProbe already tags smb:// and http(s) probes', () {
      final src = File('android/app/src/main/kotlin/com/dreamplayer/app/MediaProbe.kt').readAsStringSync();
      expect(src.contains('probeSmb('), isTrue);
      expect(src.contains('METADATA_KEY_TITLE'), isTrue);
      expect(src.contains('METADATA_KEY_ARTIST'), isTrue);
      expect(src.contains('METADATA_KEY_ALBUM'), isTrue);
    });

    test('iOS getThumbnail reads http with headers, smb via libsmb2 temp fetch', () {
      final src = File('ios/Runner/FileBrowser.swift').readAsStringSync();
      expect(src.contains('"getThumbnailFile"'), isTrue);
      expect(src.contains('AVURLAssetHTTPHeaderFieldsKey'), isTrue);
      expect(src.contains('fetchHeadTailToTemp'), isTrue);
      // smb:// must be matched on uri OR path: on iOS the playback uri is a
      // dreamplayersmb:// token, so a `uri ?? path` check alone would miss it
      // (user report 2026-11-28: no album art on iPad for SMB audio).
      expect(src.contains('[uri, path].compactMap({ \$0 }).first(where: { \$0.hasPrefix("smb://") })'), isTrue);
    });

    test('iOS MediaProbe probes smb:// through a libsmb2 head+tail temp file', () {
      final src = File('ios/Runner/MediaProbe.swift').readAsStringSync();
      expect(src.contains('probeSmb'), isTrue);
      // 2026-11-30: SMB head+tail fetch must key on the resumeKey
      // (smb:<id>/<share>/<path>); the bare smb:// path is share-first and
      // openFromSmbUri expects host-first, so the uri-based fetch mis-parsed
      // and returned nil (no tags/art on iPad SMB - traced in smb_debug.log).
      expect(src.contains('fetchHeadTailToTemp(resumeKey: rk)'), isTrue);
      final bridge = File('ios/Runner/SMBBridge.swift').readAsStringSync();
      expect(bridge.contains('func fetchHeadTailToTemp(\n        resumeKey: String,'), isTrue);
      expect(bridge.contains('writeHeadTailTemp(playback: playback'), isTrue);
      final fb = File('ios/Runner/FileBrowser.swift').readAsStringSync();
      expect(fb.contains('fetchHeadTailToTemp(resumeKey: rk)'), isTrue);
      // 2026-11-30 crash-at-launch: head+tail fetch blocked the main actor
      // (open() done.wait()) during the thumbnail fan-out. Handlers must run
      // on Task.detached and the fetches are throttled by a semaphore.
      expect(bridge.contains('headtailSlots = DispatchSemaphore(value: 2)'), isTrue);
      expect(bridge.contains('headtailSlots.wait()'), isTrue);
      // 2026-11-30 SMB-play crash: head+tail fetches used a FIXED token
      // (<id>-headtail) in the shared playback dict, so two concurrent fetches
      // (probe + artwork on the same file) closed each other's session mid-read
      // -> use-after-free. Headtail fetches must be transient (not published).
      expect(bridge.contains('if tag == "headtail"'), isTrue);
      expect(bridge.contains('transient, not published'), isTrue);
      expect(bridge.contains('openFromSmbUri(smbUri, serverId: serverId, tag: "headtail")'), isTrue);
      final mp = File('ios/Runner/MediaProbe.swift').readAsStringSync();
      expect(mp.contains('Task.detached'), isTrue);
      expect(fb.contains('Task.detached'), isTrue);
      // 2026-11-30 artwork/title: FLAC PICTURE block parsing was broken
      // (read MIME length from wrong offset, little-endian instead of big-endian)
      expect(mp.contains('case 6: // PICTURE (all big-endian)'), isTrue);
      expect(mp.contains('let mimeLen = beInt(b, q); q += 4'), isTrue);
      expect(mp.contains('let dataLen = beInt(b, q); q += 4'), isTrue);
      // m4a tags via AVAsset commonMetadata: match commonKey rawValue ("title"/"artist"/"album")
      expect(mp.contains('commonKeyRaw == "title"'), isTrue);
      expect(mp.contains('commonKeyRaw == "artist"'), isTrue);
      expect(mp.contains('commonKeyRaw == "album"'), isTrue);
      // artworkFromAsset: broader artwork keys + FLAC PICTURE block parsing
      expect(fb.contains('rawKeys.contains("picture")'), isTrue);
      expect(fb.contains('rawKeys.contains("metadata_block_picture")'), isTrue);
      expect(fb.contains('private func flacPictureImageData'), isTrue);
      expect(fb.contains('UIImage(data: data) != nil'), isTrue);
      expect(src.contains('fetchHeadTailToTemp'), isTrue);
      // same uri-vs-path shadowing fix as getThumbnail (2026-11-28: no tags on
      // iPad for SMB audio because the dreamplayersmb:// uri hid the smb:// path).
      expect(src.contains('[uri, path].compactMap({ \$0 }).first(where: { \$0.hasPrefix("smb://") })'), isTrue);
      expect(src.contains('"resumeKey"'), isTrue);
    });

    test('iOS parses FLAC/ID3/WAV tags + lyrics + artwork from the file head', () {
      final src = File('ios/Runner/MediaProbe.swift').readAsStringSync();
      expect(src.contains('enum AudioFileTags'), isTrue);
      expect(src.contains('parseFlac'), isTrue);
      expect(src.contains('parseId3'), isTrue);
      expect(src.contains('parseWav'), isTrue);
      expect(src.contains('"LYRICS"'), isTrue);
      // AVMetadataKey.commonKeyLyrics was REMOVED in the iOS 27 SDK (CI build
      // 46254665727 failed with "no member 'commonKeyLyrics'"), so MP4 `©lyr`
      // is matched by raw value, not by a switch case on the missing member.
      expect(src.contains('case .commonKeyLyrics'), isFalse);
      expect(src.contains('rawKeys.contains("©lyr")'), isTrue);
      // 2026-11-30: iOS 27 SDK removed several AVMetadata common members, so
      // match tags by RAW fourCC (item.key) and load .metadata (all items),
      // not by commonKey enum cases / identifier=="itsk".
      expect(src.contains('await asset.load(.metadata)'), isTrue);
      expect(src.contains('rawKeys.contains("©nam")'), isTrue);
      expect(src.contains('rawKeys.contains("©art")'), isTrue);
      expect(src.contains('rawKeys.contains("©alb")'), isTrue);
      expect(src.contains('rawKeys.contains("©lyr")'), isTrue);
      expect(src.contains('case .commonKeyLyrics'), isFalse);
      final fb2 = File('ios/Runner/FileBrowser.swift').readAsStringSync();
      expect(fb2.contains('await asset.load(.metadata)'), isTrue);
      expect(fb2.contains('rawKeys.contains("covr")'), isTrue);
      expect(fb2.contains('identifier?.rawValue == "itsk"'), isFalse);
      expect(fb2.contains('async -> Data?'), isTrue);
      // findNul returns Int? - the APIC dataStart arithmetic must unwrap it
      // (same build failed with "optional Int? must be unwrapped").
      expect(src.contains('findNul(b, descStart, fsize - (descStart - body), enc) ?? 0'), isTrue);
      expect(src.contains('AudioFileTags.isSupported(filePath)'), isTrue);
      final fb = File('ios/Runner/FileBrowser.swift').readAsStringSync();
      // artwork falls back to the FLAC PICTURE / ID3 APIC parser when AVAsset
      // yields nothing (iOS cannot read FLAC/WAV at all)
      expect(fb.contains('AudioFileTags.parse(fileAt: url.path).artwork'), isTrue);
    });

    test('Android parses embedded lyrics from the file head (FLAC/ID3/WAV)', () {
      final parser = File('android/app/src/main/kotlin/com/dreamplayer/app/AudioTagParser.kt')
          .readAsStringSync();
      expect(parser.contains('"LYRICS"'), isTrue);
      expect(parser.contains('"USLT"'), isTrue);
      expect(parser.contains('parseFlac'), isTrue);
      expect(parser.contains('audioLyrics'), isTrue);
      final probe = File('android/app/src/main/kotlin/com/dreamplayer/app/MediaProbe.kt')
          .readAsStringSync();
      expect(probe.contains('mergeHeadTagsHttp'), isTrue);
      expect(probe.contains('mergeHeadTagsLocal'), isTrue);
      expect(probe.contains('AudioTagParser.parse'), isTrue);
    });

    test('Dart probe result carries audioLyrics and the player renders synced lyrics', () {
      final model = File('lib/services/media_probe.dart').readAsStringSync();
      expect(model.contains("m['audioLyrics'] as String?"), isTrue);
      final player = File('lib/screens/player_screen.dart').readAsStringSync();
      expect(player.contains('parseLrcLines(raw)'), isTrue);
      // Mpv-infinity in-place lyrics (2026-11-28): a top-bar lyrics button
      // swaps the centre artwork for the synced list, which auto-centers and
      // highlights the active line as the song plays.
      expect(player.contains('if (_hasLyrics) ...['), isTrue);
      expect(player.contains('onPressed: _toggleLyricsView'), isTrue);
      expect(player.contains('Icons.lyrics'), isTrue);
      expect(player.contains('class _LyricsView extends StatefulWidget'), isTrue);
      expect(player.contains('_showLyrics && _hasLyrics'), isTrue);
      expect(player.contains('final active = widget.synced ? lrcIndexAt(widget.lines, widget.positionMs) : -1;'), isTrue);
      expect(player.contains('animateTo(target.clamp(0.0, max)'), isTrue);
      // 2026-11-29: mount/resume jumps to the current line, shift upward,
      // fade-in word highlight, taller lyrics area, blurred art backdrop
      expect(player.contains('void initState()'), isTrue);
      // 2026-11-29: resume/open jumps to the exact line via estimated-offset
      // jump + ensureVisible refine (ListView.builder hasn't built the active
      // off-screen line yet, so a bare ensureVisible landed at the top);
      // past lines fade out (word Wrap persists for inactive lines); title
      // hidden while lyrics are on.
      expect(player.contains('controller: _scroll'), isTrue);
      expect(player.contains('itemExtent: _lineExtent'), isTrue);
      expect(player.contains('(_active * _lineExtent) + widget.height * 0.04'), isTrue);
      expect(player.contains('AnimatedOpacity'), isTrue); // distance-based fade
      expect(player.contains('signed < 0'), isTrue); // passed fade out
      expect(player.contains('dist == 4'), isTrue); // upcoming fade in
      expect(player.contains('AnimatedScale'), isTrue);
      expect(player.contains('if (!_lyricsViewOn)'), isTrue);
      expect(player.contains('bool get _lyricsViewOn => _showLyrics && _hasLyrics;'), isTrue);
      // 2026-11-29 overlap fixes: disc overlay moved BEFORE the top bar in the
      // stack (top bar in front of vinyl/art), title anchored lower, codec
      // pill above the time row in the bottom bar.
      expect(player.indexOf('// Spinning vinyl disc (audio-only)') <
          player.indexOf('offset: _controlsVisible ? Offset.zero : const Offset(0, -1)'), isTrue);
      expect(player.contains('constraints.maxHeight * 0.44 + discSize / 2 + 20'), isTrue);
      final pillAt = player.indexOf('Center(child: _audioCodecPill())');
      final seekAt = player.indexOf('_BufferedSeekBar(');
      expect(pillAt > -1 && pillAt < seekAt, isTrue);
      expect(player.contains('AnimatedDefaultTextStyle'), isTrue);
      expect(player.contains('mq.height * 0.58'), isTrue);
      // 2026-11-29 landscape swap: lyrics LEFT half, disc/art RIGHT half
      expect(player.contains('firstChild: lyricsView'), isTrue);
      expect(player.contains('AnimatedCrossFade'), isTrue);
      expect(player.contains('child: Center(child: art)'), isTrue);
      expect(player.contains('final Widget art = showPlainArt'), isTrue);
      // blurred art backdrop in audio mode whether lyrics are on or off
      // (dropped while the player is closing - see the exit-latch tests in
      // test/audio_playback_ui_test.dart)
      expect(player.contains('if (_audioArt != null && !_leaving) ...['), isTrue);
      // bigger disc shifted up in portrait + marquee title
      expect(player.contains('* 0.56'), isTrue);
      expect(player.contains('Alignment(0, -0.12)'), isTrue);
      expect(player.contains('class _MarqueeText extends StatefulWidget'), isTrue);
      expect(player.contains('_MarqueeText('), isTrue);
      expect(player.contains('ImageFilter.blur(sigmaX: 28, sigmaY: 28)'), isTrue);
      // karaoke word-level highlight + tap-line-to-seek (Mpv-infinity)
      expect(player.contains('lrcWordIndexAt(words, widget.positionMs)'), isTrue);
      expect(player.contains('onSeekToMs: _seekToLyricLine'), isTrue);
      expect(player.contains('softWrap: true'), isTrue);
      final lrc = File('lib/utils/lrc_lyrics.dart').readAsStringSync();
      expect(lrc.contains('_lrcWordTag'), isTrue);
      expect(lrc.contains('estimateWordTimings'), isTrue);
      expect(player.contains("label: 'Lyrics'"), isTrue);
    });

    test('engine label is platform-aware: AetherEngine on iOS, never Media3 there', () {
      final player = File('lib/screens/player_screen.dart').readAsStringSync();
      expect(player.contains("String get _engineDisplayName"), isTrue);
      expect(player.contains("Platform.isIOS ? 'AetherEngine' : 'Media3'"), isTrue);
      // the ENGINE pill in the sheet header uses it (shown for audio AND
      // video); the body "Engine" row was removed as redundant (user request
      // 2026-11-29: "remove engine section from i button")
      expect(player.contains("'ENGINE · \${_engineDisplayName.toUpperCase()}'"), isTrue);
      expect(player.contains("(label: 'Engine', value: _engineDisplayName)"), isFalse);
      expect(player.contains("_mpvReady ? 'MPV' : 'Media3'"), isFalse);
    });

    test('SMBBridge exposes the shared head+tail temp fetch', () {
      final src = File('ios/Runner/SMBBridge.swift').readAsStringSync();
      expect(src.contains('func fetchHeadTailToTemp'), isTrue);
      expect(src.contains('openFromSmbUri'), isTrue);
    });
  });
}
