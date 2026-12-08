import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// The Save / Share sheet shown after a screenshot capture (quick win #16).
///
/// [bytes] null means the engine could not capture (no video surface to
/// copy - PiP, the TextureView sink of the Hardware SDR tone-mapping
/// setting, the iOS software playback path); the sheet then only explains
/// that instead of offering actions that cannot work. The capture shows the
/// video frame as displayed - Dolby Vision / HDR appears tone-mapped and
/// subtitles and controls are not included - which the note says plainly.
class ScreenshotSheet extends StatefulWidget {
  const ScreenshotSheet({
    super.key,
    required this.bytes,
    required this.onSave,
    required this.onShare,
  });

  final Uint8List? bytes;

  /// Answers whether the PNG reached the photo library.
  final Future<bool> Function() onSave;

  /// Answers whether the share sheet opened.
  final Future<bool> Function() onShare;

  static Future<void> show(
    BuildContext context, {
    required Uint8List? bytes,
    required Future<bool> Function() onSave,
    required Future<bool> Function() onShare,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF17171B),
      builder: (_) => ScreenshotSheet(
        bytes: bytes,
        onSave: onSave,
        onShare: onShare,
      ),
    );
  }

  @override
  State<ScreenshotSheet> createState() => _ScreenshotSheetState();
}

class _ScreenshotSheetState extends State<ScreenshotSheet> {
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bytes = widget.bytes;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.playerScreenshotTitle,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              if (bytes == null) ...[
                Text(
                  l10n.playerScreenshotUnavailable,
                  style: const TextStyle(
                      color: Colors.white70, fontSize: 13, height: 1.35),
                ),
              ] else ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.playerScreenshotNote,
                  style: const TextStyle(
                      color: Colors.white38, fontSize: 11, height: 1.3),
                ),
                if (_failed) ...[
                  const SizedBox(height: 4),
                  Text(
                    l10n.playerScreenshotFailed,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12,
                    ),
                  ),
                ],
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.photo_library_outlined,
                      color: Colors.white70),
                  title: Text(l10n.playerScreenshotSave,
                      style: const TextStyle(color: Colors.white)),
                  onTap: () async {
                    // Navigator captured before the gap (the lint's
                    // context-across-async rule); the sheet stays mounted
                    // unless the widget object went away.
                    final navigator = Navigator.of(context);
                    final ok = await widget.onSave();
                    if (ok) {
                      navigator.pop();
                    } else if (mounted) {
                      setState(() => _failed = true);
                    }
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.share_outlined, color: Colors.white70),
                  title: Text(l10n.playerScreenshotShare,
                      style: const TextStyle(color: Colors.white)),
                  onTap: () async {
                    final navigator = Navigator.of(context);
                    final ok = await widget.onShare();
                    if (ok) {
                      navigator.pop();
                    } else if (mounted) {
                      // Same failure line as Save - a dead-looking button is
                      // worse than no button.
                      setState(() => _failed = true);
                    }
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
