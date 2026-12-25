import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import 'package:flutter/services.dart';

import '../services/audio_transcode_store.dart';

/// Shared Volume Amplification (All Channels) + individual
/// Front / Center / Surround trims and per-group Mute switches used in both
/// Settings → Audio and the Player Playback Settings sheet.
class Ac3VolumeControls extends StatelessWidget {
  const Ac3VolumeControls({
    super.key,
    required this.config,
    required this.onChanged,
    this.darkSurface = false,
    this.transcodeAllFormats = false,
    this.statusNote,
  });

  final Ac3VolumeConfig config;
  final ValueChanged<Ac3VolumeConfig> onChanged;
  final bool darkSurface;
  final bool transcodeAllFormats;
  final String? statusNote;

  @override
  Widget build(BuildContext context) {
    final textPrimary = darkSurface
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    final textSecondary = darkSurface
        ? Colors.white60
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final accent = darkSurface
        ? const Color(0xFF7C8BFF)
        : Theme.of(context).colorScheme.primary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (statusNote != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              statusNote!,
              style: TextStyle(
                color: darkSurface ? Colors.amberAccent : textSecondary,
                fontSize: 12,
              ),
            ),
          ),
        _ChannelSliderRow(
          label: AppLocalizations.of(context).ac3AllChannels,
          db: config.allDb,
          minDb: Ac3VolumeConfig.minAllDb,
          maxDb: Ac3VolumeConfig.maxAllDb,
          muted: config.allMuted,
          textPrimary: textPrimary,
          textSecondary: textSecondary,
          accent: accent,
          onDbChanged: (v) => onChanged(config.copyWith(allDb: v)),
          onMuteToggled: () =>
              onChanged(config.copyWith(allMuted: !config.allMuted)),
        ),
        _ChannelSliderRow(
          label: AppLocalizations.of(context).ac3Front,
          db: config.frontDb,
          minDb: Ac3VolumeConfig.minChannelDb,
          maxDb: Ac3VolumeConfig.maxChannelDb,
          muted: config.frontMuted,
          textPrimary: textPrimary,
          textSecondary: textSecondary,
          accent: accent,
          onDbChanged: (v) => onChanged(config.copyWith(frontDb: v)),
          onMuteToggled: () =>
              onChanged(config.copyWith(frontMuted: !config.frontMuted)),
        ),
        _ChannelSliderRow(
          label: AppLocalizations.of(context).ac3Center,
          db: config.centerDb,
          minDb: Ac3VolumeConfig.minChannelDb,
          maxDb: Ac3VolumeConfig.maxChannelDb,
          muted: config.centerMuted,
          textPrimary: textPrimary,
          textSecondary: textSecondary,
          accent: accent,
          onDbChanged: (v) => onChanged(config.copyWith(centerDb: v)),
          onMuteToggled: () =>
              onChanged(config.copyWith(centerMuted: !config.centerMuted)),
        ),
        _ChannelSliderRow(
          label: AppLocalizations.of(context).ac3Surround,
          db: config.surroundDb,
          minDb: Ac3VolumeConfig.minChannelDb,
          maxDb: Ac3VolumeConfig.maxChannelDb,
          muted: config.surroundMuted,
          textPrimary: textPrimary,
          textSecondary: textSecondary,
          accent: accent,
          onDbChanged: (v) => onChanged(config.copyWith(surroundDb: v)),
          onMuteToggled: () =>
              onChanged(config.copyWith(surroundMuted: !config.surroundMuted)),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                transcodeAllFormats
                    ? 'Applies to all audio formats (transcoded to AC-3).'
                    : 'Applies to AC-3 transcoded surround; native AC-3/DTS passthrough untouched.',
                style: TextStyle(color: textSecondary, fontSize: 11),
              ),
            ),
            TextButton(
              onPressed: config.isDefault
                  ? null
                  : () => onChanged(Ac3VolumeConfig.defaults),
              child: const Text('Reset'),
            ),
          ],
        ),
      ],
    );
  }
}

class _ChannelSliderRow extends StatelessWidget {
  const _ChannelSliderRow({
    required this.label,
    required this.db,
    required this.minDb,
    required this.maxDb,
    required this.muted,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.onDbChanged,
    required this.onMuteToggled,
  });

  final String label;
  final double db;
  final double minDb;
  final double maxDb;
  final bool muted;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final ValueChanged<double> onDbChanged;
  final VoidCallback onMuteToggled;

  @override
  Widget build(BuildContext context) {
    final rounded = db.round();
    final valueText = muted
        ? 'Muted'
        : rounded > 0
            ? '+$rounded dB'
            : '$rounded dB';
    final divisions = (maxDb - minDb).round();

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: muted ? textSecondary : textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Text(
                valueText,
                style: TextStyle(
                  color: muted
                      ? Colors.redAccent
                      : (rounded != 0 ? accent : textSecondary),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: muted
                    ? AppLocalizations.of(context).ac3Unmute(label)
                    : AppLocalizations.of(context).ac3Mute(label),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  muted ? Icons.volume_off : Icons.volume_up,
                  size: 18,
                  color: muted ? Colors.redAccent : textSecondary,
                ),
                onPressed: onMuteToggled,
              ),
            ],
          ),
          const SizedBox(height: 4),
          _DpadChannelSlider(
            db: db,
            minDb: minDb,
            maxDb: maxDb,
            divisions: divisions,
            label: valueText,
            muted: muted,
            accent: accent,
            onDbChanged: onDbChanged,
          ),
        ],
      ),
    );
  }
}

/// D-pad aware slider: Left/Right adjust dB in 1 dB steps while Up/Down
/// traverse between focusable UI rows instead of scrubbing the slider.
class _DpadChannelSlider extends StatelessWidget {
  const _DpadChannelSlider({
    required this.db,
    required this.minDb,
    required this.maxDb,
    required this.divisions,
    required this.label,
    required this.muted,
    required this.accent,
    required this.onDbChanged,
  });

  final double db;
  final double minDb;
  final double maxDb;
  final int divisions;
  final String label;
  final bool muted;
  final Color accent;
  final ValueChanged<double> onDbChanged;

  KeyEventResult _handleKey(BuildContext context, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (!muted && db > minDb) {
        onDbChanged((db - 1.0).clamp(minDb, maxDb).toDouble());
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (!muted && db < maxDb) {
        onDbChanged((db + 1.0).clamp(minDb, maxDb).toDouble());
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      final scope = FocusScope.of(context);
      final moved = scope.previousFocus() ||
          scope.focusInDirection(TraversalDirection.up);
      return moved ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      final scope = FocusScope.of(context);
      final moved = scope.nextFocus() ||
          scope.focusInDirection(TraversalDirection.down);
      return moved ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: !muted,
      onKeyEvent: (node, event) => _handleKey(node.context ?? context, event),
      child: Builder(
        builder: (focusContext) {
          final focused = Focus.of(focusContext).hasFocus;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: focused
                  ? accent.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: focused
                    ? accent.withValues(alpha: 0.65)
                    : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: ExcludeFocus(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  thumbShape: RoundSliderThumbShape(
                    enabledThumbRadius: focused ? 10 : 8,
                  ),
                  trackHeight: focused ? 4.5 : 3.5,
                ),
                child: Slider(
                  value: db.clamp(minDb, maxDb).toDouble(),
                  min: minDb,
                  max: maxDb,
                  divisions: divisions > 0 ? divisions : null,
                  label: label,
                  onChanged: muted
                      ? null
                      : (v) => onDbChanged(v.roundToDouble()),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
