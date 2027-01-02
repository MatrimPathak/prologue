import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audiobook.dart';
import '../state/library_controller.dart';
import '../state/player_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';
import '../utils/duration_format.dart';
import '../widgets/book_cover.dart';
import '../widgets/chapter_components.dart';
import '../widgets/mini_player_bar.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/recordings.dart';
import 'book_detail_screen.dart';

enum _SearchField { all, title, author, series, narrator }

/// Search tab matching Chapter's Search screen: AppBar + search input + field
/// filter chips + instant library/series matches.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: (_) => const SearchScreen()));

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _text = TextEditingController();
  _SearchField _field = _SearchField.all;
  String _query = '';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final player = context.watch<PlayerController>();
    final all = library.listBooks;

    final matches = _query.trim().isEmpty
        ? const <Audiobook>[]
        : _filterBooks(all, _query.trim().toLowerCase(), _field);

    final seriesNames = {
      for (final b in all)
        if (b.chapterMatch?.seriesName?.isNotEmpty ?? false)
          b.chapterMatch!.seriesName!,
    }.toList()..sort();

    return Scaffold(
      appBar: AppBar(title: const Text('Search')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              ChapterSpacing.gutter,
              0,
              ChapterSpacing.gutter,
              ChapterSpacing.sm,
            ),
            child: TextField(
              controller: _text,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Title, author, series, narrator, or file',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _text.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: ChapterSpacing.gutter,
              ),
              children: [
                for (final field in _SearchField.values)
                  Padding(
                    padding: const EdgeInsets.only(right: ChapterSpacing.sm),
                    child: ChoiceChip(
                      label: Text(_fieldLabel(field)),
                      selected: _field == field,
                      onSelected: (_) => setState(() => _field = field),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: ChapterSpacing.xs),
          Expanded(
            child: PullToRefresh(
              child: _query.trim().isEmpty
                  ? _IdleSearchView(
                      seriesNames: seriesNames,
                      recentBooks: all.take(8).toList(),
                      activeBookId: player.currentBookId,
                      isPlaying: player.isPlaying,
                      onPickQuery: (q) {
                        _text
                          ..text = q
                          ..selection = TextSelection.collapsed(
                            offset: q.length,
                          );
                        setState(() => _query = q);
                      },
                      onOpenBook: (book) =>
                          BookDetailScreen.open(context, bookId: book.id),
                      onTogglePlay: (book) => togglePlayFromList(context, book),
                    )
                  : matches.isEmpty
                  ? const _NoMatches()
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.symmetric(
                        vertical: ChapterSpacing.sm,
                      ),
                      itemCount: matches.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final book = matches[index];
                        return _SearchBookRow(
                          book: book,
                          isPlaying:
                              player.currentBookId == book.id &&
                              player.isPlaying,
                          onTap: () =>
                              BookDetailScreen.open(context, bookId: book.id),
                          onPlay: () => togglePlayFromList(context, book),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: MiniPlayerBar(
        resumeBook: library.mostRecentInProgress,
      ),
    );
  }

  List<Audiobook> _filterBooks(
    List<Audiobook> books,
    String q,
    _SearchField field,
  ) {
    return books.where((b) {
      final title = b.displayTitle.toLowerCase();
      final author = b.displayAuthor.toLowerCase();
      final series = (b.displaySeries ?? '').toLowerCase();
      final narrator = (b.displayNarrator ?? '').toLowerCase();
      final file = b.fileName.toLowerCase();
      return switch (field) {
        _SearchField.all =>
          title.contains(q) ||
              author.contains(q) ||
              series.contains(q) ||
              narrator.contains(q) ||
              file.contains(q),
        _SearchField.title => title.contains(q),
        _SearchField.author => author.contains(q),
        _SearchField.series => series.contains(q),
        _SearchField.narrator => narrator.contains(q),
      };
    }).toList();
  }

  String _fieldLabel(_SearchField field) => switch (field) {
    _SearchField.all => 'All',
    _SearchField.title => 'Title',
    _SearchField.author => 'Author',
    _SearchField.series => 'Series',
    _SearchField.narrator => 'Narrator',
  };
}

class _NoMatches extends StatelessWidget {
  const _NoMatches();

  @override
  Widget build(BuildContext context) => const CustomScrollView(
    physics: AlwaysScrollableScrollPhysics(),
    slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: ChapterEmptyState(
          icon: Icons.search_off_rounded,
          title: 'No matching audiobooks',
          body: 'Try another title, author, series, or switch field filter.',
        ),
      ),
    ],
  );
}

class _IdleSearchView extends StatelessWidget {
  const _IdleSearchView({
    required this.seriesNames,
    required this.recentBooks,
    required this.activeBookId,
    required this.isPlaying,
    required this.onPickQuery,
    required this.onOpenBook,
    required this.onTogglePlay,
  });

  final List<String> seriesNames;
  final List<Audiobook> recentBooks;
  final String? activeBookId;
  final bool isPlaying;
  final ValueChanged<String> onPickQuery;
  final ValueChanged<Audiobook> onOpenBook;
  final ValueChanged<Audiobook> onTogglePlay;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: ChapterSpacing.xl),
      children: [
        if (seriesNames.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(
              ChapterSpacing.gutter,
              ChapterSpacing.md,
              ChapterSpacing.gutter,
              ChapterSpacing.sm,
            ),
            child: ChapterSectionHeader(title: 'Browse series'),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ChapterSpacing.gutter,
            ),
            child: Wrap(
              spacing: ChapterSpacing.sm,
              runSpacing: ChapterSpacing.xs,
              children: [
                for (final series in seriesNames.take(12))
                  ActionChip(
                    label: Text(series),
                    onPressed: () => onPickQuery(series),
                  ),
              ],
            ),
          ),
        ],
        if (recentBooks.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(
              ChapterSpacing.gutter,
              ChapterSpacing.lg,
              ChapterSpacing.gutter,
              ChapterSpacing.xs,
            ),
            child: ChapterSectionHeader(title: 'In your library'),
          ),
          for (final book in recentBooks)
            _SearchBookRow(
              book: book,
              isPlaying: activeBookId == book.id && isPlaying,
              onTap: () => onOpenBook(book),
              onPlay: () => onTogglePlay(book),
            ),
        ],
      ],
    );
  }
}

class _SearchBookRow extends StatelessWidget {
  const _SearchBookRow({
    required this.book,
    required this.isPlaying,
    required this.onTap,
    required this.onPlay,
  });

  final Audiobook book;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.chapterColors;
    final whole = context.read<LibraryController>().progressOf(book);
    final dur = whole.total ?? book.effectiveDuration;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: ChapterSpacing.gutter,
          vertical: ChapterSpacing.md,
        ),
        child: Row(
          children: [
            BookCover(
              book: book,
              size: 52,
              maxHeight: 68,
              borderRadius: ChapterRadius.cover,
            ),
            const SizedBox(width: ChapterSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleLarge?.copyWith(
                      fontFamily: ChapterTypography.serif,
                    ),
                  ),
                  Text(
                    book.displayAuthor,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                  if (book.displaySeries != null)
                    Text(
                      book.displaySeries!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.inkMuted,
                      ),
                    ),
                  if (whole.fraction > 0) ...[
                    const SizedBox(height: ChapterSpacing.xs),
                    ChapterProgressBar(fraction: whole.fraction, height: 3),
                  ],
                  if (dur != null) ...[
                    const SizedBox(height: ChapterSpacing.xs),
                    Text(
                      formatProgressLabel(
                        fraction: whole.fraction,
                        hasStarted: whole.hasStarted,
                        isCompleted: whole.isCompleted,
                        total: dur,
                        remaining: whole.remaining,
                      ),
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.inkMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            IconButton.filledTonal(
              tooltip: isPlaying ? 'Pause' : 'Play',
              onPressed: () => unawaited(Future.sync(onPlay)),
              icon: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
