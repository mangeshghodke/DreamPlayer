import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Source-reading pins for the 2026-11-30 TV fixes:
//  1. TvTextField D-pad traversal between dialog fields (username -> password).
//  2. Remote-driven mouse pointer option (Settings toggle + overlay + player
//     hides it with the auto-hiding controls).

void main() {
  final tvField =
      File('lib/widgets/tv_text_field.dart').readAsStringSync();
  final pointerWidget =
      File('lib/widgets/tv_mouse_pointer.dart').readAsStringSync();
  final pointerStore =
      File('lib/services/mouse_pointer_store.dart').readAsStringSync();
  final app =
      File('lib/app.dart').readAsStringSync();
  final settings =
      File('lib/screens/settings_screen.dart').readAsStringSync();
  final player =
      File('lib/screens/player_screen.dart').readAsStringSync();

  group('TvTextField D-pad field traversal (2026-11-30)', () {
    test('arrow keys move focus to next/previous field', () {
      expect(tvField, contains('_moveFocus'));
      expect(tvField, contains('LogicalKeyboardKey.arrowDown'));
      expect(tvField, contains('LogicalKeyboardKey.arrowRight'));
      expect(tvField, contains('LogicalKeyboardKey.arrowUp'));
      expect(tvField, contains('LogicalKeyboardKey.arrowLeft'));
      expect(tvField, contains('scope.nextFocus()'));
      expect(tvField, contains('scope.previousFocus()'));
    });

    test('default onSubmitted moves to next field / unfocus on done', () {
      expect(tvField, contains('widget.onSubmitted ??'));
      expect(tvField, contains('_moveFocus(forward: true)'));
      expect(tvField, contains('FocusScope.of(context).unfocus()'));
    });

    test('inner-focus listener does not steal focus when focus moved elsewhere', () {
      expect(tvField,
          contains('FocusManager.instance.primaryFocus == null'));
    });
  });

  group('Mouse pointer (remote D-pad) 2026-11-30', () {
    test('store: pref key, default off, enable/disable', () {
      expect(pointerStore, contains("'dreamplayer.mousePointer'"));
      expect(pointerStore, contains('prefs.getBool(prefsKey) ?? false'));
      expect(pointerStore, contains('Future<void> setEnabled'));
    });

    test('controller intercepts arrows + OK via HardwareKeyboard, taps synthetically', () {
      expect(pointerWidget, contains('HardwareKeyboard.instance.addHandler'));
      expect(pointerWidget, contains('HardwareKeyboard.instance.removeHandler'));
      expect(pointerWidget, contains('PointerDownEvent'));
      expect(pointerWidget, contains('PointerUpEvent'));
      expect(pointerWidget, contains('hitTestInView'));
      expect(pointerWidget, contains('dispatchEvent'));
      // does not steal keys while editing or while pointer hidden
      expect(pointerWidget, contains('_isEditing()'));
      expect(pointerWidget, contains('if (!_visible) return false;'));
    });

    test('overlay draws cursor only when enabled + visible on TV', () {
      expect(pointerWidget, contains('class TvMousePointerOverlay'));
      expect(pointerWidget, contains('if (!c.enabled || !c.visible) return child;'));
      expect(pointerWidget, contains('isTvMode(context)'));
    });

    test('app.dart wraps the whole app (incl. pushed routes) and syncs from store', () {
      expect(app, contains('TvMousePointerOverlay(child: child!)'));
      expect(app, contains('TvPointerController.instance.syncFromStore()'));
      expect(app, contains('MousePointerStore.instance.load()'));
    });

    test('settings row: TV-only, toggles store + controller', () {
      expect(settings, contains("import '../services/mouse_pointer_store.dart';"));
      expect(settings, contains("import '../widgets/tv_mouse_pointer.dart';"));
      expect(settings, contains('Mouse pointer (remote D-pad)'));
      expect(settings, contains('await MousePointerStore.instance.setEnabled(value);'));
      expect(settings, contains('TvPointerController.instance.setEnabled(value);'));
      // The row is TV-gated inline (the section builders no longer see
      // build()'s local `isTv` since the two-pane extraction).
      expect(settings,
          contains('if (isTvMode(context))\n                  SwitchListTile'));
    });

    test('player hides the pointer with the auto-hiding controls', () {
      expect(player, contains('void _syncPointer()'));
      expect(player,
          contains('TvPointerController.instance.setVisible(_controlsVisible && !_inPip)'));
      // synced on show, on the auto-hide timer, on tap-hide, and on BACK-hide
      expect(player, contains('_syncPointer();\n    _restartHideTimer();'));
      expect(player,
          contains('setState(() => _controlsVisible = false);\n        _syncPointer();'));
      // pointer comes back when leaving the player
      expect(player,
          contains('TvPointerController.instance.setVisible(true);'));
    });

    test('audio seed shows audio UI from frame 1 (no video flash on TV)', () {
      // "_isAudioOnly" must not require _backendReady when the extension seed
      // already says audio - otherwise the video surface flashes first.
      expect(player,
          contains('bool get _isAudioOnly => !_hasVideoTrack && (_backendReady || _audioSeeded);'));
    });
  });

  group('SMB past-EOF read must not fatalError (m4a stall on TV, 2026-11-30)', () {
    final raf =
        File('android/app/src/main/kotlin/com/dreamplayer/app/LibSmb2RandomAccessFile.kt')
            .readAsStringSync();
    final ds =
        File('android/app/src/main/kotlin/com/dreamplayer/app/SmbDataSource.kt')
            .readAsStringSync();

    test('RAF read returns -1 at EOF (0 from smb2_pread past EOF is EOF, not 0)', () {
      // smb2_pread at/past EOF returns 0; the prefetch treated got==0 as a
      // failure -> reconnect -> 6x -> fatalError at offset > fileSize.
      expect(raf, contains('// Returning 0 here made SmbDataSource'));
      expect(raf, contains('return -1'));
      expect(raf, isNot(contains('return n\n    }')));
    });

    test('prefetch carving clamps readAt/readLen to fileSize', () {
      expect(ds, contains('if (readAt >= fileSize) {'));
      expect(ds, contains('readLen = minOf(readLen, (fileSize - readAt).toInt())'));
    });
  });
}
