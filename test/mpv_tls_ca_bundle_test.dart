import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/utils/os_version.dart';

/// Pins the mpv TLS fix.
///
/// The mpv engine's bundled FFmpeg cannot read Android's per-user CA store,
/// so every https direct open failed with "SSL peer certificate ... not OK"
/// (observed 2026-12-09 on a Cloudflare R2 signed URL). Mpv∞ solves the same
/// problem with mpv's own option pair - `tls-verify=yes` plus
/// `tls-ca-file=<a PEM bundle>` - so the bundle ships as an asset and Dart
/// copies it out (rootBundle, so the APK's AssetManager layout never matters).
void main() {
  late String player;
  late String mainActivity;

  setUpAll(() {
    player = File('lib/screens/player_screen.dart').readAsStringSync();
    mainActivity = File(
      'android/app/src/main/kotlin/com/dreamplayer/app/MainActivity.kt',
    ).readAsStringSync();
  });

  test('the CA bundle ships as an asset', () {
    final pem = File('assets/cacert.pem');
    expect(pem.existsSync(), isTrue,
        reason: 'assets/cacert.pem (the Mozilla CA bundle) is missing.');
    final text = pem.readAsStringSync();
    expect(text.contains('BEGIN CERTIFICATE'), isTrue);
    expect(text.contains('END CERTIFICATE'), isTrue);
    expect(text.split('BEGIN CERTIFICATE').length,
        greaterThan(50), // a real bundle, not a stub
        reason: 'The CA bundle looks truncated.');
  });

  test('the bundle is DECLARED in pubspec so it reaches the APK', () {
    // The bug this pins: the file existed but was not listed under
    // flutter:assets, so the APK carried nothing and cacertPath() answered
    // null - mpv then had no CA file and https still failed verification.
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec.contains('assets/cacert.pem'), isTrue,
        reason: 'assets/cacert.pem must be declared in pubspec.yaml.');
  });

  test('mpv is initialized with tls-verify + tls-ca-file', () {
    final initAt = player.indexOf(
        'Future<void> _initMpvVideoOutput(Player player)');
    expect(initAt, greaterThan(-1));
    final body = player.substring(initAt, initAt + 6000);
    expect(body.contains("setProperty('tls-verify', 'yes')"), isTrue);
    expect(body.contains("setProperty('tls-ca-file', caFile)"), isTrue);
  });

  test('cacertPath() copies the bundle out and answers its path', () async {
    // Dart owns the copy through rootBundle, so the AssetManager layout of
    // the APK (the `flutter_assets/` prefix) never becomes a problem. The
    // loader and the directory are injected so the test needs no bundle.
    resetCacertCacheForTest();
    final support = Directory.systemTemp.createTempSync('dp_cacert');
    addTearDown(() {
      resetCacertCacheForTest();
      if (support.existsSync()) support.deleteSync(recursive: true);
    });
    final bytes = Uint8List.fromList(
      List<int>.filled(120000, 0x41), // a stand-in bundle
    );
    Future<ByteData> fakeLoad(String asset) async =>
        ByteData.sublistView(bytes);
    Future<Directory> fakeDir() async => support;

    final first = await cacertPathWith(fakeLoad, fakeDir);
    expect(first, isNotNull);
    final copied = File(first!);
    expect(copied.existsSync(), isTrue);
    expect(copied.lengthSync(), bytes.length);
    expect(first, startsWith(support.path));
    expect(first, endsWith('cacert.pem'));

    // Cached: the second call answers the same path without re-copying.
    final second = await cacertPathWith(fakeLoad, fakeDir);
    expect(second, first);
  });

  test('a broken asset answers null instead of throwing', () async {
    resetCacertCacheForTest();
    final support = Directory.systemTemp.createTempSync('dp_cacert');
    addTearDown(() {
      resetCacertCacheForTest();
      if (support.existsSync()) support.deleteSync(recursive: true);
    });
    Future<ByteData> brokenLoad(String asset) async =>
        throw Exception('asset missing');
    expect(await cacertPathWith(brokenLoad, () async => support), isNull);
  });

  test('the mpv TLS properties are set from that path', () {
    final initAt = player.indexOf(
        'Future<void> _initMpvVideoOutput(Player player)');
    expect(initAt, greaterThan(-1));
    final body = player.substring(initAt, initAt + 6000);
    expect(body.contains("setProperty('tls-verify', 'yes')"), isTrue);
    expect(body.contains("setProperty('tls-ca-file', caFile)"), isTrue);
  });

  test('Kotlin is NOT asked to copy the bundle (Dart owns it)', () {
    // The two attempts that failed: an AssetManager path that doesn't exist
    // inside a Flutter APK, and a FlutterLoader that isn't in the embedding.
    // Dart's rootBundle avoids both, so MainActivity has no cacert plumbing.
    final code = mainActivity
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');
    expect(code.contains('cacertPath'), isFalse);
  });
}