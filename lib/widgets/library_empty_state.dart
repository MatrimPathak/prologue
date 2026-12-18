import 'package:flutter/material.dart';

import '../models/app_settings.dart';
import '../state/library_controller.dart';
import 'chapter_components.dart';

/// What an empty shelf says. Audiobooks come from Chapter (Google Drive
/// links set in its admin site), so it offers only that. A folder of files
/// on the phone stays available from Settings → Local library.
class LibraryEmptyState extends StatelessWidget {
  const LibraryEmptyState({
    super.key,
    required this.library,
    required this.onOpenSettings,
  });

  final LibraryController library;

  /// Opens Settings, where Chapter is connected.
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final connected =
        library.chapterSession != null &&
        library.settings.chapterMode != ChapterConnectionMode.disabled;

    if (!connected) {
      return ChapterEmptyState(
        key: const Key('empty-connect-chapter'),
        icon: Icons.headphones_outlined,
        title: 'Your shelf is empty',
        body:
            'Connect Chapter to listen to the audiobooks linked to its books, '
            'streamed from Google Drive.',
        actionLabel: 'Connect Chapter',
        onAction: onOpenSettings,
      );
    }
    final syncing = library.isSyncingChapter;
    final problem = library.chapterError ?? library.chapterWarning;
    return ChapterEmptyState(
      key: const Key('empty-sync-chapter'),
      icon: Icons.cloud_outlined,
      title: syncing ? 'Getting your audiobooks…' : 'No audiobooks yet',
      body: problem != null && !syncing
          ? "Couldn't get your audiobooks from Chapter: $problem"
          : "Audiobooks appear here once an audiobook edition in Chapter's "
                'admin site has Google Drive files.',
      actionLabel: syncing ? 'Syncing…' : 'Sync with Chapter',
      onAction: syncing ? null : library.syncWithChapter,
    );
  }
}
