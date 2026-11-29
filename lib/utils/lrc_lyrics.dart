/// Embedded (often time-synced) lyrics, in LRC form, extracted from audio
/// files (FLAC `LYRICS` vorbis comment, ID3v2 `USLT`/`SYLT`, MP4 `©lyr`)
/// by the native MediaProbe on both platforms (user request 2026-11-28).
library;

/// One timestamped lyric line. [words] carries per-word timings when the
/// source is enhanced LRC (`<mm:ss.xx>word`) or when timings were estimated
/// for a plain synced line - karaoke-style highlighting (Mpv-infinity's
/// LyricsUtils does the same, user request 2026-11-28).
class LrcLine {
  const LrcLine(this.timeMs, this.text, {this.words});
  final int timeMs;
  final String text;
  final List<LrcWord>? words;
}

/// One word with its own timestamp (enhanced LRC / estimated).
class LrcWord {
  const LrcWord(this.timeMs, this.text);
  final int timeMs;
  final String text;
}

final RegExp _lrcTag = RegExp(r'\[(\d{1,2}):(\d{1,2})(?:[.:](\d{1,3}))?\]');

/// Enhanced-LRC word tag: `<mm:ss.xx>` preceding the word it times.
final RegExp _lrcWordTag = RegExp(r'<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>');

/// True when [raw] carries at least one `[mm:ss.xx]` timestamp - i.e. it is
/// time-synced and can be highlighted against the playhead. Metadata tags
/// (`[ti:...]`, `[ar:...]`, `[offset:...]`) do not count.
bool isSyncedLrc(String? raw) {
  if (raw == null || raw.isEmpty) return false;
  for (final line in raw.split('\n')) {
    final m = _lrcTag.firstMatch(line);
    if (m != null) {
      // A metadata tag like [ti:Title] never matches the mm:ss pattern, but a
      // line like [00:00.00] does - only count real timestamps.
      final min = int.parse(m.group(1)!);
      final sec = int.parse(m.group(2)!);
      if (sec < 60) return true;
      // [offset:500] style tags use one big number; guard against those.
      if (min >= 60) continue;
      return true;
    }
  }
  return false;
}

/// Parses LRC text into timestamped lines. A line may carry several tags
/// (`[00:10.00][00:20.00]text`) - one [LrcLine] per tag. Metadata tags
/// (`[ti:]`, `[ar:]`, `[al:]`, `[by:]`, `[offset:]`, ...) yield no lines.
/// Untagged lines are dropped when any synced line exists; a fully unsynced
/// lyric block is returned as a single line at 0 ms so it can still display.
List<LrcLine> parseLrcLines(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  final out = <LrcLine>[];
  final untagged = <String>[];
  for (final rawLine in raw.split('\n')) {
    final line = rawLine.trimRight();
    if (line.isEmpty) continue;
    final tags = _lrcTag.allMatches(line).toList();
    if (tags.isEmpty) {
      untagged.add(line);
      continue;
    }
    var text = line;
    for (final t in tags) {
      text = text.replaceFirst(t.group(0) ?? '', '');
    }
    text = text.trim();
    if (text.isEmpty) continue;
    // Enhanced LRC: word tags `<mm:ss.xx>` inside the line time each word.
    final words = _parseWordTags(text);
    final plainText = words != null
        ? words.map((w) => w.text).join(' ').trim()
        : text;
    for (final t in tags) {
      final min = int.parse(t.group(1)!);
      final sec = int.parse(t.group(2)!);
      if (sec >= 60) continue; // not a real timestamp (e.g. [offset:...])
      final frac = t.group(3);
      final fracMs = frac == null
          ? 0
          : (frac.length == 3
              ? int.parse(frac)
              : frac.length == 2
                  ? int.parse(frac) * 10
                  : int.parse(frac) * 100);
      out.add(LrcLine((min * 60 + sec) * 1000 + fracMs, plainText, words: words));
    }
  }
  if (out.isNotEmpty) {
    out.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    // Karaoke fallback: lines without word tags get estimated word timings
    // spread across the line's own duration (Mpv-infinity's estimateWordTimings).
    for (var i = 0; i < out.length; i++) {
      final line = out[i];
      if (line.words != null || line.text.trim().isEmpty) continue;
      final endMs = i + 1 < out.length ? out[i + 1].timeMs : line.timeMs + 2000;
      out[i] = LrcLine(line.timeMs, line.text,
          words: estimateWordTimings(line.text, line.timeMs, endMs));
    }
    return out;
  }
  // Fully unsynced lyrics: keep as one block at 0 ms.
  final text = untagged.join('\n').trim();
  if (text.isEmpty) return const [];
  return [LrcLine(0, text)];
}

/// Index of the line active at [positionMs]: the last line whose timestamp is
/// at or before the position. -1 when the position is before the first line.
int lrcIndexAt(List<LrcLine> lines, int positionMs) {
  var idx = -1;
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].timeMs <= positionMs) {
      // Duplicate timestamps (repeated lines, e.g. a chorus sung twice with
      // the same tag): keep the FIRST of the tie group so the highlight does
      // not randomly jump between identical lines (user report 2026-11-29).
      if (idx >= 0 && lines[i].timeMs == lines[idx].timeMs) continue;
      idx = i;
    } else {
      break;
    }
  }
  return idx;
}

/// Index of the word being sung at [positionMs] within [words]: the last word
/// whose timestamp is at or before the position.
int lrcWordIndexAt(List<LrcWord> words, int positionMs) {
  var idx = -1;
  for (var i = 0; i < words.length; i++) {
    if (words[i].timeMs <= positionMs) {
      idx = i;
    } else {
      break;
    }
  }
  return idx;
}

int _tagToMs(int min, int sec, String? frac) {
  final fracMs = frac == null
      ? 0
      : (frac.length == 3
          ? int.parse(frac)
          : frac.length == 2
              ? int.parse(frac) * 10
              : int.parse(frac) * 100);
  return (min * 60 + sec) * 1000 + fracMs;
}

/// Parses enhanced-LRC word tags (`<mm:ss.xx>word <mm:ss.xx>word...`) out of
/// a line body. Returns null when the line has no word tags.
List<LrcWord>? _parseWordTags(String text) {
  if (!text.contains('<')) return null;
  final tags = _lrcWordTag.allMatches(text).toList();
  if (tags.isEmpty) return null;
  final words = <LrcWord>[];
  for (var i = 0; i < tags.length; i++) {
    final t = tags[i];
    final start = t.end;
    final end = i + 1 < tags.length ? tags[i + 1].start : text.length;
    final wText = text.substring(start, end).trim();
    if (wText.isEmpty) continue;
    final sec = int.parse(t.group(2)!);
    if (sec >= 60) continue;
    words.add(LrcWord(
        _tagToMs(int.parse(t.group(1)!), sec, t.group(3)), wText));
  }
  return words.isEmpty ? null : words;
}

/// Spreads [text]'s words evenly (weighted by letter count, like
/// Mpv-infinity's estimateWordTimings) across [startMs, endMs]. Used for
/// synced lines that carry no per-word tags, so karaoke highlighting still
/// works. Returns null for a single-word/blank line.
List<LrcWord>? estimateWordTimings(String text, int startMs, int endMs) {
  final rawWords =
      text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (rawWords.length < 2 || endMs <= startMs) return null;
  final weights = rawWords
      .map((w) => w.runes.where((r) => _isLetterOrDigit(r)).length.clamp(1, 99))
      .toList();
  final total = weights.fold<int>(0, (a, b) => a + b);
  final span = endMs - startMs;
  final out = <LrcWord>[];
  var t = startMs;
  for (var i = 0; i < rawWords.length; i++) {
    out.add(LrcWord(t, rawWords[i]));
    if (i < rawWords.length - 1) {
      t += (span * weights[i] / total).round();
    }
  }
  return out;
}

bool _isLetterOrDigit(int r) {
  return (r >= 0x30 && r <= 0x39) ||
      (r >= 0x41 && r <= 0x5A) ||
      (r >= 0x61 && r <= 0x7A) ||
      (r >= 0xC0 && r <= 0xFFFF && !r.isWhitespace);
}

extension on int {
  bool get isWhitespace =>
      this == 0x20 || this == 0x09 || this == 0x0A || this == 0x0D;
}
