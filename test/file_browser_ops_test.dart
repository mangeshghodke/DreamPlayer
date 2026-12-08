import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source-reading pins for the file browser rename / move / create-folder
/// actions (quick win #20): the Android and iOS native methods and the Dart
/// wrappers. The screens cannot be pumped (they need a channel), so the
/// wiring is pinned against the sources.
void main() {
  late String kotlin;
  late String swift;
  late String dartService;

  setUpAll(() {
    kotlin = File(
      'android/app/src/main/kotlin/com/dreamplayer/app/FileBrowser.kt',
    ).readAsStringSync();
    swift = File('ios/Runner/FileBrowser.swift').readAsStringSync();
    dartService = File('lib/services/file_browser.dart').readAsStringSync();
  });

  group('Android FileBrowser.kt', () {
    test('the three channel cases exist', () {
      expect(kotlin, contains('"renameFile" ->'));
      expect(kotlin, contains('"createFolder" ->'));
      expect(kotlin, contains('"moveSelection" ->'));
    });

    test('renameFile uses renameTo for paths and renameDocument for trees', () {
      final start = kotlin.indexOf('private fun renameFile(');
      final end = kotlin.indexOf('private fun createFolder(');
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final body = kotlin.substring(start, end);
      expect(body, contains('renameTo(dest)'));
      expect(body, contains('DocumentsContract.renameDocument'));
    });

    test('renameFile refuses a destination that already exists', () {
      final start = kotlin.indexOf('private fun renameFile(');
      final end = kotlin.indexOf('private fun createFolder(');
      final body = kotlin.substring(start, end);
      expect(body, contains('"already_exists"'));
    });

    test('createFolder uses mkdirs / createDocument', () {
      final start = kotlin.indexOf('private fun createFolder(');
      final end = kotlin.indexOf('private fun moveSelection(');
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final body = kotlin.substring(start, end);
      expect(body, contains('mkdirs'));
      expect(body, contains('DocumentsContract.createDocument'));
      expect(body, contains('MIME_TYPE_DIR'));
      // Provider-defined collision behavior must be preflighted too.
      expect(body, contains('listFiles()?.any { it.name == name }'));
    });

    test('moveSelection guards the ancestor cycle and reports failures', () {
      final start = kotlin.indexOf('private fun moveSelection(');
      expect(start, greaterThan(0));
      final body = kotlin.substring(start, start + 5200);
      expect(body, contains('canonicalPath'));
      expect(body, contains('destCanon.startsWith('));
      expect(body, contains('"failures"'));
    });

    test('the same network-prefix refusal as delete', () {
      // SMB / WebDAV / FTP / Jellyfin / raw http are refused natively.
      expect(kotlin, contains('"smb:"'));
      expect(kotlin, contains('"unsupported"'));
    });
  });

  group('Dart wrappers', () {
    test('the three methods forward to dreamplayer/files', () {
      expect(
        dartService,
        contains("Future<String?> renameFile({"),
      );
      expect(
        dartService,
        contains("Future<String?> createFolder({"),
      );
      expect(dartService, contains('Future<FileOpResult> moveFiles({'));
      expect(dartService, contains("'renameFile'"));
      expect(dartService, contains("'createFolder'"));
      expect(dartService, contains("'moveSelection'"));
      expect(dartService, contains('FileOpResult'));
    });
  });

  group('iOS FileBrowser.swift (Task 3 pins, RED until then)', () {
    test('the three channel cases exist', () {
      expect(swift, contains('case "renameFile"'));
      expect(swift, contains('case "createFolder"'));
      expect(swift, contains('case "moveSelection"'));
    });

    test('network prefixes are refused before any filesystem call', () {
      expect(swift, contains('"unsupported"'));
    });

    test('move refuses a cross-volume destination', () {
      // Reviewer finding: the iOS move had no volume check, so a
      // cross-volume request could silently move or fail generically.
      final start = swift.indexOf('case "moveSelection"');
      expect(start, greaterThan(0));
      final body = swift.substring(start, start + 4000);
      expect(body, contains('cross_volume'));
    });
  });

  group('Android SAF contracts', () {
    test('the content:// rename preflights a destination collision', () {
      final start = kotlin.indexOf('private fun renameFile(');
      final end = kotlin.indexOf('private fun createFolder(');
      final body = kotlin.substring(start, end);
      // The SAF branch must not blind-clobber: the parent's children are
      // checked for the name BEFORE any rename call.
      expect(body, contains('listFiles().any { it.name == newName }'));
      expect(body.indexOf('listFiles().any { it.name == newName }'), lessThan(
          body.indexOf('renameTo(newName)')));
    });

    test('a tree path that has no local volume reports unsupported, not '
        'not_found', () {
      final start = kotlin.indexOf('private fun renameFile(');
      final end = kotlin.indexOf('private fun createFolder(');
      final body = kotlin.substring(start, end);
      expect(body, contains('"unsupported"'));
      expect(body, contains('startsWith("tree:")'));
    });
  });
}