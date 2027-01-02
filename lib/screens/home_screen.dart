import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_parts.dart';
import '../models/audiobook.dart';
import '../services/listening_stats.dart';
import '../state/library_controller.dart';
import '../state/player_controller.dart';
import '../state/stats_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';
import '../theme/cover_palette.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/book_cover.dart';
import '../widgets/chapter_components.dart';
import '../widgets/insight_charts.dart';
import '../widgets/library_empty_state.dart';
import '../widgets/recordings.dart';
import 'book_detail_screen.dart';
import 'insights_screen.dart';
import 'player_screen.dart';

/// Home tab matching Chapter's editorial Home screen: greeting header,
/// Continue Listening hero card with blurred cover backdrop, Also Listening,
/// Continue Your Series, library listening stats, and the week's listening.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.onOpenSearch,
    this.onOpenSettings,
  });

  final VoidCallback onOpenSearch;

  /// Opens Settings, where Chapter is connected.
  final VoidCallback? onOpenSettings;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<StatsController>().refresh());
    });
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final player = context.watch<PlayerController>();
    final insights = context.watch<StatsController>();
    final now = DateTime.now();
    final textTheme = Theme.of(context).textTheme;

    final userEmail =
        library.chapterSession?.email ?? library.settings.chapterUserEmail;
    final rawName = library.chapterSession?.displayName?.trim();
    final firstName = (rawName != null && rawName.isNotEmpty)
        ? rawName.split(RegExp(r'\s+')).first
        : null;
    final hour = now.hour;
    final greetingBase = hour < 12
        ? 'Good morning'
        : hour < 18
        ? 'Good afternoon'
        : 'Good evening';
    final greeting = firstName != null
        ? '$greetingBase, $firstName'
        : greetingBase;

    final allBooks = library.listBooks;
    // The book in the player, unless it's finished and not playing: a
    // finished book gives way to what's being listened to next.
    final loaded = player.currentBook;
    final activeBook = loaded != null && loaded.isCompleted && !player.isPlaying
        ? null
        : loaded;
    final inProgress =
        allBooks.where((b) => b.isInProgress && b.id != activeBook?.id).toList()
          ..sort(
            (a, b) => (b.lastPlayedAt ?? DateTime(1970)).compareTo(
              a.lastPlayedAt ?? DateTime(1970),
            ),
          );
    final featured =
        activeBook ?? library.mostRecentInProgress ?? allBooks.firstOrNull;
    // With the recording last listened to picked, so Play goes on with it.
    void openFeatured() => BookDetailScreen.open(
      context,
      bookId: featured!.id,
      picked: !library.asksForRecording(featured),
    );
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
            whole:
                audioPartsOf(featured, library.allBooks).length > 1 ||
                    library.recordingsFor(featured).length > 1
                ? progressOfBook(
                    featured,
                    library.allBooks,
                    liveFraction: player.currentBookId == featured.id
                        ? featured.progressAt(
                            player.position,
                            total: player.duration,
                          )
                        : null,
                  )
                : null,
            editions: recordingsUnderWay(featured, library, player),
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
            onTap: openFeatured,
            onSecondary: openFeatured,
            onTogglePlay: () => togglePlayFromList(context, featured),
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
      if (insights.isLoaded && !insights.stats.isEmpty)
        WeekCard(
          key: const Key('week-card'),
          today: DateTime(now.year, now.month, now.day),
          streak: insights.stats.streaks(dayKey(now)).current,
          secondsOn: (day) => insights.stats.secondsOn(dayKey(day)),
          onOpen: () => InsightsScreen.open(context),
        ),
    ];

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => refreshByPull(context, also: insights.refresh),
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
                            onPressed: widget.onOpenSearch,
                          ),
                        ],
                      ),
                      const SizedBox(height: ChapterSpacing.xs),
                      Wrap(
                        spacing: ChapterSpacing.xs,
                        runSpacing: ChapterSpacing.xs,
                        children: [
                          ChapterPill(
                            icon: library.chapterUnreachable
                                ? Icons.cloud_off_outlined
                                : userEmail != null
                                ? Icons.cloud_done_outlined
                                : Icons.headphones_rounded,
                            label: library.chapterUnreachable
                                ? "Can't reach Chapter · listening saved here"
                                : userEmail != null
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
                  child: LibraryEmptyState(
                    library: library,
                    onOpenSettings: widget.onOpenSettings ?? () {},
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
    final library = context.read<LibraryController>();
    BookProgress whole(Audiobook b) => library.progressOf(b);
    final colors = context.chapterColors;
    final textTheme = Theme.of(context).textTheme;

    Widget tile(Audiobook book) => InkWell(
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
              ChapterProgressBar(fraction: whole(book).fraction, height: 3),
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
              style: textTheme.bodySmall?.copyWith(color: colors.inkMuted),
            ),
          ],
        ),
      ),
    );

    // As tall as its tallest book, so no gap is left below the row.
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: ChapterSpacing.lg,
        children: [for (final book in books) tile(book)],
      ),
    );
  }
}
