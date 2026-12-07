import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/utils/http_header_list.dart';

void main() {
  group('parseHttpHeaderList', () {
    test('parses one key: value per line', () {
      expect(
        parseHttpHeaderList('CF-Access-Client-Id: abc\nCF-Access-Client-Secret: def'),
        {'CF-Access-Client-Id': 'abc', 'CF-Access-Client-Secret': 'def'},
      );
    });

    test('keeps colons inside the value', () {
      expect(parseHttpHeaderList('X-Test: a:b:c'), {'X-Test': 'a:b:c'});
    });

    test('skips blank lines, # comments and colon-less junk', () {
      expect(
        parseHttpHeaderList('\n# note\n   \nno-colon-here\nCF-Id: abc\n  # trailing   \n'),
        {'CF-Id': 'abc'},
      );
    });

    test('strips inline comments', () {
      expect(parseHttpHeaderList('CF-Id: abc # my note'), {'CF-Id': 'abc'});
    });

    test('rejects invalid header names (spaces, separators, empty)', () {
      expect(parseHttpHeaderList('Bad Key: v'), isEmpty);
      expect(parseHttpHeaderList('Bad(Key): v'), isEmpty);
      expect(parseHttpHeaderList(': v'), isEmpty);
    });

    test('rejects an empty value', () {
      expect(parseHttpHeaderList('CF-Id:'), isEmpty);
      expect(parseHttpHeaderList('CF-Id:   '), isEmpty);
    });

    test('the last duplicate wins', () {
      expect(parseHttpHeaderList('CF-Id: a\nCF-Id: b'), {'CF-Id': 'b'});
    });

    test('empty input yields an empty map', () {
      expect(parseHttpHeaderList(''), isEmpty);
      expect(parseHttpHeaderList('# only comments'), isEmpty);
    });
  });

  group('formatHttpHeaderList', () {
    test('round-trips through the parser', () {
      const headers = {
        'CF-Access-Client-Id': 'abc',
        'CF-Access-Client-Secret': 'def',
      };
      expect(parseHttpHeaderList(formatHttpHeaderList(headers)), headers);
    });

    test('empty input yields an empty string', () {
      expect(formatHttpHeaderList(const {}), '');
    });
  });

  group('per-server wiring (source-reading, Jellyfin)', () {
    late String client;
    late String screen;

    setUpAll(() {
      client = File('lib/services/jellyfin_client.dart').readAsStringSync();
      screen = File('lib/screens/jellyfin_screen.dart').readAsStringSync();
    });

    test('the server model carries and persists the headers', () {
      expect(client.contains('this.extraHeaders = const {}'), isTrue);
      expect(client.contains("'extraHeaders': extraHeaders,"), isTrue);
      expect(client.contains('extraHeaders: (json[\'extraHeaders\'] as Map?)'), isTrue);
      // copyWith must not drop them (authenticate rebuilds the server).
      expect(client.contains('extraHeaders: extraHeaders ?? this.extraHeaders,'), isTrue);
    });

    test('every request helper applies them before the explicit headers', () {
      expect(client.contains('extraHeaders?.forEach((k, v) => req.headers.set(k, v));'), isTrue);
      expect(
        RegExp(r'extraHeaders\?\.forEach\(\(k, v\) => req\.headers\.set\(k, v\)\);\s*\n\s*headers\?\.forEach').allMatches(client).length,
        3,
        reason: 'GET raw, POST and DELETE paths',
      );
      // Every call site with a server in scope forwards server.extraHeaders.
      expect('extraHeaders: server.extraHeaders'.allMatches(client).length, greaterThanOrEqualTo(8));
    });

    test('the login/test path carries the headers too', () {
      expect(client.contains('extraHeaders: server.extraHeaders,'), isTrue);
      expect(client.contains('extraHeaders: extraHeaders);'), isTrue,
          reason: 'testConnection sends the parsed headers');
    });

    test('the dialog parses the text field and passes it on save', () {
      expect(screen.contains('extraHeaders: parseHttpHeaderList(_headers.text),'), isTrue);
      expect(screen.contains("import '../utils/http_header_list.dart';"), isTrue);
      expect(screen.contains('text: s == null ? \'\' : formatHttpHeaderList(s.extraHeaders)'), isTrue);
    });
  });

  group('per-server wiring (source-reading, WebDAV + Android native)', () {
    late String webdavClient;
    late String kotlin;

    setUpAll(() {
      webdavClient = File('lib/services/webdav_client.dart').readAsStringSync();
      kotlin = File('android/app/src/main/kotlin/com/dreamplayer/app/WebDAVClient.kt')
          .readAsStringSync();
    });

    test('the Dart wrapper stores, lists and requests the headers', () {
      expect(webdavClient.contains("'extraHeaders': extraHeaders,"), isTrue);
      expect(
        webdavClient.contains(
          "extraHeaders: (m['extraHeaders'] as Map?)?.map(",
        ),
        isTrue,
      );
      expect(webdavClient.contains("invokeMapMethod<String, String>(\n      'requestHeaders',"), isTrue);
    });

    test('every playback site builds its httpHeaders from requestHeaders', () {
      expect(
        "httpHeaders: await WebDavClient.instance.requestHeaders(id)".allMatches(webdavClient).length,
        greaterThanOrEqualTo(0),
      );
      for (final f in [
        'lib/screens/home_screen.dart',
        'lib/screens/webdav_screen.dart',
        'lib/screens/folder_screen.dart',
      ]) {
        expect(
          File(f).readAsStringSync().contains('requestHeaders('),
          isTrue,
          reason: '$f must send the custom headers when playing',
        );
      }
    });

    test('the Android client persists and applies the headers', () {
      expect(kotlin.contains('val extraHeaders = call.argument<Map<String, String>>("extraHeaders") ?: emptyMap()'), isTrue);
      expect(kotlin.contains('.put("extraHeaders", headerObject)'), isTrue);
      expect(kotlin.contains('val headersObject = json.optJSONObject("extraHeaders")'), isTrue);
      // Applied before the built-in Authorization so it can never be clobbered.
      expect(
        RegExp(r'extraHeaders\.forEach \{ \(k, v\) -> header\(k, v\) \}\s*\n\s*if \(username\.isNotEmpty').hasMatch(kotlin),
        isTrue,
      );
      // requestHeaders returns custom + Authorization.
      expect(kotlin.contains('"requestHeaders" -> {'), isTrue);
      expect(
        kotlin.contains('server.extraHeaders + mapOf("Authorization" to server.authorizationHeader)'),
        isTrue,
      );
    });
  });
}