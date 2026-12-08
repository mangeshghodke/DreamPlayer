import 'package:dream_player/utils/file_name_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('fileNameError', () {
    test('ordinary names are valid', () {
      expect(fileNameError('Oldboy.mkv'), isNull);
      expect(fileNameError('a (2).mkv'), isNull);
      expect(fileNameError('Season 01'), isNull);
    });

    test('empty, whitespace-only and trimmed-away names are rejected', () {
      expect(fileNameError(''), 'empty');
      expect(fileNameError('   '), 'empty');
    });

    test('names containing a path separator are rejected', () {
      expect(fileNameError('a/b.mkv'), 'slash');
      expect(fileNameError('/a.mkv'), 'slash');
    });

    test('names that are only dots (path traversal shapes) are rejected', () {
      expect(fileNameError('.'), 'dots');
      expect(fileNameError('..'), 'dots');
    });

    test('dots mixed with whitespace are rejected (". .")', () {
      expect(fileNameError('. .'), 'dots');
      expect(fileNameError(' .. '), 'dots');
      expect(fileNameError('.a.'), isNull);
    });
  });

  group('isAncestorPath', () {
    test('true for a strict prefix path', () {
      expect(isAncestorPath('/storage/sdcard/Movies', '/storage/sdcard/Movies/a.mkv'), isTrue);
      expect(isAncestorPath('tree:abc/Season 1', 'tree:abc/Season 1/a.mkv'), isTrue);
    });

    test('false for a sibling sharing a name prefix', () {
      expect(isAncestorPath('/storage/sdcard/Movies', '/storage/sdcard/Movies2/a.mkv'), isFalse);
    });

    test('false for the same path (a folder is not its own ancestor)', () {
      expect(isAncestorPath('/a/b', '/a/b'), isFalse);
    });
  });

  group('uniqueName', () {
    test('appends " (2)" before the extension on collision', () {
      expect(
        uniqueName('a.mkv', (candidate) => candidate == 'a.mkv'),
        'a (2).mkv',
      );
    });

    test('keeps counting up while candidates exist', () {
      final taken = {'a.mkv', 'a (2).mkv'};
      expect(
        uniqueName('a.mkv', taken.contains),
        'a (3).mkv',
      );
    });

    test('returns the candidate untouched when free', () {
      expect(
        uniqueName('a.mkv', (_) => false),
        'a.mkv',
      );
    });

    test('extensionless names get the suffix appended', () {
      expect(
        uniqueName('folder', (candidate) => candidate == 'folder'),
        'folder (2)',
      );
    });
  });
}