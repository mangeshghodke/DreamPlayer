import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/tv_helper.dart';

/// A [ListTile] with the app's TV focus treatment: blue border + primary glow
/// + slight scale when focused, and select/enter/space/gameButtonA activation
/// via [Focus.onKeyEvent] (media-center keys don't activate an InkWell).
///
/// On phones/tablets (`isTvMode == false`) this renders a plain [ListTile] so
/// touch behaviour is unchanged.
class TvTile extends StatelessWidget {
  const TvTile({
    super.key,
    this.leading,
    this.title,
    this.subtitle,
    this.trailing,
    this.dense,
    this.enabled = true,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.autofocus = false,
  });

  final Widget? leading;
  final Widget? title;
  final Widget? subtitle;
  final Widget? trailing;
  final bool? dense;
  final bool enabled;
  final VoidCallback? onTap;

  /// Take focus when this tile is first built. Used by the TV Settings rail so
  /// the selected category holds focus on entry and the first D-pad press
  /// lands somewhere useful.
  final bool autofocus;

  /// Long-press (touch) or a held select key (TV). Used for destructive
  /// secondary actions such as delete, which must never be the primary tap.
  final VoidCallback? onLongPress;

  /// Selected state for multi-select (long-press then act).
  final bool selected;

  @override
  Widget build(BuildContext context) {
    if (!isTvMode(context)) {
      return ListTile(
        selected: selected,
        leading: leading,
        title: title,
        subtitle: subtitle,
        trailing: trailing,
        dense: dense,
        enabled: enabled,
        onTap: enabled ? onTap : null,
        onLongPress: enabled ? onLongPress : null,
      );
    }
    return TvFocusWrap(
      onTap: enabled ? onTap : null,
      onLongPress: enabled ? onLongPress : null,
      autofocus: autofocus,
      child: ListTile(
        leading: leading,
        title: title,
        subtitle: subtitle,
        trailing: trailing,
        dense: dense,
        enabled: enabled,
        onTap: enabled ? onTap : null,
        onLongPress: enabled ? onLongPress : null,
      ),
    );
  }
}

/// TV focus treatment with held-key long-press.
///
/// [TvTile] itself is stateless, so the hold timer lives here. Mirrors the
/// proven 500 ms hold used by `FolderCard`: a short press activates, a hold
/// fires the secondary action, and key auto-repeat is swallowed so
/// `ActivateIntent` cannot fire the primary action mid-hold.
///
/// Public (rather than private to this file) because `EpisodeRow` (issue #38)
/// is a custom row that cannot use [ListTile] - its leading is capped at 56 px
/// by `maxIconHeightConstraint` - and must keep exactly this focus chrome,
/// which is the only thing making D-pad focus visible on TV.
class TvFocusWrap extends StatefulWidget {
  const TvFocusWrap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.margin = const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    this.autofocus = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Forwarded to the wrapping [Focus] so the caller can decide which tile
  /// holds focus when a list first appears.
  final bool autofocus;

  /// Inset around the focused child.
  ///
  /// The default suits a [ListTile] row. A grid cell supplies its own spacing
  /// through the grid delegate, so it passes [EdgeInsets.zero] instead of
  /// being inset twice.
  final EdgeInsets margin;

  @override
  State<TvFocusWrap> createState() => TvFocusWrapState();
}

class TvFocusWrapState extends State<TvFocusWrap> {
  Timer? _holdTimer;
  bool _longPressFired = false;

  static bool _isSelectKey(KeyEvent event) {
    final key = event.logicalKey;
    return key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA;
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!isTvMode(context)) return KeyEventResult.ignored;
    if (!_isSelectKey(event)) return KeyEventResult.ignored;
    // TvFocusWrap without onTap/onLongPress wraps plain buttons (e.g. Play).
    // Don't swallow the key event - let the child widget's onPressed fire.
    if (widget.onTap == null && widget.onLongPress == null) {
      return KeyEventResult.ignored;
    }

    if (event is KeyDownEvent) {
      // A tile with no destructive secondary action keeps the original
      // press-to-activate timing. The held-key path is opt-in so that adding
      // delete to one row cannot change activation latency everywhere else.
      if (widget.onLongPress == null) {
        widget.onTap?.call();
        return KeyEventResult.handled;
      }
      _longPressFired = false;
      _holdTimer?.cancel();
      _holdTimer = Timer(const Duration(milliseconds: 500), () {
        if (!mounted || widget.onLongPress == null) return;
        _longPressFired = true;
        widget.onLongPress!();
      });
      return KeyEventResult.handled;
    }

    // Swallow auto-repeat so a held key cannot re-fire the primary action.
    if (event is KeyRepeatEvent) return KeyEventResult.handled;

    if (event is KeyUpEvent) {
      _holdTimer?.cancel();
      // Only tiles WITH a long-press defer activation to key release. Calling
      // the tap here for a tile that already activated on key-down would fire
      // the action twice per remote press.
      if (widget.onLongPress != null && !_longPressFired) {
        widget.onTap?.call();
      }
      _longPressFired = false;
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      onKeyEvent: _handleKeyEvent,
      autofocus: widget.autofocus,
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          final primary = Theme.of(context).colorScheme.primary;
          // No focus RING (user decision 2026-11-30, matching Nova / Just
          // Player / mpv-android): scale-up + soft tint only, no border/glow.
          return AnimatedScale(
            scale: focused ? 1.05 : 1.0,
            duration: const Duration(milliseconds: 150),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              margin: widget.margin,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: focused
                    ? primary.withValues(alpha: 0.3)
                    : Colors.transparent,
              ),
              // A transparent Material gives the ListTile its own ink
              // surface. Without it the AnimatedContainer's background hides
              // the ListTile's ink splashes and Flutter throws a debug
              // assertion the moment a row is focused.
              child: Material(
                type: MaterialType.transparency,
                child: widget.child,
              ),
            ),
          );
        },
      ),
    );
  }
}
