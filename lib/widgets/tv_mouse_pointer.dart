import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/mouse_pointer_store.dart';
import '../utils/tv_helper.dart';

/// Singleton driving the remote-controlled mouse pointer on TV.
///
/// When enabled, a [HardwareKeyboard] handler intercepts D-pad arrows (move
/// the cursor) and OK/center (tap at the cursor) BEFORE the focus system sees
/// them, so the pointer works on every screen, including ones whose D-pad
/// focus traversal is unreliable. The handler deliberately lets keys through
/// (returns false) when:
///  - a text field is being edited (IME open) - arrows must edit text,
///  - the pointer is currently hidden (e.g. player controls auto-hidden) -
///    keys fall through to the screen, which reveals the controls and the
///    pointer reappears.
class TvPointerController extends ChangeNotifier {
  TvPointerController._();

  static final TvPointerController instance = TvPointerController._();

  bool _enabled = false;
  bool _visible = true;
  Offset _position = Offset.zero;
  bool _handlerRegistered = false;

  static const double _step = 32;

  bool get enabled => _enabled;
  bool get visible => _visible;
  Offset get position => _position;

  /// Logical screen size for clamping the cursor.
  Size _screenSize() {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return view.physicalSize / view.devicePixelRatio;
  }

  void syncFromStore() {
    setEnabled(MousePointerStore.instance.enabled);
  }

  void setEnabled(bool value) {
    _enabled = value;
    if (value) {
      _position = Offset(_screenSize().width / 2, _screenSize().height / 2);
      _registerHandler();
    } else {
      _unregisterHandler();
    }
    notifyListeners();
  }

  /// Screens (the player) call this to show/hide the cursor with the controls.
  void setVisible(bool value) {
    if (_visible == value) return;
    _visible = value;
    notifyListeners();
  }

  void _registerHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  void _unregisterHandler() {
    if (!_handlerRegistered) return;
    _handlerRegistered = false;
    HardwareKeyboard.instance.removeHandler(_onKey);
  }

  bool _isEditing() {
    final pf = FocusManager.instance.primaryFocus;
    if (pf == null || pf.context == null) return false;
    final ctx = pf.context!;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _onKey(KeyEvent event) {
    if (!_enabled) return false;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    if (_isEditing()) return false; // let the IME edit text
    if (!_visible) return false; // let the screen react and reveal the pointer
    final key = event.logicalKey;
    final size = _screenSize();
    if (key == LogicalKeyboardKey.arrowLeft) {
      _position = Offset((_position.dx - _step).clamp(0, size.width - 1), _position.dy);
      notifyListeners();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _position = Offset((_position.dx + _step).clamp(0, size.width - 1), _position.dy);
      notifyListeners();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _position = Offset(_position.dx, (_position.dy - _step).clamp(0, size.height - 1));
      notifyListeners();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _position = Offset(_position.dx, (_position.dy + _step).clamp(0, size.height - 1));
      notifyListeners();
      return true;
    }
    final ok = key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA;
    if (ok) {
      unawaited(_tapAt(_position));
      return true;
    }
    return false;
  }

  /// Dispatch a synthetic tap (pointer down + up) at [global] so whatever
  /// InkWell/GestureDetector sits there receives it, exactly like a touch.
  Future<void> _tapAt(Offset global) async {
    final binding = GestureBinding.instance;
    final result = HitTestResult();
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    binding.hitTestInView(result, global, view.viewId);
    final down = PointerDownEvent(position: global, buttons: kPrimaryButton);
    binding.dispatchEvent(down, result);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final up = PointerUpEvent(position: global, buttons: kPrimaryButton);
    binding.dispatchEvent(up, result);
  }

  @override
  void dispose() {
    _unregisterHandler();
    super.dispose();
  }
}

/// Overlay that draws the remote-driven cursor on top of [child] on TV when
/// the pointer is enabled and visible. Place it in `MaterialApp.builder` so
/// it covers pushed routes (player, browsers) too.
class TvMousePointerOverlay extends StatelessWidget {
  const TvMousePointerOverlay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isTvMode(context)) return child;
    return ListenableBuilder(
      listenable: TvPointerController.instance,
      builder: (context, _) {
        final c = TvPointerController.instance;
        if (!c.enabled || !c.visible) return child;
        return Stack(
          children: [
            child,
            Positioned(
              left: c.position.dx - 14,
              top: c.position.dy - 14,
              child: IgnorePointer(
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.25),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary,
                      width: 2,
                    ),
                  ),
                  child: Center(
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
