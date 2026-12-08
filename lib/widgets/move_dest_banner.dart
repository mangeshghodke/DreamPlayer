import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// The banner shown by the file browser while a move is armed (quick win
/// #20): the user picks "Move to folder" on a selection, browses to the
/// destination, and confirms here. Cancel drops the pending move without
/// touching anything.
class MoveDestBanner extends StatelessWidget {
  const MoveDestBanner({
    super.key,
    required this.count,
    required this.onMove,
    required this.onCancel,
  });

  final int count;
  final Future<void> Function() onMove;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                count == 1 ? l10n.fileBrowserMoveOne : l10n.fileBrowserMoveBanner(count),
                style: theme.textTheme.bodyMedium,
              ),
            ),
            TextButton(
              onPressed: onCancel,
              child: Text(l10n.fileBrowserMoveCancel),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => onMove(),
              child: Text(l10n.fileBrowserMoveHere),
            ),
          ],
        ),
      ),
    );
  }
}