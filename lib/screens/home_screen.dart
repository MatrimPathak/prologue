import '../models/audio_parts.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audiobook.dart';
import '../services/library_scanner_service.dart';
import '../state/library_controller.dart';
import '../state/player_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';
import '../theme/cover_palette.dart';
import '../widgets/book_cover.dart';
import '../widgets/chapter_components.dart';
import 'book_detail_screen.dart';
import 'player_screen.dart';

/// Home tab matching Chapter's editorial Home screen: greeting header,
/// Continue Listening hero card with blurred cover backdrop, Also Listening,
/// Continue Your Series, and library listening stats.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.onOpenSearch});

  final VoidCallback onOpenSearch;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final player = context.watch<PlayerController>();
    final textTheme = Theme.of(context).textTheme;

    final userEmail =
        library.chapterSession?.email ?? library.settings.chapterUserEmail;
    final rawName = library.chapterSession?.displayName?.trim();
    final firstName = (rawName != null && rawName.isNotEmpty)
        ? rawName.split(RegExp(r'\s+')).first
        : null;
    final hour = DateTime.now().hour;
    final greetingBase = hour < 12
        ? 'Good morning'
        : hour < 18
        ? 'Good afternoon'
        : 'Good evening';
    final greeting = firstName != null
        ? '$greetingBase, $firstName'
        : greetingBase;

    final allBooks = library.listBooks;
    final activeBook = player.currentBook;
    final inProgress =
        allBooks.where((b) => b.isInProgress && b.id != activeBook?.id).toList()
          ..sort(
            (a, b) => (b.lastPlayedAt ?? DateTime(1970)).compareTo(
              a.lastPlayedAt ?? DateTime(1970),
            ),
          );
    final featured =
        activeBook ?? library.mostRecentInProgress ?? allBooks.firstOrNull;
    final alsoListening = [
      for (final b in inProgress)
        if (b.id != featured?.id) b,
    ];
    final nextInSeries = _nextInSeries(allBooks, excludeId: featured?.id);
    final completedCount = allBooks.where((b) => b.isCompleted).length;
    final listeningCount = allBooks.where((b) => b.isInProgress).length;
    final totalHours = library.allBooks.fold<int>(
      0,
      (sum, b) =>
          sum +
          (b.isCompleted
              ? (b.effectiveDuration?.inMinutes ?? 0)
              : b.position.inMinutes),
    );

    final sections = <Widget>[
      if (featured != null) ...[
        ChapterSectionHeader(
          title: featured.isInProgress || activeBook?.id == featured.id
              ? 'Continue listening'
              : 'Ready to listen',
        ),
        CoverThemed(
          key: const Key('featured-cover-theme'),
          coverUrl: featured.displayCoverUrl,
          coverFilePath: featured.coverPath,
          tinted: true,
          child: ContinueListeningCard(
            book: featured,
            whole: audioPartsOf(featured, library.allBooks).length > 1
                ? library.progressOf(featured)
                : null,
            isPlaying: player.currentBookId == featured.id && player.isPlaying,
            positionOverride: player.currentBookId == featured.id
                ? player.position
                : null,
            durationOverride: player.currentBookId == featured.id
                ? player.duration
                : null,
            chapterTitle: player.currentBookId == featured.id
                ? player.currentChapter?.title
                : null,
            onTap: () => BookDetailScreen.open(context, bookId: featured.id),
            onSecondary: () =>
                BookDetailScreen.open(context, bookId: featured.id),
            onTogglePlay: () async {
              if (player.currentBookId == featured.id) {
                await player.togglePlayPause();
              } else {
                await player.openAndPlay(featured);
              }
            },
          ),
        ),
      ],
      if (alsoListening.isNotEmpty) ...[
        const ChapterSectionHeader(title: 'Also listening'),
        _HorizontalBookRow(
          key: const Key('home-also-listening'),
          books: alsoListening,
          onTap: (book) => BookDetailScreen.open(context, bookId: book.id),
        ),
      ],
      if (nextInSeries.isNotEmpty) ...[
        const ChapterSectionHeader(title: 'Continue your series'),
        _HorizontalBookRow(
          key: const Key('home-continue-series'),
          books: nextInSeries,
          onTap: (book) => BookDetailScreen.open(context, bookId: book.id),
        ),
      ],
      if (allBooks.isNotEmpty) ...[
        const ChapterSectionHeader(title: 'Your audio shelf'),
        ChapterCard(
          child: Row(
            children: [
              Expanded(
                child: ChapterStatTile(
                  value: '${allBooks.length}',
                  label: 'In library',
                ),
              ),
              Expanded(
                child: ChapterStatTile(
                  value: '$listeningCount',
                  label: 'Listening',
                ),
              ),
              Expanded(
                child: ChapterStatTile(
                  value: '$completedCount',
                  label: 'Finished',
                  caption: totalHours >= 60
                      ? '${(totalHours / 60).round()}h heard'
                      : null,
                ),
              ),
            ],
          ),
        ),
      ],
    ];

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => library.scanLibrary(requestPermission: true),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  ChapterSpacing.gutter,
                  ChapterSpacing.xl,
                  ChapterSpacing.gutter,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              header: true,
                              child: Text(
                                greeting,
                                style: textTheme.displayMedium?.copyWith(
                                  fontFamily: ChapterTypography.serif,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Search library',
                            icon: const Icon(Icons.search_rounded),
                            onPressed: onOpenSearch,
                          ),
                        ],
                      ),
                      const SizedBox(height: ChapterSpacing.xs),
                      Wrap(
                        spacing: ChapterSpacing.xs,
                        runSpacing: ChapterSpacing.xs,
                        children: [
                          ChapterPill(
                            icon: userEmail != null
                                ? Icons.cloud_done_outlined
                                : Icons.headphones_rounded,
                            label: userEmail != null
                                ? 'Chapter linked · ${library.matchedChapterCount} matched'
                                : 'Local audiobooks',
                          ),
                          if (player.currentBook != null)
                            GestureDetector(
                              onTap: () => PlayerScreen.open(context),
                              child: ChapterPill(
                                icon: player.isPlaying
                                    ? Icons.graphic_eq_rounded
                                    : Icons.pause_rounded,
                                label: player.isPlaying
                                    ? 'Playing now'
                                    : 'Paused',
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: ChapterSpacing.xl),
                    ],
                  ),
                ),
              ),
              if (!library.initialized)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (allBooks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: ChapterEmptyState(
                    icon: Icons.headphones_outlined,
                    title: 'Your audiobook shelf is empty',
                    body: 'Choose your Audiobooks folder to scan .m4b, .opus, .mp3, and other local books.',
                    actionLabel: library.isScanning
                        ? 'Scanning...'
                        : 'Scan Audiobooks',
                    onAction: library.isScanning
                        ? null
                        : () => library.scanLibrary(requestPermission: true),
                    extraActions: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final pickedUri = await FilePicker.pickDirectory(
                            dialogTitle: 'Select Audiobooks Folder',
                          );
                          final picked =
                              LibraryScannerService.pathFromPickedUri(
                                pickedUri,
                              );
                          if (picked != null && picked.isNotEmpty) {
                            await library.setAudiobooksFolder(picked);
                            await library.scanLibrary(requestPermission: true);
                          }
                        },
                        icon: const Icon(Icons.folder_open_rounded),
                        label: const Text('Choose Folder'),
                      ),
                    ],
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    ChapterSpacing.gutter,
                    0,
                    ChapterSpacing.gutter,
                    ChapterSpacing.xl,
                  ),
                  sliver: SliverList.separated(
                    itemCount: sections.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: ChapterSpacing.md),
                    itemBuilder: (_, i) => sections[i],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Audiobook> _nextInSeries(List<Audiobook> books, {String? excludeId}) {
    final activeSeries = <String>{
      for (final b in books)
        if ((b.isInProgress || b.isCompleted) &&
            (b.chapterMatch?.seriesName?.isNotEmpty ?? false))
          b.chapterMatch!.seriesName!,
    };
    final out = <Audiobook>[];
    for (final series in activeSeries) {
      final candidates =
          books
              .where(
                (b) =>
                    b.chapterMatch?.seriesName == series &&
                    !b.isCompleted &&
                    !b.isInProgress &&
                    b.id != excludeId,
              )
              .toList()
            ..sort(
              (a, b) => (a.chapterMatch?.seriesPosition ?? 9999).compareTo(
                b.chapterMatch?.seriesPosition ?? 9999,
              ),
            );
      if (candidates.isNotEmpty) {
        out.add(candidates.first);
      }
    }
    return out;
  }
}

class _HorizontalBookRow extends StatelessWidget {
  const _HorizontalBookRow({
    required this.books,
    required this.onTap,
    super.key,
  });

  final List<Audiobook> books;
  final ValueChanged<Audiobook> onTap;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final rowHeight = 160.0 + (78.0 * textScale.clamp(1.0, 2.2));
    final library = context.read<LibraryController>();
    BookProgress whole(Audiobook b) => library.progressOf(b);
    final colors = context.chapterColors;
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      height: rowHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: books.length,
        separatorBuilder: (_, _) => const SizedBox(width: ChapterSpacing.lg),
        itemBuilder: (context, index) {
          final book = books[index];
          return InkWell(
            borderRadius: BorderRadius.circular(ChapterRadius.sm),
            onTap: () => onTap(book),
            child: SizedBox(
              width: 112,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 112,
                    height: 112,
                    child: BookCover(
                      book: book,
                      size: 112,
                      borderRadius: ChapterRadius.cover,
                    ),
                  ),
                  if (whole(book).fraction > 0) ...[
                    const SizedBox(height: ChapterSpacing.sm),
                    ChapterProgressBar(
                      fraction: whole(book).fraction,
                      height: 3,
                    ),
                  ],
                  const SizedBox(height: ChapterSpacing.sm),
                  Text(
                    book.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall,
                  ),
                  Text(
                    book.displayAuthor,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
