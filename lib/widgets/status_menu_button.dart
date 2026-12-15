import 'package:flutter/material.dart';

import '../theme/chapter_theme.dart';

enum _StatusMenuAction {
  markFinished,
  markThisAndPreviousFinished,
  markNotStarted,
}

/// Shared top-right 3-dot status menu with `Mark as finished`, optional
/// `Mark this and previous as finished`, and `Mark as not started` actions for
/// library items and book chapters.
class StatusMenuButton extends StatelessWidget {
  const StatusMenuButton({
    super.key,
    required this.isFinished,
    required this.isNotStarted,
    required this.onMarkFinished,
    required this.onMarkNotStarted,
    this.onMarkThisAndPreviousFinished,
    this.areThisAndPreviousFinished = false,
    this.badgeSurface = false,
    this.menuKey,
  });

  final bool isFinished;
  final bool isNotStarted;
  final VoidCallback onMarkFinished;
  final VoidCallback onMarkNotStarted;
  final VoidCallback? onMarkThisAndPreviousFinished;
  final bool areThisAndPreviousFinished;
  final bool badgeSurface;
  final Key? menuKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final button = SizedBox(
      width: 32,
      height: 32,
      child: PopupMenuButton<_StatusMenuAction>(
        key: menuKey,
        tooltip: 'More options',
        padding: EdgeInsets.zero,
        iconSize: 18,
        icon: Icon(Icons.more_vert_rounded, color: colors.ink),
        onSelected: (action) {
          switch (action) {
            case _StatusMenuAction.markFinished:
              onMarkFinished();
            case _StatusMenuAction.markThisAndPreviousFinished:
              onMarkThisAndPreviousFinished?.call();
            case _StatusMenuAction.markNotStarted:
              onMarkNotStarted();
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: _StatusMenuAction.markFinished,
            child: Row(
              children: [
                Icon(
                  Icons.check_circle_outline_rounded,
                  size: 18,
                  color: isFinished ? colors.accent : colors.inkMuted,
                ),
                const SizedBox(width: 10),
                const Expanded(child: Text('Mark as finished')),
              ],
            ),
          ),
          if (onMarkThisAndPreviousFinished != null)
            PopupMenuItem(
              value: _StatusMenuAction.markThisAndPreviousFinished,
              child: Row(
                children: [
                  Icon(
                    Icons.done_all_rounded,
                    size: 18,
                    color: areThisAndPreviousFinished
                        ? colors.accent
                        : colors.inkMuted,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('Mark this and previous as finished'),
                  ),
                ],
              ),
            ),
          PopupMenuItem(
            value: _StatusMenuAction.markNotStarted,
            child: Row(
              children: [
                Icon(
                  Icons.restart_alt_rounded,
                  size: 18,
                  color: isNotStarted ? colors.accent : colors.inkMuted,
                ),
                const SizedBox(width: 10),
                const Expanded(child: Text('Mark as not started')),
              ],
            ),
          ),
        ],
      ),
    );

    if (!badgeSurface) return button;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceRaised.withValues(alpha: 0.90),
        shape: BoxShape.circle,
        border: Border.all(color: colors.line.withValues(alpha: 0.65)),
      ),
      child: button,
    );
  }
}
