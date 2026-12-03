/// Pure-Dart parsing of an audio file's HEADER bytes (first ~64 KB) for the
/// three lossless formats that carry >16-bit samples: FLAC (STREAMINFO),
/// WAV/RIFF (`fmt `) and AIFF (`COMM`).
///
/// Why this exists (2026-12-03, user report: 24-bit files show "LOSSLESS"
/// instead of "HI-RES LOSSLESS" on iOS, from local AND network paths): the
/// native probes report bit depth only on some routes (Android's
/// KEY_PCM_ENCODING is PCM-only, iOS's AVFoundation cannot demux FLAC at all,
/// and the http(s) probe paths parse no header on either platform). The badge
/// logic itself is correct - it just never receives the bit depth.
///
/// The parsers are intentionally magic-byte based rather than extension based:
/// they run on bytes we already have, and a wrong extension then fails safely
/// to null instead of misreading.
library;

import 'dart:math' as math;

/// Header facts for one audio file. Null fields mean "not found" - the caller
/// merges them only into the missing slots of the native probe result.
class AudioHeadInfo {
  const AudioHeadInfo({this.sampleRate, this.bits, this.channels});

  final int? sampleRate;
  final int? bits;
  final int? channels;

  bool get isEmpty => sampleRate == null && bits == null && channels == null;
}

/// Parses the first bytes of an audio container. Returns null when the magic
/// bytes match nothing we can read (the file is probably compressed - AAC,
/// MP3, ALAC-in-MP4 - where the native probe/AVAsset is authoritative).
AudioHeadInfo? parseAudioHeadInfo(List<int> bytes, String? pathOrUri) {
  if (bytes.length < 12) return null;
  final b = bytes;
  // FLAC: "fLaC" + metadata blocks.
  if (b[0] == 0x66 && b[1] == 0x4C && b[2] == 0x61 && b[3] == 0x43) {
    return _parseFlac(b);
  }
  // WAV: "RIFF" <size> "WAVE".
  if (b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 &&
      b[8] == 0x57 && b[9] == 0x41 && b[10] == 0x56 && b[11] == 0x45) {
    return _parseRiffWav(b);
  }
  // AIFF: "FORM" <size> "AIFF".
  if (b[0] == 0x46 && b[1] == 0x4F && b[2] == 0x52 && b[3] == 0x4D &&
      b[8] == 0x41 && b[9] == 0x49 && b[10] == 0x46 && b[11] == 0x46) {
    return _parseAiff(b);
  }
  return null;
}

/// FLAC: after the 4-byte magic, a series of metadata blocks
/// (1 type byte + 3 length bytes). Type 0 is STREAMINFO, whose 34 bytes hold
/// the sample rate (20 bits at offset 10), channels (3 bits) and bit depth
/// (5 bits, +1).
AudioHeadInfo? _parseFlac(List<int> b) {
  var offset = 4;
  for (var guard = 0; guard < 64 && offset + 4 <= b.length; guard++) {
    final type = b[offset] & 0x7F;
    final length = (b[offset + 1] << 16) | (b[offset + 2] << 8) | b[offset + 3];
    final data = offset + 4;
    if (type == 0) {
      if (data + 18 > b.length) return null;
      final rate = (b[data + 10] << 12) | (b[data + 11] << 4) | (b[data + 12] >> 4);
      final channels = ((b[data + 12] >> 1) & 0x07) + 1;
      final bits = (((b[data + 12] & 0x01) << 4) | (b[data + 13] >> 4)) + 1;
      return AudioHeadInfo(
        sampleRate: rate > 0 ? rate : null,
        bits: bits > 0 ? bits : null,
        channels: channels > 0 ? channels : null,
      );
    }
    offset = data + length;
  }
  return null;
}

/// WAV: RIFF/WAVE then chunk pairs (4-byte id + 4-byte LE size). `fmt ` holds
/// channels (2 LE), sample rate (4 LE) and bits per sample (2 LE).
AudioHeadInfo? _parseRiffWav(List<int> b) {
  var offset = 12;
  for (var guard = 0; guard < 128 && offset + 8 <= b.length; guard++) {
    final id = String.fromCharCodes(b.sublist(offset, offset + 4));
    final size = _le32(b, offset + 4);
    final data = offset + 8;
    if (id == 'fmt ') {
      if (data + 16 > b.length) return null;
      final channels = _le16(b, data + 2);
      final rate = _le32(b, data + 4);
      final bits = _le16(b, data + 14);
      return AudioHeadInfo(
        sampleRate: rate > 0 ? rate : null,
        bits: bits > 0 ? bits : null,
        channels: channels > 0 ? channels : null,
      );
    }
    if (size <= 0) break;
    // Chunks are word-aligned: an odd size is followed by one pad byte.
    offset = data + size + (size.isOdd ? 1 : 0);
  }
  return null;
}

/// AIFF: FORM/AIFF then chunk pairs. `COMM` holds channels (2 BE), sample
/// frames (4 BE), sample size = bit depth (2 BE) and an 80-bit IEEE 754
/// extended-precision sample rate (10 bytes).
AudioHeadInfo? _parseAiff(List<int> b) {
  var offset = 12;
  for (var guard = 0; guard < 128 && offset + 8 <= b.length; guard++) {
    final id = String.fromCharCodes(b.sublist(offset, offset + 4));
    final size = _be32(b, offset + 4);
    final data = offset + 8;
    if (id == 'COMM') {
      if (data + 18 > b.length) return null;
      final channels = _be16(b, data);
      final bits = _be16(b, data + 6);
      final rate = _extended80ToDouble(b, data + 8);
      return AudioHeadInfo(
        sampleRate: rate > 0 ? rate.round() : null,
        bits: bits > 0 ? bits : null,
        channels: channels > 0 ? channels : null,
      );
    }
    if (size <= 0) break;
    offset = data + size + (size.isOdd ? 1 : 0);
  }
  return null;
}

int _le16(List<int> b, int o) => b[o] | (b[o + 1] << 8);

int _le32(List<int> b, int o) =>
    (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) &
    0xFFFFFFFF;

int _be16(List<int> b, int o) => (b[o] << 8) | b[o + 1];

int _be32(List<int> b, int o) =>
    ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) & 0xFFFFFFFF;

/// Apple's 80-bit SANE extended: 1 sign bit + 15 exponent bits (bias 16383)
/// plus a 64-bit explicit-integer mantissa. Value =
/// mantissa * 2^(exponent - 16383 - 63). Verified against 44100, 48000,
/// 96000 and 192000 encodings.
double _extended80ToDouble(List<int> b, int o) {
  final exponent = ((b[o] & 0x7F) << 8) | b[o + 1];
  var mantissa = 0;
  for (var i = 0; i < 8; i++) {
    mantissa = mantissa * 256 + b[o + 2 + i];
  }
  if (mantissa == 0) return 0;
  final shift = exponent - 16383 - 63;
  if (shift >= 0) {
    // Only sane for small non-negative shifts; audio rates never need it.
    if (shift > 20) return 0;
    return (mantissa * math.pow(2, shift)).toDouble();
  }
  return (mantissa * math.pow(2, shift)).toDouble();
}