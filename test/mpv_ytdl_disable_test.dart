import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Pins the mpv yt-dlp opt-out.
///
/// The bundled libmpv loads ytdl_hook. On 2026-12-09 an ordinary https
/// `.mkv` link made it fork a yt-dlp subprocess ("Subprocess failed" →
/// "youtube-dl failed" → "Failed to recognize file format") that died of an
/// fdsan abort in the forked child. Every source this app opens is already a
/// direct file URL, so yt-dlp can only misroute and fork.
void main() {
  late String player;

  setUpAll(() {
    player = File('lib/screens/player_screen.dart').readAsStringSync();
  });

  test('mpv is initialized with ytdl disabled', () {
    expect(player.contains("'ytdl': 'no'"), isTrue);
    expect(player.contains("'script-opts': 'ytdl_hook-enable=no'"), isTrue);
  });

  test('the opt-out is in the pre-open property set', () {
    // It has to land before `player.open`, not at runtime.
    final initAt = player.indexOf('Future<void> _initMpvVideoOutput(Player player)');
    expect(initAt, greaterThan(-1));
    final body = player.substring(initAt, initAt + 4000);
    expect(body.contains("'ytdl': 'no'"), isTrue);
  });

  test('nothing later re-enables ytdl', () {
    final bad = RegExp(r"setProperty\(\s*'ytdl'\s*,\s*'yes'");
    expect(bad.hasMatch(player), isFalse);
    final badOpt = RegExp(r"ytdl_hook-enable=yes");
    expect(badOpt.hasMatch(player), isFalse);
  });
}