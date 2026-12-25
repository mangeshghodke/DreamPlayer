import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/tv_helper.dart';

/// A text field that on Android TV / Fire TV shows the app's blue focus glow
/// when the D-pad selects it and only opens the platform on-screen keyboard
/// (Leanback IME) when the user presses OK on the focused field. This keeps
/// D-pad navigation between fields working - the keyboard window doesn't
/// swallow the arrow keys, so focus never gets stuck on an empty field. On
/// phones and tablets it is a plain [TextField].
class TvTextField extends StatefulWidget {
  const TvTextField({
    super.key,
    required this.controller,
    this.decoration = const InputDecoration(),
    this.obscureText = false,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.textInputAction,
    this.autofillHints,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.maxLines = 1,
    this.enabled = true,
  });

  final TextEditingController controller;
  final InputDecoration decoration;
  final bool obscureText;
  final TextInputType? keyboardType;

  /// When > 1 the field grows into a multi-line text area (used by the custom
  /// headers field, quick win #23).
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final bool autocorrect;
  final bool enableSuggestions;
  final bool enabled;

  @override
  State<TvTextField> createState() => _TvTextFieldState();
}

class _TvTextFieldState extends State<TvTextField> {
  /// Outer node: the D-pad focusable "glow" target.
  late final FocusNode _outerNode = FocusNode();

  /// Inner node: the real [TextField]'s focus node. `skipTraversal` keeps it
  /// out of D-pad traversal so the keyboard window never steals the arrow
  /// keys; it is only focused programmatically on OK to summon the IME.
  late final FocusNode _innerNode = FocusNode(skipTraversal: true);

  @override
  void initState() {
    super.initState();
    _outerNode.addListener(_onOuterFocusChange);
    _innerNode.addListener(_onInnerFocusChange);
  }

  @override
  void dispose() {
    _outerNode.removeListener(_onOuterFocusChange);
    _innerNode.removeListener(_onInnerFocusChange);
    _outerNode.dispose();
    _innerNode.dispose();
    super.dispose();
  }

  void _onOuterFocusChange() {
    if (mounted) setState(() {});
  }

  void _onInnerFocusChange() {
    // When the IME closes (back/Done), hand focus back to the outer glow node
    // so D-pad navigation continues from this field. BUT only when focus did
    // not move somewhere else on purpose (e.g. nextFocus to the next field):
    // if another node already holds primary focus, do not steal it back.
    if (!_innerNode.hasFocus && !_outerNode.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_innerNode.hasFocus &&
            !_outerNode.hasFocus &&
            FocusManager.instance.primaryFocus == null) {
          _outerNode.requestFocus();
        }
      });
    }
    if (mounted) setState(() {});
  }

  bool get _focused => _outerNode.hasFocus || _innerNode.hasFocus;

  void _openKeyboard() {
    _innerNode.requestFocus();
    if (mounted) setState(() {});
  }

  /// Move D-pad focus to the next/previous traversable node. The inner node has
  /// `skipTraversal: true`, so nextFocus/previousFocus lands on the next
  /// field's OUTER node - this is what makes D-pad down move from Username to
  /// Password even while the on-screen keyboard is open (the key event bubbles
  /// from the focused inner node up to this outer Focus, so we catch it here).
  void _moveFocus({required bool forward}) {
    final scope = FocusScope.of(context);
    if (forward) {
      scope.nextFocus();
    } else {
      scope.previousFocus();
    }
  }

  KeyEventResult _onOuterKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter ||
          key == LogicalKeyboardKey.space ||
          key == LogicalKeyboardKey.gameButtonA) {
        _openKeyboard();
        return KeyEventResult.handled;
      }
      // D-pad arrows: navigate between fields (works both when the outer node
      // is focused and while the IME is open on the inner node, because the
      // event bubbles up to here). Without this, focus gets stuck on the
      // first field - "can't move to the password" on the SMB dialog (TV).
      if (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowRight) {
        _moveFocus(forward: true);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowLeft) {
        _moveFocus(forward: false);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final tv = isTvMode(context);
    final field = TextField(
      controller: widget.controller,
      focusNode: _innerNode,
      obscureText: widget.obscureText,
      keyboardType: widget.keyboardType,
      maxLines: widget.maxLines,
      onChanged: widget.onChanged,
      // Default submit behaviour on TV: move to the next field (textInputAction
      // next) or close the keyboard (done), unless the caller supplied one.
      onSubmitted: widget.onSubmitted ??
          (_) {
            if (widget.textInputAction == TextInputAction.done) {
              FocusScope.of(context).unfocus();
            } else {
              _moveFocus(forward: true);
            }
          },
      // On TV, autofocus must go to the OUTER D-pad node, not the inner
      // TextField - otherwise the Leanback IME opens on dialog entry and
      // swallows the arrow keys (username/password fields on the SMB/Jellyfin
      // dialogs became un-navigable, Discord report 2026-11-30).
      autofocus: widget.autofocus && !tv,
      enabled: widget.enabled,
      textInputAction: widget.textInputAction,
      autofillHints: widget.autofillHints,
      autocorrect: widget.autocorrect,
      enableSuggestions: widget.enableSuggestions,
      decoration: widget.decoration,
    );

    if (!tv) return field;

    final focused = _focused;
    final scheme = Theme.of(context).colorScheme;
    return Focus(
      focusNode: _outerNode,
      autofocus: widget.autofocus,
      canRequestFocus: widget.enabled,
      onKeyEvent: _onOuterKey,
      // No focus ring (user decision 2026-11-30): tint + scale only.
      child: AnimatedScale(
        scale: focused ? 1.03 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: focused
                ? scheme.primary.withValues(alpha: 0.15)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: field,
        ),
      ),
    );
  }
}