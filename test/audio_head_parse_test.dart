import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/utils/audio_head_parse.dart';

/// Builds a minimal but byte-correct FLAC head: "fLaC" + a STREAMINFO
/// metadata block. [rate] is split 20/3/5 bits exactly like the spec
/// (rate 20 bits, channels 3 bits +1, bps 5 bits +1).
Uint8List flacHead({
  required int rate,
  required int channels,
  required int bits,
}) {
  final b = Uint8List(4 + 4 + 34);
  b[0] = 0x66; // f
  b[1] = 0x4C; // L
  b[2] = 0x61; // a
  b[3] = 0x43; // C
  // metadata block header: type 0 (STREAMINFO), last-flag SET (0x80)
  b[4] = 0x80;
  b[5] = 0;
  b[6] = 0;
  b[7] = 34;
  // min/max block size (4) + min/max frame size (6) = 10 filler bytes
  final d = 8;
  // sample rate (20 bits) | channels (3) | bps (5) | total samples (36)
  b[d + 10] = (rate >> 12) & 0xFF;
  b[d + 11] = (rate >> 4) & 0xFF;
  b[d + 12] = ((rate & 0x0F) << 4) | (((channels - 1) & 0x07) << 1) |
      (((bits - 1) >> 4) & 0x01);
  b[d + 13] = ((bits - 1) & 0x0F) << 4;
  return b;
}

/// Minimal WAV: RIFF/WAVE + one `fmt ` chunk (PCM).
Uint8List wavHead({
  required int rate,
  required int channels,
  required int bits,
}) {
  final b = Uint8List(12 + 8 + 16);
  b.setAll(0, [0x52, 0x49, 0x46, 0x46]); // RIFF
  b.setAll(8, [0x57, 0x41, 0x56, 0x45]); // WAVE
  b.setAll(12, [0x66, 0x6D, 0x74, 0x20]); // "fmt "
  b[16] = 16; // chunk size LE
  const d = 20; // fmt data start
  b.setAll(d, [1, 0]); // PCM
  b[d + 2] = channels & 0xFF;
  b[d + 3] = (channels >> 8) & 0xFF;
  b[d + 4] = rate & 0xFF;
  b[d + 5] = (rate >> 8) & 0xFF;
  b[d + 6] = (rate >> 16) & 0xFF;
  b[d + 7] = (rate >> 24) & 0xFF;
  b[d + 14] = bits & 0xFF; // bits per sample LE at fmt data + 14
  b[d + 15] = (bits >> 8) & 0xFF;
  return b;
}

/// Minimal AIFF: FORM/AIFF + one `COMM` chunk carrying an 80-bit extended
/// sample rate (encoded the same way Apple's encoder does for [rate]).
Uint8List aiffHead({
  required int rate,
  required int channels,
  required int bits,
}) {
  void ext(List<int> out, int value) {
    var e = 16383 + 63;
    var m = value;
    while (m > 0 && (m & 0xFFFFFFFF00000000) == 0) {
      m <<= 1;
      e -= 1;
    }
    out.add((e >> 8) & 0xFF);
    out.add(e & 0xFF);
    for (var i = 7; i >= 0; i--) {
      out.add((m >> (8 * i)) & 0xFF);
    }
  }

  final comm = <int>[
    (channels >> 8) & 0xFF, channels & 0xFF, // numChannels BE
    0, 0, 0, 0, // numSampleFrames BE
    (bits >> 8) & 0xFF, bits & 0xFF, // sampleSize BE
  ];
  ext(comm, rate);
  final b = Uint8List(12 + 8 + comm.length);
  b.setAll(0, [0x46, 0x4F, 0x52, 0x4D]); // FORM
  b[8] = 0x41; // A
  b[9] = 0x49; // I
  b[10] = 0x46; // F
  b[11] = 0x46; // F
  b.setAll(12, [0x43, 0x4F, 0x4D, 0x4D]); // COMM
  b[16] = (comm.length >> 8) & 0xFF;
  b[17] = comm.length & 0xFF;
  b.setAll(20, comm);
  return b;
}

void main() {
  group('FLAC STREAMINFO', () {
    test('24-bit / 96 kHz stereo is read exactly', () {
      final info = parseAudioHeadInfo(flacHead(rate: 96000, channels: 2, bits: 24), 'x.flac');
      expect(info, isNotNull);
      expect(info!.sampleRate, 96000);
      expect(info.bits, 24);
      expect(info.channels, 2);
    });

    test('24-bit / 48 kHz and 32-bit / 192 kHz round-trip', () {
      final a = parseAudioHeadInfo(flacHead(rate: 48000, channels: 2, bits: 24), null);
      expect(a!.sampleRate, 48000);
      expect(a.bits, 24);
      final b = parseAudioHeadInfo(flacHead(rate: 192000, channels: 6, bits: 32), null);
      expect(b!.sampleRate, 192000);
      expect(b.bits, 32);
      expect(b.channels, 6);
    });

    test('16-bit / 44.1 kHz is lossless but not hi-res', () {
      final info = parseAudioHeadInfo(flacHead(rate: 44100, channels: 2, bits: 16), null);
      expect(info!.sampleRate, 44100);
      expect(info.bits, 16);
    });

    test('a non-STREAMINFO first block is skipped', () {
      // "fLaC" + a 4-byte PADDING block, then STREAMINFO.
      final b = Uint8List(4 + 4 + 4 + 4 + 34);
      b.setAll(0, [0x66, 0x4C, 0x61, 0x43]);
      b[4] = 0x01; // PADDING, not last
      b[5] = 0;
      b[6] = 0;
      b[7] = 4;
      b[8] = 0;
      b[9] = 0;
      b[10] = 0;
      b[11] = 0;
      b[12] = 0x80; // STREAMINFO, last
      b[13] = 0;
      b[14] = 0;
      b[15] = 34;
      const d = 16; // STREAMINFO data starts right after the 4-byte block header
      b[d + 10] = (96000 >> 12) & 0xFF;
      b[d + 11] = (96000 >> 4) & 0xFF;
      b[d + 12] = ((96000 & 0x0F) << 4) | ((1 & 0x07) << 1) | (((24 - 1) >> 4) & 0x01);
      b[d + 13] = ((24 - 1) & 0x0F) << 4;
      final info = parseAudioHeadInfo(b, null);
      expect(info!.sampleRate, 96000);
      expect(info.bits, 24);
      expect(info.channels, 2);
    });
  });

  group('WAV fmt', () {
    test('24-bit / 96 kHz', () {
      final info = parseAudioHeadInfo(wavHead(rate: 96000, channels: 2, bits: 24), 'x.wav');
      expect(info!.sampleRate, 96000);
      expect(info.bits, 24);
      expect(info.channels, 2);
    });

    test('a chunk before fmt is skipped', () {
      final b = Uint8List(12 + 8 + 8 + 8 + 16);
      b.setAll(0, [0x52, 0x49, 0x46, 0x46]);
      b.setAll(8, [0x57, 0x41, 0x56, 0x45]);
      // "LIST" chunk of 8 bytes first (id 12-15, size 16-19, data 20-27)
      b.setAll(12, [0x4C, 0x49, 0x53, 0x54]);
      b[16] = 8;
      b.setAll(20, [0x49, 0x4E, 0x46, 0x4F, 0, 0, 0, 0]); // INFO + pad
      // then fmt (chunk header at 28-35, data at 36)
      const fmt = 28;
      b.setAll(fmt, [0x66, 0x6D, 0x74, 0x20]);
      b[fmt + 4] = 16;
      const d = fmt + 8;
      b.setAll(d, [1, 0]);
      b[d + 2] = 2; // channels
      b[d + 4] = 0x80; // 48000 LE
      b[d + 5] = 0xBB;
      b[d + 6] = 0;
      b[d + 7] = 0;
      b[d + 14] = 24; // bits at fmt data + 14
      final info = parseAudioHeadInfo(b, null);
      expect(info!.sampleRate, 48000);
      expect(info.bits, 24);
    });
  });

  group('AIFF COMM', () {
    test('24-bit / 96 kHz via the 80-bit extended rate', () {
      final info = parseAudioHeadInfo(aiffHead(rate: 96000, channels: 2, bits: 24), 'x.aiff');
      expect(info!.sampleRate, 96000);
      expect(info.bits, 24);
      expect(info.channels, 2);
    });

    test('44.1 kHz extended decodes to exactly 44100', () {
      final info = parseAudioHeadInfo(aiffHead(rate: 44100, channels: 2, bits: 16), null);
      expect(info!.sampleRate, 44100);
      expect(info.bits, 16);
    });
  });

  group('other formats and garbage', () {
    test('ID3/MP3 head matches nothing (native probe is authoritative)', () {
      final b = Uint8List(32);
      b.setAll(0, [0x49, 0x44, 0x33, 0x04]);
      expect(parseAudioHeadInfo(b, 'x.mp3'), isNull);
    });

    test('random bytes return null, never throw', () {
      final b = List<int>.generate(64, (i) => i * 7 % 256);
      expect(parseAudioHeadInfo(b, null), isNull);
    });

    test('too-short input returns null', () {
      expect(parseAudioHeadInfo([0x66, 0x4C, 0x61], null), isNull);
    });
  });

  group('wiring', () {
    test('the player falls back to the head parser after the native probe',
        () {
      final src = File('lib/screens/player_screen.dart').readAsStringSync();
      expect(src, contains("import '../utils/audio_head_parse.dart';"));
      expect(src, contains('r = await _enrichAudioHead(r, video);'));
      expect(src, contains('final info = parseAudioHeadInfo(head, path ?? uri);'));
    });
  });
}