import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audiobook.dart';
import '../state/library_controller.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';
import '../utils/duration_format.dart';
import 'book_cover.dart';

Future<void> showBookInfoSheet(BuildContext context, Audiobook book) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) =>
          _BookInfoSheet(bookId: book.id, scrollController: scrollController),
    ),
  );
}

class _BookInfoSheet extends StatelessWidget {
  const _BookInfoSheet({required this.bookId, required this.scrollController});

  final String bookId;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final book = library.findById(bookId);
    if (book == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final chapter = book.chapterMatch;

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        Center(
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: theme.colorScheme.outlineVariant,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BookCover(
              book: book,
              size: 96,
              maxHeight: 120,
              borderRadius: ChapterRadius.cover,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.displayTitle,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontFamily: ChapterTypography.serif,
                    ),
                  ),
                  if (book.displaySubtitle != null &&
                      book.displaySubtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      book.displaySubtitle!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    book.displayAuthor,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  if (book.displayNarrator != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Narrated by ${book.displayNarrator}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.textTheme.bodySmall?.color,
                      ),
                    ),
                  ],
                  if (book.displaySeries != null) ...[
                    const SizedBox(height: 6),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(book.displaySeries!),
                      avatar: const Icon(
                        Icons.collections_bookmark_outlined,
                        size: 16,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (book.displayGenres.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: book.displayGenres
                .map(
                  (g) => Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(g),
                  ),
                )
                .toList(),
          ),
        ],
        if (book.displayDescription != null &&
            book.displayDescription!.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'About this book',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            book.displayDescription!,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
          ),
        ],
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      chapter != null
                          ? Icons.cloud_done_rounded
                          : Icons.link_rounded,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Chapter Firestore Link',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (chapter != null) ...[
                  Text(
                    'Linked to "${chapter.title}"'
                    '${chapter.readingStatus != null ? ' (${chapter.readingStatus})' : ''}',
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (chapter.rating != null || chapter.publisher != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (chapter.rating != null)
                          'Rating: ${chapter.rating}★',
                        if (chapter.publisher != null)
                          'Publisher: ${chapter.publisher}',
                      ].join(' • '),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () =>
                            openChapterPickerDialog(context, library, book),
                        icon: const Icon(Icons.swap_horiz_rounded),
                        label: const Text('Change'),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () => library.unlinkChapterBook(book.id),
                        child: const Text('Unlink'),
                      ),
                    ],
                  ),
                ] else ...[
                  Text(
                    library.chapterBooks.isEmpty
                        ? 'Connect the Chapter app in Settings to pull book descriptions, series, genres, and cover art from Firestore.'
                        : 'Not matched automatically. Link this track to a book from your Chapter library.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (library.chapterBooks.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          openChapterPickerDialog(context, library, book),
                      icon: const Icon(Icons.menu_book_rounded),
                      label: const Text('Link with Chapter Book'),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Track File Metadata',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        if (book.isDrive)
          _MetaRow(
            label: 'Source',
            value: book.isDownloaded
                ? 'Google Drive, saved on this phone'
                : 'Streamed from Google Drive',
          )
        else ...[
          _MetaRow(label: 'File Name', value: book.fileName),
          _MetaRow(label: 'Folder Path', value: book.filePath),
        ],
        _MetaRow(
          label: 'Format & Size',
          value:
              '${book.fileExtension.isEmpty ? 'Audio' : book.fileExtension} • ${formatFileSize(book.fileSizeBytes)}',
        ),
        if (book.effectiveDuration != null)
          _MetaRow(
            label: 'Duration',
            value: formatClockDuration(book.effectiveDuration!),
          ),
        if (book.title != book.displayTitle)
          _MetaRow(label: 'Embedded Title', value: book.title),
        if (book.album != null)
          _MetaRow(label: 'Embedded Album', value: book.album!),
        if (book.displayYear != null)
          _MetaRow(label: 'Year', value: '${book.displayYear}'),
        if (book.language != null)
          _MetaRow(label: 'Language', value: book.language!),
        if (book.bitrate != null)
          _MetaRow(
            label: 'Bitrate',
            value: '${(book.bitrate! / 1000).round()} kbps',
          ),
        if (book.sampleRate != null)
          _MetaRow(label: 'Sample Rate', value: '${book.sampleRate} Hz'),
        if (book.chapters.isNotEmpty)
          _MetaRow(
            label: 'Embedded Chapters',
            value: '${book.chapters.length} chapters',
          ),
      ],
    );
  }
}

Future<void> openChapterPickerDialog(
  BuildContext context,
  LibraryController library,
  Audiobook book,
) async {
  var query = '';
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        final filtered = library.chapterBooks.where((cb) {
          if (query.trim().isEmpty) return true;
          final q = query.trim().toLowerCase();
          return cb.title.toLowerCase().contains(q) ||
              cb.authorsLabel.toLowerCase().contains(q);
        }).toList();

        return AlertDialog(
          title: const Text('Select Chapter Book'),
          content: SizedBox(
            width: 380,
            height: 420,
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Search Chapter library...',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => query = v),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: filtered.isEmpty
                      ? const Center(child: Text('No matching books found.'))
                      : ListView.builder(
                          itemCount: filtered.length,
                          itemBuilder: (context, idx) {
                            final item = filtered[idx];
                            return ListTile(
                              dense: true,
                              title: Text(item.title),
                              subtitle: Text(
                                [
                                  if (item.authors.isNotEmpty)
                                    item.authorsLabel,
                                  if (item.seriesLabel != null)
                                    item.seriesLabel!,
                                ].join(' • '),
                              ),
                              onTap: () async {
                                await library.linkBookToChapter(book.id, item);
                                if (dialogContext.mounted) {
                                  Navigator.of(dialogContext).pop();
                                }
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    ),
  );
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}
