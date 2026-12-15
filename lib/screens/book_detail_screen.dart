import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audiobook.dart';
import '../state/library_controller.dart';
import '../state/player_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';
import '../theme/cover_palette.dart';
import '../utils/duration_format.dart';
import '../widgets/book_cover.dart';
import '../widgets/book_info_sheet.dart';
import '../widgets/mini_player_bar.dart';
import '../widgets/status_menu_button.dart';

/// Chapter-aligned book detail page displaying cover-derived theming, a hero
/// cover, editorial typography, an in-place Play/Pause control, About summary,
/// genre chips, Chapter Firestore link controls, and track/edition metadata.
class BookDetailScreen extends StatefulWidget {
  const BookDetailScreen({
    super.key,
    required this.bookId,
    this.openedFromPlayer = false,
  });

  final String bookId;
  final bool openedFromPlayer;

  static Future<void> open(
    BuildContext context, {
    required String bookId,
    bool openedFromPlayer = false,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BookDetailScreen(
          bookId: bookId,
          openedFromPlayer: openedFromPlayer,
        ),
      ),
    );
  }

  @override
  State<BookDetailScreen> createState() => _BookDetailScreenState();
}

class _BookDetailScreenState extends State<BookDetailScreen> {
  final _scrollController = ScrollController();
  final _titleKey = GlobalKey();
  bool _titleOffScreen = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateAppBarTitle);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _updateAppBarTitle() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _titleKey.currentContext?.findRenderObject() as RenderBox?;
      final barBottom = MediaQuery.paddingOf(context).top + kToolbarHeight;
      final offScreen =
          box == null ||
          box.localToGlobal(Offset(0, box.size.height)).dy <= barBottom;
      if (offScreen != _titleOffScreen) {
        setState(() => _titleOffScreen = offScreen);
      }
    });
  }

  Future<void> _togglePlayForBook(
    PlayerController player,
    Audiobook book,
  ) async {
    if (player.currentBookId == book.id) {
      await player.togglePlayPause();
    } else {
      await player.openAndPlay(book);
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final player = context.watch<PlayerController>();
    final book = library.findById(widget.bookId);

    if (book == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Audiobook not found.')),
      );
    }

    final isActiveBook = player.currentBookId == book.id;
    final isPlaying = isActiveBook && player.isPlaying;
    final totalDuration = book.effectiveDuration;
    final remaining = book.remainingWith(
      positionOverride: isActiveBook ? player.position : null,
      totalDurationOverride: isActiveBook ? player.duration : null,
    );
    final progress = book.chapters.isNotEmpty
        ? book.progress.clamp(0.0, 1.0)
        : (isActiveBook &&
                  player.duration != null &&
                  player.duration! > Duration.zero
              ? (player.position.inMilliseconds /
                        player.duration!.inMilliseconds)
                    .clamp(0.0, 1.0)
              : book.progress.clamp(0.0, 1.0));
    final chapter = book.chapterMatch;

    final progressLabel = book.isCompleted
        ? 'Finished'
        : '${(progress * 100).round()}% completed'
              '${remaining != null && remaining > Duration.zero ? ' · ${formatHumanDuration(remaining)} left' : ''}';

    final summaryParts = <String>[
      if (totalDuration != null) formatHumanDuration(totalDuration),
      if (book.displayYear != null) '${book.displayYear}',
    ];

    return CoverThemed(
      coverUrl: book.displayCoverUrl,
      coverFilePath: book.coverPath,
      child: Builder(
        builder: (themedContext) {
          final theme = Theme.of(themedContext);
          final colors = themedContext.chapterColors;
          return Scaffold(
            appBar: AppBar(
              title: _titleOffScreen
                  ? Text(
                      book.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontFamily: ChapterTypography.serif,
                      ),
                    )
                  : null,
            ),
            body: DefaultTabController(
              length: 3,
              child: NestedScrollView(
                controller: _scrollController,
                headerSliverBuilder: (innerContext, _) => [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      ChapterSpacing.gutter,
                      ChapterSpacing.xs,
                      ChapterSpacing.gutter,
                      ChapterSpacing.lg,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: BookCover(
                              key: const Key('book-detail-cover'),
                              book: book,
                              size: book.defaultCoverAspectRatio >= 0.9
                                  ? 216
                                  : 176,
                              maxWidth: 216,
                              maxHeight: 264,
                              borderRadius: ChapterRadius.cover,
                            ),
                          ),
                          const SizedBox(height: ChapterSpacing.xl),
                          Semantics(
                            header: true,
                            child: Text(
                              key: _titleKey,
                              book.displayTitle,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.displayMedium?.copyWith(
                                fontFamily: ChapterTypography.serif,
                              ),
                            ),
                          ),
                          if (book.displaySubtitle != null &&
                              book.displaySubtitle!.isNotEmpty) ...[
                            const SizedBox(height: ChapterSpacing.xs),
                            Text(
                              book.displaySubtitle!,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontStyle: FontStyle.italic,
                                fontWeight: FontWeight.w400,
                                color: colors.inkMuted,
                              ),
                            ),
                          ],
                          const SizedBox(height: ChapterSpacing.xs),
                          Text(
                            book.displayAuthor,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (book.displayNarrator != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Narrated by ${book.displayNarrator}',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.inkMuted,
                              ),
                            ),
                          ],
                          if (book.displaySeries != null) ...[
                            const SizedBox(height: ChapterSpacing.xs),
                            Text(
                              book.displaySeries!,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.inkMuted,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                          if (summaryParts.isNotEmpty) ...[
                            const SizedBox(height: ChapterSpacing.xs),
                            Text(
                              summaryParts.join(' · '),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.inkMuted,
                              ),
                            ),
                          ],
                          const SizedBox(height: ChapterSpacing.xl),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      progressLabel,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w500,
                                            color: colors.ink,
                                          ),
                                    ),
                                    const SizedBox(height: 8),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                        ChapterRadius.pill,
                                      ),
                                      child: LinearProgressIndicator(
                                        value: book.isCompleted
                                            ? 1.0
                                            : progress,
                                        minHeight: 7,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: ChapterSpacing.md),
                              SizedBox(
                                width: 48,
                                height: 48,
                                child: IconButton.filled(
                                  key: const Key('book-detail-play-button'),
                                  tooltip: isPlaying ? 'Pause' : 'Play',
                                  style: IconButton.styleFrom(
                                    backgroundColor: colors.accent,
                                    foregroundColor: colors.paper,
                                    shape: const CircleBorder(),
                                  ),
                                  iconSize: 26,
                                  onPressed: () =>
                                      _togglePlayForBook(player, book),
                                  icon: Icon(
                                    isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _TabBarHeaderDelegate(
                      backgroundColor: theme.scaffoldBackgroundColor,
                      tabBar: TabBar(
                        indicatorColor: colors.accent,
                        labelColor: colors.accent,
                        unselectedLabelColor: colors.inkMuted,
                        dividerColor: colors.line.withValues(alpha: 0.45),
                        labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                        tabs: const [
                          Tab(key: Key('book-detail-tab-about'), text: 'About'),
                          Tab(
                            key: Key('book-detail-tab-chapters'),
                            text: 'Chapters',
                          ),
                          Tab(
                            key: Key('book-detail-tab-series'),
                            text: 'In this series',
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                body: TabBarView(
                  children: [
                    _AboutTabBody(
                      book: book,
                      library: library,
                      totalDuration: totalDuration,
                      chapter: chapter,
                    ),
                    _ChaptersTabBody(
                      book: book,
                      isActiveBook: isActiveBook,
                      player: player,
                    ),
                    _SeriesTabBody(
                      book: book,
                      library: library,
                      openedFromPlayer: widget.openedFromPlayer,
                    ),
                  ],
                ),
              ),
            ),
            bottomNavigationBar: widget.openedFromPlayer
                ? null
                : MiniPlayerBar(resumeBook: library.mostRecentInProgress),
          );
        },
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        top: ChapterSpacing.xl,
        bottom: ChapterSpacing.sm,
      ),
      child: Text(
        title,
        style: Theme.of(context).textTheme.headlineSmall
            ?.copyWith(fontFamily: ChapterTypography.serif),
      ),
    );
  }
}

class _ExpandableDescription extends StatefulWidget {
  const _ExpandableDescription({required this.text});

  final String text;

  @override
  State<_ExpandableDescription> createState() => _ExpandableDescriptionState();
}

class _ExpandableDescriptionState extends State<_ExpandableDescription> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final isLong = widget.text.length > 260;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.text,
          maxLines: isLong && !_expanded ? 5 : null,
          overflow: isLong && !_expanded ? TextOverflow.ellipsis : null,
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
        ),
        if (isLong) ...[
          const SizedBox(height: ChapterSpacing.xs),
          TextButton(
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => setState(() => _expanded = !_expanded),
            child: Text(
              _expanded ? 'Show less' : 'Read more',
              style: theme.textTheme.labelLarge?.copyWith(color: colors.accent),
            ),
          ),
        ],
      ],
    );
  }
}

class _DetailFactRow extends StatelessWidget {
  const _DetailFactRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.inkMuted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.ink),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabBarHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _TabBarHeaderDelegate({
    required this.tabBar,
    required this.backgroundColor,
  });

  final TabBar tabBar;
  final Color backgroundColor;

  @override
  double get minExtent => tabBar.preferredSize.height;

  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return ColoredBox(color: backgroundColor, child: tabBar);
  }

  @override
  bool shouldRebuild(covariant _TabBarHeaderDelegate oldDelegate) =>
      tabBar != oldDelegate.tabBar ||
      backgroundColor != oldDelegate.backgroundColor;
}

class _AboutTabBody extends StatelessWidget {
  const _AboutTabBody({
    required this.book,
    required this.library,
    required this.totalDuration,
    required this.chapter,
  });

  final Audiobook book;
  final LibraryController library;
  final Duration? totalDuration;
  final ChapterBookDetails? chapter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final hasDescription =
        book.displayDescription != null &&
        book.displayDescription!.trim().isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ChapterSpacing.gutter,
        ChapterSpacing.lg,
        ChapterSpacing.gutter,
        ChapterSpacing.xxxl,
      ),
      children: [
        if (hasDescription)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(ChapterSpacing.lg),
              child: _ExpandableDescription(
                text: book.displayDescription!.trim(),
              ),
            ),
          ),
        if (book.displayGenres.isNotEmpty) ...[
          if (hasDescription) const SizedBox(height: ChapterSpacing.lg),
          Wrap(
            spacing: ChapterSpacing.sm,
            runSpacing: ChapterSpacing.sm,
            children: [
              for (final genre in book.displayGenres) Chip(label: Text(genre)),
            ],
          ),
        ],
        if (hasDescription || book.displayGenres.isNotEmpty)
          const _SectionHeading('Details')
        else
          Padding(
            padding: const EdgeInsets.only(bottom: ChapterSpacing.sm),
            child: Text(
              'Details',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontFamily: ChapterTypography.serif,
              ),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(ChapterSpacing.lg),
            child: Column(
              children: [
                _DetailFactRow(label: 'Author', value: book.displayAuthor),
                if (book.displayNarrator != null)
                  _DetailFactRow(
                    label: 'Narrator',
                    value: book.displayNarrator!,
                  ),
                if (book.displaySeries != null)
                  _DetailFactRow(label: 'Series', value: book.displaySeries!),
                if (chapter?.publisher != null)
                  _DetailFactRow(
                    label: 'Publisher',
                    value: chapter!.publisher!,
                  ),
                if (totalDuration != null)
                  _DetailFactRow(
                    label: 'Length',
                    value: formatClockDuration(totalDuration!),
                  ),
                if (book.displayYear != null)
                  _DetailFactRow(
                    label: 'Published',
                    value: '${book.displayYear}',
                  ),
                if (book.language != null)
                  _DetailFactRow(label: 'Language', value: book.language!),
                if (book.chapters.isNotEmpty)
                  _DetailFactRow(
                    label: 'Chapters',
                    value: '${book.chapters.length} chapters',
                  ),
                _DetailFactRow(
                  label: 'Format',
                  value:
                      '${book.fileExtension.isEmpty ? 'Audio' : book.fileExtension} · ${formatFileSize(book.fileSizeBytes)}',
                ),
                if (book.bitrate != null)
                  _DetailFactRow(
                    label: 'Bitrate',
                    value: '${(book.bitrate! / 1000).round()} kbps',
                  ),
                if (book.sampleRate != null)
                  _DetailFactRow(
                    label: 'Sample Rate',
                    value: '${book.sampleRate} Hz',
                  ),
                _DetailFactRow(label: 'File Name', value: book.fileName),
                _DetailFactRow(label: 'Folder Path', value: book.filePath),
              ],
            ),
          ),
        ),
        const _SectionHeading('Chapter Link'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(ChapterSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      chapter != null
                          ? Icons.cloud_done_rounded
                          : Icons.link_rounded,
                      color: colors.accent,
                    ),
                    const SizedBox(width: ChapterSpacing.sm),
                    Expanded(
                      child: Text(
                        chapter != null
                            ? 'Linked to "${chapter!.title}"'
                            : 'Link to Chapter Book',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: ChapterSpacing.sm),
                if (chapter != null) ...[
                  if (chapter!.readingStatus != null || chapter!.rating != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: ChapterSpacing.sm),
                      child: Text(
                        [
                          if (chapter!.readingStatus != null)
                            chapter!.readingStatus!,
                          if (chapter!.rating != null) '${chapter!.rating}★',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.inkMuted,
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () =>
                            openChapterPickerDialog(context, library, book),
                        icon: const Icon(Icons.swap_horiz_rounded),
                        label: const Text('Change'),
                      ),
                      const SizedBox(width: ChapterSpacing.sm),
                      TextButton(
                        onPressed: () => library.unlinkChapterBook(book.id),
                        child: const Text('Unlink'),
                      ),
                    ],
                  ),
                ] else ...[
                  Text(
                    library.chapterBooks.isEmpty
                        ? 'Connect Chapter in Settings to sync descriptions, series, genres, and audiobook cover art.'
                        : 'Not linked yet. Link this track to a book from your Chapter library.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                  if (library.chapterBooks.isNotEmpty) ...[
                    const SizedBox(height: ChapterSpacing.sm),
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
      ],
    );
  }
}

class _ChaptersTabBody extends StatelessWidget {
  const _ChaptersTabBody({
    required this.book,
    required this.isActiveBook,
    required this.player,
  });

  final Audiobook book;
  final bool isActiveBook;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;

    if (book.chapters.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          ChapterSpacing.gutter,
          ChapterSpacing.xxl,
          ChapterSpacing.gutter,
          ChapterSpacing.xxxl,
        ),
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.format_list_bulleted_rounded,
                size: 40,
                color: colors.inkMuted,
              ),
              const SizedBox(height: ChapterSpacing.sm),
              Text(
                'No chapters available',
                style: theme.textTheme.titleMedium?.copyWith(color: colors.ink),
              ),
              const SizedBox(height: ChapterSpacing.xs),
              Text(
                'This track does not include embedded chapter markers.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkMuted,
                ),
              ),
            ],
          ),
        ],
      );
    }

    final totalDuration =
        book.effectiveDuration ??
        (isActiveBook ? player.duration : null) ??
        Duration.zero;
    final activePos = isActiveBook ? player.position : book.position;
    final currentIdx = book.chapterIndexAt(activePos);
    final completedCount = book.completedChapterCount;

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        ChapterSpacing.gutter,
        ChapterSpacing.lg,
        ChapterSpacing.gutter,
        ChapterSpacing.xxxl,
      ),
      itemCount: book.chapters.length + 1,
      separatorBuilder: (_, idx) =>
          SizedBox(height: idx == 0 ? ChapterSpacing.sm : ChapterSpacing.xs),
      itemBuilder: (context, itemIdx) {
        if (itemIdx == 0) {
          return Row(
            children: [
              Text(
                '${book.chapters.length} chapters',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: colors.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                '$completedCount/${book.chapters.length} completed',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkMuted,
                ),
              ),
            ],
          );
        }

        final idx = itemIdx - 1;
        final ch = book.chapters[idx];
        final (chStart, chEnd) = book.chapterRangeAt(idx, totalDuration);
        final chDur = chEnd > chStart ? chEnd - chStart : Duration.zero;
        final isCompleted = book.isChapterCompleted(idx);
        final isCurrent = !book.isCompleted && idx == currentIdx;
        var areThisAndPreviousFinished = idx > 0;
        if (areThisAndPreviousFinished) {
          for (var i = 0; i <= idx; i++) {
            if (!book.isChapterCompleted(i)) {
              areThisAndPreviousFinished = false;
              break;
            }
          }
        }

        var currentFraction = 0.0;
        var currentRel = Duration.zero;
        if (isCurrent && chDur > Duration.zero) {
          final rawRel = activePos - chStart;
          currentRel = rawRel.isNegative
              ? Duration.zero
              : (rawRel > chDur ? chDur : rawRel);
          currentFraction = (currentRel.inMilliseconds / chDur.inMilliseconds)
              .clamp(0.0, 1.0);
        }

        return Card(
          margin: EdgeInsets.zero,
          color: isCurrent
              ? colors.accentSoft.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.28 : 0.35,
                )
              : null,
          child: ListTile(
            key: ValueKey('book-detail-chapter-$idx'),
            contentPadding: const EdgeInsets.only(left: 16, right: 6),
            leading: Icon(
              isCompleted
                  ? Icons.check_circle_rounded
                  : isCurrent
                  ? Icons.play_circle_filled_rounded
                  : Icons.play_circle_outline_rounded,
              color: isCompleted
                  ? colors.success
                  : isCurrent
                  ? colors.accent
                  : colors.inkMuted,
            ),
            title: Text(
              ch.title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: isCompleted ? colors.inkMuted : colors.ink,
                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            subtitle: isCurrent
                ? Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          chDur > Duration.zero
                              ? '${formatClockDuration(currentRel)} / ${formatClockDuration(chDur)} • ${(currentFraction * 100).round()}%'
                              : 'Current chapter',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.accent,
                          ),
                        ),
                        if (chDur > Duration.zero) ...[
                          const SizedBox(height: 5),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(
                              ChapterRadius.pill,
                            ),
                            child: LinearProgressIndicator(
                              value: currentFraction,
                              minHeight: 4,
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                : isCompleted
                ? Text(
                    'Completed',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  )
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (chDur > Duration.zero)
                  Text(
                    formatChapterDuration(chDur),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                const SizedBox(width: 2),
                StatusMenuButton(
                  menuKey: ValueKey('book-detail-chapter-menu-$idx'),
                  isFinished: isCompleted,
                  isNotStarted:
                      !isCompleted &&
                      (!isCurrent || currentRel == Duration.zero),
                  areThisAndPreviousFinished: areThisAndPreviousFinished,
                  onMarkFinished: () =>
                      player.setChapterStatus(book, idx, finished: true),
                  onMarkThisAndPreviousFinished: idx > 0
                      ? () => player.markChaptersFinishedUpTo(book, idx)
                      : null,
                  onMarkNotStarted: () =>
                      player.setChapterStatus(book, idx, finished: false),
                ),
              ],
            ),
            onTap: () => player.playChapter(book, idx),
          ),
        );
      },
    );
  }
}

class _SeriesEntry {
  const _SeriesEntry({
    required this.title,
    required this.author,
    this.position,
    this.localBook,
    this.chapterBook,
  });

  final String title;
  final String author;
  final double? position;
  final Audiobook? localBook;
  final ChapterBookDetails? chapterBook;
}

class _SeriesTabBody extends StatelessWidget {
  const _SeriesTabBody({
    required this.book,
    required this.library,
    required this.openedFromPlayer,
  });

  final Audiobook book;
  final LibraryController library;
  final bool openedFromPlayer;

  static String? _seriesNameFor(Audiobook b) {
    final matched = b.chapterMatch?.seriesName?.trim();
    if (matched != null && matched.isNotEmpty) return matched;
    final album = b.album?.trim();
    if (album != null &&
        album.isNotEmpty &&
        album.toLowerCase() != b.displayTitle.toLowerCase() &&
        album.toLowerCase() != b.title.toLowerCase()) {
      return album;
    }
    return null;
  }

  static String _formatPos(double pos) {
    final clean = pos == pos.roundToDouble()
        ? pos.toInt().toString()
        : pos.toString();
    return 'Book #$clean';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final seriesName = _seriesNameFor(book);
    final normalizedSeries = seriesName?.toLowerCase();

    final entries = <_SeriesEntry>[];
    if (normalizedSeries != null) {
      final representedWorkIds = <String>{};
      final representedTitles = <String>{};

      for (final local in library.allBooks) {
        final localSeries = _seriesNameFor(local)?.toLowerCase();
        if (localSeries != normalizedSeries) continue;
        entries.add(
          _SeriesEntry(
            title: local.displayTitle,
            author: local.displayAuthor,
            position: local.chapterMatch?.seriesPosition,
            localBook: local,
            chapterBook: local.chapterMatch,
          ),
        );
        final workId = local.chapterMatch?.workId;
        if (workId != null && workId.isNotEmpty) {
          representedWorkIds.add(workId);
        }
        representedTitles.add(local.displayTitle.trim().toLowerCase());
      }

      for (final cb in library.chapterBooks) {
        final cbSeries = cb.seriesName?.trim().toLowerCase();
        if (cbSeries != normalizedSeries) continue;
        if (representedWorkIds.contains(cb.workId)) continue;
        if (representedTitles.contains(cb.title.trim().toLowerCase())) continue;
        entries.add(
          _SeriesEntry(
            title: cb.title,
            author: cb.authorsLabel,
            position: cb.seriesPosition,
            chapterBook: cb,
          ),
        );
      }

      entries.sort((a, b) {
        final aPos = a.position ?? double.maxFinite;
        final bPos = b.position ?? double.maxFinite;
        final posCmp = aPos.compareTo(bPos);
        if (posCmp != 0) return posCmp;
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    }

    if (seriesName == null || entries.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          ChapterSpacing.gutter,
          ChapterSpacing.xxl,
          ChapterSpacing.gutter,
          ChapterSpacing.xxxl,
        ),
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.collections_bookmark_outlined,
                size: 40,
                color: colors.inkMuted,
              ),
              const SizedBox(height: ChapterSpacing.sm),
              Text(
                'Not part of a series',
                style: theme.textTheme.titleMedium?.copyWith(color: colors.ink),
              ),
              const SizedBox(height: ChapterSpacing.xs),
              Text(
                'No series metadata was found for this audiobook.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkMuted,
                ),
              ),
            ],
          ),
        ],
      );
    }

    final localCount = entries.where((e) => e.localBook != null).length;

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        ChapterSpacing.gutter,
        ChapterSpacing.lg,
        ChapterSpacing.gutter,
        ChapterSpacing.xxxl,
      ),
      itemCount: entries.length + 1,
      separatorBuilder: (_, idx) =>
          SizedBox(height: idx == 0 ? ChapterSpacing.sm : ChapterSpacing.xs),
      itemBuilder: (context, itemIdx) {
        if (itemIdx == 0) {
          return Row(
            children: [
              Expanded(
                child: Text(
                  seriesName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: ChapterSpacing.sm),
              Text(
                '$localCount/${entries.length} in Audiobooks',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkMuted,
                ),
              ),
            ],
          );
        }

        final entry = entries[itemIdx - 1];
        final local = entry.localBook;
        final isThisBook = local?.id == book.id;

        final statusLabel = isThisBook
            ? 'This audiobook'
            : local != null
            ? (local.isCompleted
                  ? 'Finished'
                  : local.progress > 0
                  ? '${(local.progress * 100).round()}% listened'
                  : 'Audiobook')
            : [
                'Not in Audiobooks',
                if (entry.chapterBook?.readingStatus != null)
                  entry.chapterBook!.readingStatus!,
              ].join(' · ');

        final metaParts = <String>[
          if (entry.position != null) _formatPos(entry.position!),
          if (entry.author.isNotEmpty) entry.author,
        ];

        Widget leading;
        if (local != null) {
          leading = SizedBox(
            width: 44,
            height: 58,
            child: Center(
              child: BookCover(
                book: local,
                size: 44,
                maxHeight: 58,
                borderRadius: ChapterRadius.cover,
              ),
            ),
          );
        } else {
          final coverUrl = entry.chapterBook?.coverUrl?.trim();
          leading = SizedBox(
            width: 44,
            height: 58,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(ChapterRadius.cover),
              child: (coverUrl != null && coverUrl.isNotEmpty)
                  ? Image.network(
                      coverUrl,
                      width: 44,
                      height: 58,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => ColoredBox(
                        color: colors.surfaceMuted,
                        child: Icon(
                          Icons.menu_book_rounded,
                          color: colors.inkMuted,
                        ),
                      ),
                    )
                  : ColoredBox(
                      color: colors.surfaceMuted,
                      child: Icon(
                        Icons.menu_book_rounded,
                        color: colors.inkMuted,
                      ),
                    ),
            ),
          );
        }

        return Card(
          margin: EdgeInsets.zero,
          color: isThisBook
              ? colors.accentSoft.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.28 : 0.35,
                )
              : null,
          child: ListTile(
            key: ValueKey('book-detail-series-item-${itemIdx - 1}'),
            leading: leading,
            title: Text(
              entry.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontFamily: ChapterTypography.serif,
                color: local != null ? colors.ink : colors.inkMuted,
                fontWeight: isThisBook ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (metaParts.isNotEmpty)
                  Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                Text(
                  statusLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: isThisBook
                        ? colors.accent
                        : local != null
                        ? colors.inkMuted
                        : colors.highlight,
                  ),
                ),
              ],
            ),
            trailing: local != null && !isThisBook
                ? Icon(Icons.chevron_right_rounded, color: colors.inkMuted)
                : null,
            onTap: local != null && !isThisBook
                ? () => BookDetailScreen.open(
                    context,
                    bookId: local.id,
                    openedFromPlayer: openedFromPlayer,
                  )
                : null,
          ),
        );
      },
    );
  }
}
