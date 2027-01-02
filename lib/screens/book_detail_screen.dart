import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/audio_parts.dart';
import '../models/audiobook.dart';
import '../state/library_controller.dart';
import '../state/player_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';
import '../theme/cover_palette.dart';
import '../utils/duration_format.dart';
import '../widgets/book_cover.dart';
import '../widgets/book_heading.dart';
import '../widgets/book_info_sheet.dart';
import '../widgets/chapter_components.dart';
import '../widgets/mini_player_bar.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/recordings.dart';
import '../widgets/status_menu_button.dart';

/// Chapter-aligned book detail page displaying cover-derived theming, a hero
/// cover, editorial typography, an in-place Play/Pause control, About summary,
/// genre chips, Chapter Firestore link controls, and track/edition metadata.
class BookDetailScreen extends StatefulWidget {
  const BookDetailScreen({
    super.key,
    required this.bookId,
    this.openedFromPlayer = false,
    this.picked = false,
  });

  final String bookId;

  /// Opens with [bookId]'s recording already picked, so Play needn't ask.
  final bool picked;
  final bool openedFromPlayer;

  static Future<void> open(
    BuildContext context, {
    required String bookId,
    bool openedFromPlayer = false,
    bool picked = false,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BookDetailScreen(
          bookId: bookId,
          openedFromPlayer: openedFromPlayer,
          picked: picked,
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

  /// The file shown: another one once a different recording is picked.
  late String _bookId = widget.bookId;

  /// Whether the reader picked the recording shown, so Play needn't ask.
  late bool _picked = widget.picked;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateAppBarTitle);
    // A streamed book's chapters, ahead of the others still to be read.
    unawaited(context.read<LibraryController>().readChaptersOf(widget.bookId));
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

  /// Shows the details of one of the book's recordings; plays nothing.
  void _selectRecording(RecordingFiles chosen) {
    final (_, files) = chosen;
    setState(() {
      _picked = true;
      _bookId = representativePart([
        for (final (i, f) in files.indexed) (i + 1, f),
      ]).id;
    });
    unawaited(context.read<LibraryController>().readChaptersOf(_bookId));
    if (_titleOffScreen && _scrollController.hasClients) {
      unawaited(
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  /// Play, for a book with several recordings: the one picked here, else
  /// asks which. Pausing never asks.
  Future<void> _playRecordings(
    PlayerController player,
    Audiobook book,
    List<RecordingFiles> recordings,
  ) async {
    if (player.isPlaying && player.currentBookId == book.id) {
      return player.togglePlayPause();
    }
    var chosen = _picked
        ? recordings
              .where((r) => r.$1.id == book.chapterMatch?.recordingId)
              .firstOrNull
        : null;
    if (chosen == null) {
      chosen = await askForRecording(context, book);
      if (chosen == null || !mounted) return;
    }
    final played = await playRecordingAsking(context, book, chosen);
    if (played && mounted) _selectRecording(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final player = context.watch<PlayerController>();
    var book = library.findById(_bookId);

    if (book == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Audiobook not found.')),
      );
    }

    final recordings = library.recordingsFor(book);
    final hasChoice = recordings.where((r) => r.$2.isNotEmpty).length > 1;
    // The file in the player stands for its recording, and for the book until
    // another recording is picked.
    final current = player.currentBook;
    if (hasChoice &&
        current != null &&
        current.chapterMatch?.workId == book.chapterMatch?.workId &&
        (!_picked ||
            current.chapterMatch?.recordingId ==
                book.chapterMatch?.recordingId)) {
      book = current;
    }

    final shownBook = book;
    final isActiveBook = player.currentBookId == shownBook.id;
    final isPlaying = isActiveBook && player.isPlaying;
    final totalDuration = shownBook.effectiveDuration;
    final remaining = shownBook.remainingWith(
      positionOverride: isActiveBook ? player.position : null,
      totalDurationOverride: isActiveBook ? player.duration : null,
    );
    final progress = isActiveBook
        ? shownBook.progressAt(player.position, total: player.duration)
        : shownBook.progress;
    final chapter = shownBook.chapterMatch;

    final ownStarted =
        shownBook.hasStarted ||
        (isActiveBook && player.position > const Duration(seconds: 1));
    // A book split across several audio files, or with several recordings,
    // shows the whole book's progress, with this file's live position folded
    // in while it plays.
    final whole =
        recordings.isNotEmpty ||
            audioPartsOf(shownBook, library.allBooks).length > 1
        ? progressOfBook(
            shownBook,
            library.allBooks,
            liveFraction: isActiveBook ? progress : null,
          )
        : null;
    // The recording picked shows its own progress beside its Play button.
    final own = _picked && hasChoice
        ? progressAcrossParts(
            shownBook,
            library.allBooks,
            liveFraction: isActiveBook ? progress : null,
          )
        : null;
    final hasStarted = ownStarted || (whole?.hasStarted ?? false);
    final isFinished = whole?.isCompleted ?? shownBook.isCompleted;
    final shown = own ?? whole;
    final shownProgress = shown?.fraction ?? progress;
    final shownTotal = shown != null ? shown.total : totalDuration;
    final shownRemaining = shown != null ? shown.remaining : remaining;
    final shownFinished = own?.isCompleted ?? isFinished;
    final shownStarted = own?.hasStarted ?? hasStarted;
    final progressLabel = shownFinished
        ? 'Finished'
        : !shownStarted
        ? 'Not started${shownTotal != null ? ' · ${formatHumanDuration(shownTotal)}' : ''}'
        : '${(shownProgress * 100).round()}% completed'
              '${shownRemaining != null && shownRemaining > Duration.zero ? ' · ${formatHumanDuration(shownRemaining)} left' : ''}';

    final dates = library.datesOf(shownBook);
    // Of the recording open here, all its files together.
    final length = progressAcrossParts(shownBook, library.allBooks).total;
    final summaryParts = <String>[
      ?shownBook.displaySeries,
      if (hasChoice) ?chapter?.publisher,
      if (length != null) formatHumanDuration(length),
      if (shownBook.displayYear != null) '${shownBook.displayYear}',
    ];

    return CoverThemed(
      coverUrl: shownBook.displayCoverUrl,
      coverFilePath: shownBook.coverPath,
      child: Builder(
        builder: (themedContext) {
          final theme = Theme.of(themedContext);
          final colors = themedContext.chapterColors;
          return Scaffold(
            appBar: AppBar(
              title: _titleOffScreen
                  ? Text(
                      shownBook.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontFamily: ChapterTypography.serif,
                      ),
                    )
                  : null,
              actions: [
                StatusMenuButton(
                  menuKey: const Key('book-detail-menu'),
                  isFinished: isFinished,
                  isNotStarted: !hasStarted,
                  onMarkFinished: () => player.markWholeBookFinished(shownBook),
                  onMarkNotStarted: () =>
                      player.markWholeBookNotStarted(shownBook),
                ),
                const SizedBox(width: ChapterSpacing.sm),
              ],
            ),
            body: DefaultTabController(
              length: 3,
              child: PullToRefresh(
                depth: 2,
                canPull: () => _scrollController.offset <= 0,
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
                              child: EnlargingCover(
                                book: shownBook,
                                cover: BookCover(
                                  key: const Key('book-detail-cover'),
                                  book: shownBook,
                                  size: shownBook.defaultCoverAspectRatio >= 0.9
                                      ? 216
                                      : 176,
                                  maxWidth: 216,
                                  maxHeight: 264,
                                  borderRadius: ChapterRadius.cover,
                                ),
                              ),
                            ),
                            const SizedBox(height: ChapterSpacing.lg),
                            Semantics(
                              header: true,
                              child: Text(
                                key: _titleKey,
                                shownBook.displayTitle,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.headlineLarge?.copyWith(
                                  fontFamily: ChapterTypography.serif,
                                ),
                              ),
                            ),
                            if (shownBook.displaySubtitle case final subtitle?
                                when subtitle.isNotEmpty)
                              SubtitleLine(
                                key: const Key('book-detail-subtitle'),
                                subtitle,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontStyle: FontStyle.italic,
                                  fontWeight: FontWeight.w400,
                                  color: colors.inkMuted,
                                ),
                              ),
                            const SizedBox(height: ChapterSpacing.xs),
                            Text.rich(
                              key: const Key('book-detail-people'),
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: shownBook.displayAuthor,
                                    style: TextStyle(
                                      color: colors.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (shownBook.displayNarrator != null)
                                    TextSpan(
                                      text:
                                          ' · read by ${shownBook.displayNarrator}',
                                    ),
                                ],
                              ),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyLarge,
                            ),
                            if (summaryParts.isNotEmpty) ...[
                              const SizedBox(height: ChapterSpacing.xs),
                              Text(
                                key: const Key('book-detail-facts'),
                                summaryParts.join(' · '),
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.inkMuted,
                                ),
                              ),
                            ],
                            const SizedBox(height: ChapterSpacing.lg),
                            ChapterCard(
                              padding: const EdgeInsets.all(ChapterSpacing.md),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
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
                                        if (shownStarted) ...[
                                          const SizedBox(height: 8),
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              ChapterRadius.pill,
                                            ),
                                            child: LinearProgressIndicator(
                                              value: shownFinished
                                                  ? 1.0
                                                  : shownProgress,
                                              minHeight: 7,
                                            ),
                                          ),
                                        ],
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
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            ChapterRadius.lg,
                                          ),
                                        ),
                                      ),
                                      iconSize: 26,
                                      onPressed: () => hasChoice
                                          ? _playRecordings(
                                              player,
                                              shownBook,
                                              recordings,
                                            )
                                          : _togglePlayForBook(
                                              player,
                                              shownBook,
                                            ),
                                      icon: Icon(
                                        isPlaying
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (recordings.length > 1)
                              Column(
                                key: const Key('book-detail-recordings'),
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const _SectionHeading('Recordings'),
                                  RecordingCovers(
                                    book: shownBook,
                                    keyPrefix: 'recording',
                                    selectedId: chapter?.recordingId,
                                    onTap: _selectRecording,
                                  ),
                                ],
                              ),
                            _BookActions(book: shownBook, library: library),
                          ],
                        ),
                      ),
                    ),
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _TabBarHeaderDelegate(
                        backgroundColor: theme.scaffoldBackgroundColor,
                        tabBar: TabBar(
                          padding: const EdgeInsets.fromLTRB(
                            ChapterSpacing.gutter,
                            0,
                            ChapterSpacing.gutter,
                            ChapterSpacing.sm,
                          ),
                          labelPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                          ),
                          tabs: const [
                            Tab(
                              key: Key('book-detail-tab-about'),
                              text: 'About',
                            ),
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
                        book: shownBook,
                        library: library,
                        totalDuration: length,
                        chapter: chapter,
                        readDates:
                            hasStarted ||
                                dates.started != null ||
                                dates.finished != null
                            ? _ReadDatesRow(
                                key: const Key('book-detail-dates'),
                                dates: dates,
                                isFinished:
                                    isFinished || dates.finished != null,
                                onChanged: (dates) =>
                                    library.setDates(shownBook, dates),
                                onFinish: (dates) async {
                                  await player.markWholeBookFinished(shownBook);
                                  await library.setDates(shownBook, dates);
                                },
                                onDelete: () => player.deleteRead(shownBook),
                              )
                            : null,
                      ),
                      _ChaptersTabBody(
                        book: shownBook,
                        library: library,
                        player: player,
                      ),
                      _SeriesTabBody(
                        book: shownBook,
                        library: library,
                        openedFromPlayer: widget.openedFromPlayer,
                      ),
                    ],
                  ),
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

/// Under Play: save a streamed book on the phone, and open it in Chapter.
/// Beside each other, or one above the other with very large letters.
class _BookActions extends StatelessWidget {
  const _BookActions({required this.book, required this.library});

  final Audiobook book;
  final LibraryController library;

  Future<void> _confirmRemove(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Remove the download?'),
        content: Text(
          'This frees ${formatFileSize(book.fileSizeBytes)} on this phone. '
          'Your place stays, and the book still plays with a connection.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('drive-remove-download'),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure == true) await library.removeDownload(book.id);
  }

  Widget _offline(BuildContext context) {
    if (book.isDownloaded) {
      return _ActionButton(
        key: const Key('drive-downloaded'),
        icon: const Icon(Icons.download_done_rounded, size: 18),
        label: 'Downloaded',
        onPressed: () => _confirmRemove(context),
      );
    }
    if (library.isDownloading(book.id)) {
      final done = library.downloadProgress(book.id);
      return _ActionButton(
        key: const Key('drive-cancel-download'),
        icon: SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(value: done, strokeWidth: 2),
        ),
        label: done == null ? 'Cancel' : 'Cancel · ${(done * 100).floor()}%',
        onPressed: () => library.cancelDownload(book.id),
      );
    }
    return _ActionButton(
      key: const Key('drive-download'),
      icon: const Icon(Icons.download_rounded, size: 18),
      label: 'Download',
      onPressed: () => library.downloadBook(book.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chapter = book.chapterMatch;
    final buttons = [
      if (book.isDrive) _offline(context),
      if (chapter != null && library.hasChapterApp)
        _ActionButton(
          key: const Key('open-in-chapter'),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: 'Open in Chapter',
          onPressed: () => openBookInChapter(context, chapter.workId),
        ),
    ];
    if (buttons.isEmpty) return const SizedBox.shrink();
    final error =
        book.isDrive && !book.isDownloaded && !library.isDownloading(book.id)
        ? library.downloadErrorFor(book.id)
        : null;
    final letters = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Padding(
      padding: const EdgeInsets.only(top: ChapterSpacing.md),
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: ChapterSpacing.sm,
          children: [
            if (box.maxWidth / letters >= 300)
              Row(
                spacing: ChapterSpacing.sm,
                children: [for (final b in buttons) Expanded(child: b)],
              )
            else
              ...buttons,
            if (error != null)
              Text(
                error,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }
}

/// An outlined button whose words shrink rather than wrap in half a line.
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
  });

  final Widget icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: ChapterSpacing.sm),
    ),
    onPressed: onPressed,
    icon: icon,
    label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
  );
}

/// The latest read in one line, as in Chapter: when it was started and
/// finished (tap either to set, change or remove it), and a button that
/// deletes the read.
class _ReadDatesRow extends StatelessWidget {
  const _ReadDatesRow({
    super.key,
    required this.dates,
    required this.isFinished,
    required this.onChanged,
    required this.onFinish,
    required this.onDelete,
  });

  final ReadDates dates;
  final bool isFinished;
  final ValueChanged<ReadDates> onChanged;

  /// Given a finish date while unfinished: that finishes the book.
  final ValueChanged<ReadDates> onFinish;
  final VoidCallback onDelete;

  Future<void> _confirmDelete(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Delete this read?'),
        content: const Text(
          'Its dates, your place and the finished chapters are cleared, here '
          'and in Chapter. If the book has no other finished read, it goes '
          'back to not started. Your listening time stays.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Delete this read'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    onDelete();
    messenger.showSnackBar(const SnackBar(content: Text('Read deleted')));
  }

  /// Asks for a new date, and answers `(null,)` to remove it or null when
  /// nothing changes.
  Future<(DateTime?,)?> _ask(
    BuildContext context, {
    required String title,
    required DateTime? current,
    required DateTime last,
  }) async {
    if (current != null) {
      final remove = await showModalBottomSheet<bool>(
        context: context,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: Text(title, style: Theme.of(sheet).textTheme.titleLarge),
              ),
              ListTile(
                leading: const Icon(Icons.calendar_month_outlined),
                title: const Text('Choose a date'),
                onTap: () => Navigator.of(sheet).pop(false),
              ),
              ListTile(
                leading: const Icon(Icons.event_busy_outlined),
                title: const Text('Remove the date'),
                onTap: () => Navigator.of(sheet).pop(true),
              ),
              const SizedBox(height: ChapterSpacing.sm),
            ],
          ),
        ),
      );
      if (remove == null || !context.mounted) return null;
      if (remove) return (null,);
    }
    final shown = current?.toLocal();
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: last,
      initialDate: shown != null && !shown.isAfter(last) ? shown : last,
    );
    if (picked == null) return null;
    // Midday, so the date stays the same in nearby time zones; never later
    // than now.
    final midday = DateTime(picked.year, picked.month, picked.day, 12);
    final now = DateTime.now();
    return (midday.isAfter(now) ? now : midday,);
  }

  Future<void> _changeStart(BuildContext context) async {
    final answer = await _ask(
      context,
      title: 'When did you start it?',
      current: dates.started,
      last: dates.finished?.toLocal() ?? DateTime.now(),
    );
    if (answer != null) {
      onChanged((started: answer.$1, finished: dates.finished));
    }
  }

  Future<void> _changeFinish(BuildContext context) async {
    final answer = await _ask(
      context,
      title: 'When did you finish it?',
      current: dates.finished,
      last: DateTime.now(),
    );
    if (answer == null) return;
    final set = (started: dates.started, finished: answer.$1);
    isFinished ? onChanged(set) : onFinish(set);
  }

  /// "Mar 3 → Mar 19, 2025" (the year once when both have the same), and the
  /// same to be read aloud. As on Chapter's book page.
  (String, String) get _text {
    final started = dates.started?.toLocal();
    final finished = isFinished ? dates.finished?.toLocal() : null;
    (String, String) only(String text) => (text, text);
    if (finished != null && started == null) {
      return only('Finished ${formatDate(finished)}');
    }
    if (finished != null && DateUtils.isSameDay(started, finished)) {
      return only(formatDate(finished));
    }
    if (isFinished && started == null) return only('Dates not set');
    final start = started == null
        ? 'Start not set'
        : started.year == finished?.year
        ? DateFormat.MMMd().format(started)
        : formatDate(started);
    final end = !isFinished
        ? 'now'
        : finished == null
        ? 'finish not set'
        : formatDate(finished);
    return ('$start → $end', '$start to $end');
  }

  Future<void> _open(BuildContext context) async {
    final error = Theme.of(context).colorScheme.error;
    String day(DateTime? at) => at == null ? 'Not set' : formatDate(at);
    final run = await showModalBottomSheet<Future<void> Function(BuildContext)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Reading dates',
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
              ),
              ListTile(
                key: const Key('book-detail-started'),
                leading: const Icon(Icons.today_outlined),
                title: const Text('Started'),
                subtitle: Text(day(dates.started)),
                trailing: const Icon(Icons.edit_outlined, size: 20),
                onTap: () => Navigator.of(sheet).pop(_changeStart),
              ),
              ListTile(
                key: const Key('book-detail-finished'),
                leading: const Icon(Icons.event_available_outlined),
                title: const Text('Finished'),
                subtitle: Text(
                  isFinished ? day(dates.finished) : 'Not finished',
                ),
                trailing: const Icon(Icons.edit_outlined, size: 20),
                onTap: () => Navigator.of(sheet).pop(_changeFinish),
              ),
              const Divider(indent: 16, endIndent: 16),
              ListTile(
                key: const Key('book-detail-delete-read'),
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('Delete this read'),
                iconColor: error,
                textColor: error,
                onTap: () => Navigator.of(sheet).pop(_confirmDelete),
              ),
              const SizedBox(height: ChapterSpacing.sm),
            ],
          ),
        ),
      ),
    );
    if (run != null && context.mounted) await run(context);
  }

  @override
  Widget build(BuildContext context) {
    final (text, spoken) = _text;
    return ChapterCard(
      onTap: () => _open(context),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              semanticsLabel: spoken,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            color: context.chapterColors.inkMuted,
          ),
        ],
      ),
    );
  }
}

/// Every recording of the book, each with who reads it, its length and how
/// far it was listened to. Tapping one plays it.
/// Opens [workId]'s page in Chapter, and says so when it can't.
Future<void> openBookInChapter(BuildContext context, String workId) async {
  final messenger = ScaffoldMessenger.of(context);
  final opened = await context.read<LibraryController>().openInChapter(workId);
  if (opened) return;
  messenger.showSnackBar(
    const SnackBar(
      content: Text(
        "Couldn't open this book in Chapter. Update Chapter and try again.",
      ),
    ),
  );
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
  double get minExtent => 44;

  @override
  double get maxExtent => 44;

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
    required this.readDates,
  });

  final Audiobook book;
  final LibraryController library;
  final Duration? totalDuration;
  final ChapterBookDetails? chapter;

  /// When it was listened to; null while it hasn't been started.
  final Widget? readDates;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final hasDescription =
        book.displayDescription != null &&
        book.displayDescription!.trim().isNotEmpty;
    final audioParts = audioPartsOf(book, library.allBooks);

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ChapterSpacing.gutter,
        ChapterSpacing.lg,
        ChapterSpacing.gutter,
        ChapterSpacing.xxxl,
      ),
      children: [
        if (hasDescription)
          ChapterCard(
            child: _ExpandableDescription(
              text: book.displayDescription!.trim(),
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
        ChapterCard(
          child: Column(
            children: [
              _DetailFactRow(label: 'Author', value: book.displayAuthor),
              if (book.displayNarrator != null)
                _DetailFactRow(label: 'Narrator', value: book.displayNarrator!),
              if (book.displaySeries != null)
                _DetailFactRow(label: 'Series', value: book.displaySeries!),
              if (chapter?.partOfTitle != null)
                _DetailFactRow(
                  label: 'Part of',
                  value: chapter!.partNumber == null
                      ? chapter!.partOfTitle!
                      : '${chapter!.partOfTitle} · Part ${chapter!.partNumber}',
                ),
              if (chapter?.partTitles.isNotEmpty ?? false)
                _DetailFactRow(
                  label: 'Also in parts',
                  value: chapter!.partTitles.join(', '),
                ),
              if (chapter?.containedTitles.isNotEmpty ?? false)
                _DetailFactRow(
                  label: 'Contains',
                  value: chapter!.containedTitles.join(', '),
                ),
              if (chapter?.collectedInTitles.isNotEmpty ?? false)
                _DetailFactRow(
                  label: 'Also in',
                  value: chapter!.collectedInTitles.join(', '),
                ),
              if (chapter?.publisher != null)
                _DetailFactRow(label: 'Publisher', value: chapter!.publisher!),
              if (totalDuration != null)
                _DetailFactRow(
                  label: 'Length',
                  value: formatClockDuration(totalDuration!),
                ),
              if (audioParts.length > 1)
                _DetailFactRow(
                  label: 'Parts',
                  value:
                      'Part ${audioParts.firstWhere((p) => p.$2.id == book.id).$1} of ${audioParts.length}'
                      '${totalDuration != null ? ' · ${formatClockDuration(totalDuration!)} in all' : ''}',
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
              if (book.isDrive && !book.isDownloaded)
                const _DetailFactRow(label: 'Format', value: 'Streamed')
              else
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
              if (!book.isDrive) ...[
                _DetailFactRow(label: 'File Name', value: book.fileName),
                _DetailFactRow(label: 'Folder Path', value: book.filePath),
              ],
            ],
          ),
        ),
        if (readDates != null) ...[
          const _SectionHeading('Reading dates'),
          readDates!,
        ],
        // A streamed book's link is set in Chapter's admin site, and its
        // buttons are at the top of the page.
        if (!book.isDrive) ...[
          const _SectionHeading('Chapter Link'),
          ChapterCard(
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
                  if (chapter!.statusLabel != null || chapter!.rating != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: ChapterSpacing.sm),
                      child: Text(
                        [
                          ?chapter!.statusLabel,
                          if (chapter!.rating != null) '${chapter!.rating}★',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.inkMuted,
                        ),
                      ),
                    ),
                  Wrap(
                    spacing: ChapterSpacing.sm,
                    runSpacing: ChapterSpacing.xs,
                    children: [
                      if (library.hasChapterApp)
                        FilledButton.tonalIcon(
                          onPressed: () =>
                              openBookInChapter(context, chapter!.workId),
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: const Text('Open in Chapter'),
                        ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            openChapterPickerDialog(context, library, book),
                        icon: const Icon(Icons.swap_horiz_rounded),
                        label: const Text('Change'),
                      ),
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
        ],
      ],
    );
  }
}

class _ChaptersTabBody extends StatefulWidget {
  const _ChaptersTabBody({
    required this.book,
    required this.library,
    required this.player,
  });

  final Audiobook book;
  final LibraryController library;
  final PlayerController player;

  @override
  State<_ChaptersTabBody> createState() => _ChaptersTabBodyState();
}

class _ChaptersTabBodyState extends State<_ChaptersTabBody> {
  Audiobook get book => widget.book;
  LibraryController get library => widget.library;
  PlayerController get player => widget.player;

  /// The parts whose chapters are showing: at first the one playing, else
  /// the file this screen was opened for.
  Set<String>? _open;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final parts = audioPartsOf(book, library.allBooks);
    final open = _open ??= {
      parts.any((e) => e.$2.id == player.currentBookId)
          ? player.currentBookId!
          : book.id,
    };

    if (parts.length > 1) {
      final lengths = partLengths([for (final (_, p) in parts) p]);
      // One book in several files (Binding 13 Part 1 and Part 2): every
      // part, with its chapters, this one included.
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          ChapterSpacing.gutter,
          ChapterSpacing.lg,
          ChapterSpacing.gutter,
          ChapterSpacing.xxxl,
        ),
        children: [
          Text(
            '${parts.length} audiobook parts',
            key: const ValueKey('book-detail-audio-parts'),
            style: theme.textTheme.titleSmall?.copyWith(
              color: colors.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final (i, (number, part)) in parts.indexed) ...[
            const SizedBox(height: ChapterSpacing.lg),
            _partHeader(
              context,
              number,
              part,
              length: lengths[i],
              expanded: open.contains(part.id),
            ),
            if (!open.contains(part.id))
              const SizedBox.shrink()
            else if (part.chapters.isEmpty)
              ChapterCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  key: ValueKey('book-detail-part-play-${part.id}'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  leading: Icon(
                    part.isCompleted
                        ? Icons.check_circle_rounded
                        : Icons.play_circle_outline_rounded,
                    color: part.isCompleted ? colors.success : colors.inkMuted,
                  ),
                  title: Text(
                    'No chapter markers',
                    style: theme.textTheme.titleSmall,
                  ),
                  subtitle: Text(
                    'Plays from where you left off',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                  onTap: () => player.openAndPlay(part),
                ),
              )
            else
              for (var idx = 0; idx < part.chapters.length; idx++) ...[
                SizedBox(
                  height: idx == 0 ? ChapterSpacing.sm : ChapterSpacing.xs,
                ),
                _chapterTile(context, part, idx, keyPrefix: part.id),
              ],
          ],
        ],
      );
    }

    if (book.chapters.isEmpty && library.chaptersPending(book.id)) {
      return const Padding(
        padding: EdgeInsets.all(ChapterSpacing.xxl),
        child: Column(
          key: Key('book-detail-chapters-reading'),
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: ChapterSpacing.md),
            Text('Getting chapters…'),
          ],
        ),
      );
    }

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
        return _chapterTile(context, book, itemIdx - 1);
      },
    );
  }

  /// "Part 2", its length and how many of its chapters are done.
  Widget _partHeader(
    BuildContext context,
    int number,
    Audiobook part, {
    required Duration? length,
    required bool expanded,
  }) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final isThis = part.id == book.id;
    final facts = [
      if (length != null) formatHumanDuration(length),
      if (part.chapters.isNotEmpty)
        '${part.completedChapterCount}/${part.chapters.length} completed'
      else if (part.isCompleted)
        'Finished',
    ];
    // Tap to show or hide this part's chapters.
    return InkWell(
      key: ValueKey('book-detail-part-$number'),
      borderRadius: BorderRadius.circular(ChapterRadius.sm),
      onTap: () => setState(() {
        if (!_open!.remove(part.id)) _open!.add(part.id);
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: ChapterSpacing.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              'Part $number',
              style: theme.textTheme.titleMedium?.copyWith(
                fontFamily: ChapterTypography.serif,
                color: isThis ? colors.accent : colors.ink,
              ),
            ),
            if (isThis) ...[
              const SizedBox(width: ChapterSpacing.sm),
              const ChapterPill(
                label: 'This file',
                tone: ChapterPillTone.accent,
              ),
            ],
            const SizedBox(width: ChapterSpacing.sm),
            Expanded(
              child: Text(
                facts.join(' · '),
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkMuted,
                ),
              ),
            ),
            const SizedBox(width: ChapterSpacing.xs),
            AnimatedRotation(
              turns: expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              child: Icon(
                Icons.expand_more_rounded,
                semanticLabel: expanded ? 'Hide chapters' : 'Show chapters',
                color: colors.inkMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chapterTile(
    BuildContext context,
    Audiobook book,
    int idx, {
    String keyPrefix = '',
  }) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final isActiveBook = player.currentBookId == book.id;
    final totalDuration =
        book.effectiveDuration ??
        (isActiveBook ? player.duration : null) ??
        Duration.zero;
    final activePos = isActiveBook ? player.position : book.position;
    final currentIdx = book.chapterIndexAt(activePos);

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

    final heard = chDur > Duration.zero
        ? book.chapterPlaceAt(idx, activePos, total: totalDuration)
        : Duration.zero;

    return ChapterCard(
      padding: EdgeInsets.zero,
      borderColor: isCurrent ? colors.accent.withValues(alpha: 0.45) : null,
      color: isCurrent
          ? colors.accentSoft.withValues(
              alpha: theme.brightness == Brightness.dark ? 0.28 : 0.35,
            )
          : null,
      child: ListTile(
        key: ValueKey(
          keyPrefix.isEmpty
              ? 'book-detail-chapter-$idx'
              : 'book-detail-chapter-$keyPrefix-$idx',
        ),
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
        subtitle: isCurrent && chDur == Duration.zero
            ? Text(
                'Current chapter',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.accent,
                ),
              )
            : isCurrent || (!isCompleted && heard > Duration.zero)
            ? ChapterPlaceProgress(
                heard: heard,
                length: chDur,
                color: isCurrent ? colors.accent : null,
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
              menuKey: ValueKey(
                keyPrefix.isEmpty
                    ? 'book-detail-chapter-menu-$idx'
                    : 'book-detail-chapter-menu-$keyPrefix-$idx',
              ),
              isFinished: isCompleted,
              isNotStarted: !isCompleted && heard == Duration.zero,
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
  }
}

/// Where a book in the series stands, as Chapter's series page shows it.
enum _SeriesState { read, reading, inLibrary, notInLibrary }

/// One book of the series. A book split into several audiobook files
/// (Binding 13 Part 1 and Part 2) is one entry with several [audioParts]; a
/// book published in parts (A Storm of Swords) is one entry whose
/// [publishedParts] counts them.
class _SeriesEntry {
  _SeriesEntry({
    required this.title,
    required this.author,
    this.position,
    this.chapterBook,
  });

  String title;
  String author;
  double? position;

  /// Chapter's record of the whole book, when Prologue has it.
  ChapterBookDetails? chapterBook;

  /// The audiobook files of this book, in part order.
  final List<(int, Audiobook)> _audio = [];

  /// The parts Chapter's catalogue says this book was published in.
  final Set<String> publishedParts = {};

  List<Audiobook> get audioParts => [for (final (_, b) in _audio) b];
  Audiobook? get localBook => _audio.isEmpty ? null : _audio.first.$2;

  void addAudio(Audiobook book, int? part) {
    if (_audio.any((e) => e.$2.id == book.id)) return;
    _audio.add((part ?? _audio.length + 1, book));
    _audio.sort((a, b) => a.$1.compareTo(b.$1));
  }

  bool contains(String bookId) => _audio.any((e) => e.$2.id == bookId);

  String? get _chapterStatus => chapterBook?.readingStatus?.toLowerCase();

  bool get isFinished =>
      (_audio.isNotEmpty && _audio.every((e) => e.$2.isCompleted)) ||
      _chapterStatus == 'read';

  bool get hasStarted =>
      _audio.any((e) => e.$2.hasStarted) || _chapterStatus == 'reading';

  _SeriesState get state => isFinished
      ? _SeriesState.read
      : hasStarted
      ? _SeriesState.reading
      : _audio.isNotEmpty
      ? _SeriesState.inLibrary
      : _SeriesState.notInLibrary;

  /// Of a book with several recordings: the one that is furthest.
  double? bookProgress;

  /// How far through the audiobook, across all its parts.
  double get progress {
    if (bookProgress case final progress?) return progress;
    if (_audio.isEmpty) return 0;
    var total = 0;
    var heard = 0.0;
    for (final (_, b) in _audio) {
      final ms = b.effectiveDuration?.inMilliseconds ?? 0;
      if (ms <= 0) {
        return _audio.fold<double>(0, (s, e) => s + e.$2.progress) /
            _audio.length;
      }
      total += ms;
      heard += ms * b.progress;
    }
    return total == 0 ? 0 : (heard / total).clamp(0.0, 1.0);
  }

  /// The part to open: the one being listened to, else the first unfinished.
  Audiobook? get nextPart {
    if (_audio.isEmpty || _audio.every((e) => e.$2.isCompleted)) {
      return localBook;
    }
    return representativePart([
      for (final (i, (_, b)) in _audio.indexed) (i + 1, b),
    ]);
  }

  int? get year => chapterBook?.firstPublishedYear ?? localBook?.displayYear;
  double? get rating => chapterBook?.rating ?? localBook?.displayRating;
  String? get description {
    final raw = chapterBook?.description ?? localBook?.displayDescription;
    if (raw == null || raw.trim().isEmpty) return null;
    return raw.trim();
  }

  String? get coverUrl => chapterBook?.coverUrl;

  Duration? get duration {
    if (_audio.isNotEmpty) {
      var sum = Duration.zero;
      for (final d in partLengths([for (final (_, b) in _audio) b])) {
        if (d == null || d <= Duration.zero) return null;
        sum += d;
      }
      return sum;
    }
    final sec = chapterBook?.audioDurationSec;
    if (sec != null && sec > 0) return Duration(seconds: sec);
    return null;
  }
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

  static String _formatPos(double pos) =>
      pos == pos.roundToDouble() ? pos.toInt().toString() : pos.toString();

  static String _titleKey(String title) =>
      splitAudioPart(title).$1.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// The series' books in reading order, with split audiobooks and books
  /// published in parts each folded into one entry.
  static List<_SeriesEntry> entriesFor(
    String seriesName,
    LibraryController library,
  ) {
    final normalized = seriesName.toLowerCase();
    final entries = <_SeriesEntry>[];
    final byWork = <String, _SeriesEntry>{};
    final byTitle = <String, _SeriesEntry>{};

    _SeriesEntry entryFor({
      required String? workKey,
      required String title,
      required String author,
      double? position,
      ChapterBookDetails? whole,
    }) {
      final titleKey = _titleKey(title);
      var entry =
          (workKey == null ? null : byWork[workKey]) ?? byTitle[titleKey];
      if (entry == null) {
        entry = _SeriesEntry(
          title: splitAudioPart(title).$1,
          author: author,
          position: position,
          chapterBook: whole,
        );
        entries.add(entry);
      } else {
        entry.position ??= position;
        if (whole != null && entry.chapterBook == null) {
          entry.chapterBook = whole;
          entry.title = whole.title;
        }
      }
      if (workKey != null) byWork[workKey] = entry;
      byTitle[titleKey] = entry;
      return entry;
    }

    final chapterById = {for (final c in library.chapterBooks) c.workId: c};

    for (final local in withOneRecording(library.allBooks)) {
      if (_seriesNameFor(local)?.toLowerCase() != normalized) continue;
      final match = local.chapterMatch;
      final partOf = match?.partOfId;
      final whole = partOf != null ? chapterById[partOf] : match;
      final (base, filePart) = splitAudioPart(local.displayTitle);
      final entry = entryFor(
        workKey: partOf ?? match?.workId,
        title:
            whole?.title ??
            (partOf != null ? match?.partOfTitle : null) ??
            base,
        author: local.displayAuthor,
        position: whole?.seriesPosition ?? match?.seriesPosition,
        whole: whole,
      );
      entry.addAudio(
        local,
        match?.partNumber ?? filePart ?? splitAudioPart(local.title).$2,
      );
      if (match?.recordingId != null) {
        entry.bookProgress = library.progressOf(local).fraction;
      }
      if (partOf != null && match != null) {
        entry.publishedParts.add(match.workId);
      }
    }

    for (final cb in library.chapterBooks) {
      final partOf = cb.partOfId;
      final whole = partOf != null ? chapterById[partOf] : cb;
      final series = (whole ?? cb).seriesName?.trim().toLowerCase();
      if (series != normalized) continue;
      final entry = entryFor(
        workKey: partOf ?? cb.workId,
        title: whole?.title ?? cb.partOfTitle ?? cb.title,
        author: cb.authorsLabel,
        position: (whole ?? cb).seriesPosition,
        whole: whole,
      );
      if (partOf != null) entry.publishedParts.add(cb.workId);
    }

    entries.sort((a, b) {
      final aPos = a.position ?? double.maxFinite;
      final bPos = b.position ?? double.maxFinite;
      final posCmp = aPos.compareTo(bPos);
      if (posCmp != 0) return posCmp;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final seriesName = _seriesNameFor(book);
    final entries = seriesName == null
        ? const <_SeriesEntry>[]
        : entriesFor(seriesName, library);

    if (seriesName == null || entries.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          ChapterSpacing.gutter,
          ChapterSpacing.xxl,
          ChapterSpacing.gutter,
          ChapterSpacing.xxxl,
        ),
        children: const [
          ChapterEmptyState(
            icon: Icons.collections_bookmark_outlined,
            title: 'Not part of a series',
            body: 'No series metadata was found for this audiobook.',
          ),
        ],
      );
    }

    final tally = <String, int>{};
    for (final e in entries) {
      if (e.author.isNotEmpty && e.author != 'Unknown Author') {
        tally[e.author] = (tally[e.author] ?? 0) + 1;
      }
    }
    final author =
        (tally.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
            .firstOrNull
            ?.key;

    final years = [
      for (final e in entries)
        if (e.year != null && e.year! > 0) e.year!,
    ]..sort();
    final yearSpan = years.isEmpty
        ? null
        : years.first != years.last
        ? '${years.first}–${years.last}'
        : '${years.first}';

    final heard = [
      for (final e in entries)
        if (e.audioParts.isNotEmpty) e.duration,
    ];
    final totalDuration = heard.isNotEmpty && heard.every((d) => d != null)
        ? heard.fold<Duration>(Duration.zero, (sum, d) => sum + d!)
        : null;

    final ratings = [
      for (final e in entries)
        if (e.rating != null && e.rating! > 0) e.rating!,
    ];
    final avgRating = ratings.isEmpty
        ? null
        : ratings.reduce((a, b) => a + b) / ratings.length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ChapterSpacing.gutter,
        ChapterSpacing.lg,
        ChapterSpacing.gutter,
        ChapterSpacing.xxxl,
      ),
      children: [
        _SeriesHeaderCard(
          seriesName: seriesName,
          entries: entries,
          author: author,
          yearSpan: yearSpan,
          totalDuration: totalDuration,
          avgRating: avgRating,
        ),
        const SizedBox(height: ChapterSpacing.lg),
        _SeriesProgressCard(
          currentBookId: book.id,
          entries: entries,
          openedFromPlayer: openedFromPlayer,
        ),
        const SizedBox(height: ChapterSpacing.lg),
        ChapterSectionHeader(
          title: 'Reading order',
          subtitle:
              '${entries.length} ${entries.length == 1 ? 'book' : 'books'}',
        ),
        const SizedBox(height: ChapterSpacing.md),
        for (var idx = 0; idx < entries.length; idx++) ...[
          if (idx > 0) const SizedBox(height: ChapterSpacing.lg),
          _SeriesBookCard(
            key: ValueKey('book-detail-series-item-$idx'),
            entry: entries[idx],
            currentBookId: book.id,
            library: library,
            openedFromPlayer: openedFromPlayer,
          ),
        ],
      ],
    );
  }
}

class _SeriesHeaderCard extends StatelessWidget {
  const _SeriesHeaderCard({
    required this.seriesName,
    required this.entries,
    required this.author,
    required this.yearSpan,
    required this.totalDuration,
    required this.avgRating,
  });

  static const double _cover = 120;
  static const double _shrink = 14;

  final String seriesName;
  final List<_SeriesEntry> entries;
  final String? author;
  final String? yearSpan;
  final Duration? totalDuration;
  final double? avgRating;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final fanned = entries.take(4).toList();
    final last = fanned.length - 1;

    return ChapterCard(
      color: colors.highlightSoft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (fanned.isNotEmpty) ...[
            SizedBox(
              height: _cover * 1.5,
              width: double.infinity,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Fanned across the card, the last at the right edge; book
                  // 1 on top. A single cover sits centred.
                  final fan = last == 0
                      ? 0.0
                      : ((constraints.maxWidth - (_cover - _shrink * last)) /
                                last)
                            .clamp(0.0, _cover - _shrink * last);
                  final span = _cover + fan * last;
                  final inset = ((constraints.maxWidth - span) / 2).clamp(
                    0.0,
                    double.infinity,
                  );
                  return Stack(
                    children: [
                      for (var i = last; i >= 0; i--)
                        Positioned(
                          left: inset + fan * i,
                          top: 8.0 * i,
                          child: _SeriesCoverBox(
                            entry: fanned[i],
                            width: _cover - _shrink * i,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: ChapterSpacing.lg),
          ],
          Semantics(
            header: true,
            child: Text(
              seriesName,
              style: theme.textTheme.displayMedium?.copyWith(
                fontFamily: ChapterTypography.serif,
                color: colors.ink,
              ),
            ),
          ),
          if (author != null) ...[
            const SizedBox(height: ChapterSpacing.xs),
            Text(
              'by $author',
              style: theme.textTheme.titleMedium?.copyWith(color: colors.ink),
            ),
          ],
          const SizedBox(height: ChapterSpacing.md),
          Wrap(
            spacing: ChapterSpacing.sm,
            runSpacing: ChapterSpacing.sm,
            children: [
              ChapterPill(
                icon: Icons.collections_bookmark_outlined,
                label:
                    '${entries.length} ${entries.length == 1 ? 'book' : 'books'}',
              ),
              if (yearSpan != null)
                ChapterPill(
                  icon: Icons.calendar_today_outlined,
                  label: yearSpan!,
                ),
              if (totalDuration != null)
                ChapterPill(
                  icon: Icons.headphones_rounded,
                  label: '${formatHumanDuration(totalDuration!)} total',
                ),
              if (avgRating != null)
                ChapterPill(label: '★ ${avgRating!.toStringAsFixed(1)} avg'),
            ],
          ),
        ],
      ),
    );
  }
}

/// Where the listener stands, and the one book to open next.
class _SeriesProgressCard extends StatelessWidget {
  const _SeriesProgressCard({
    required this.currentBookId,
    required this.entries,
    required this.openedFromPlayer,
  });

  final String currentBookId;
  final List<_SeriesEntry> entries;
  final bool openedFromPlayer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final finished = entries.where((e) => e.isFinished).length;
    final started = entries.any((e) => e.isFinished || e.hasStarted);

    // The book being listened to, else the first unfinished one Prologue
    // has; never the audiobook already open.
    bool openable(_SeriesEntry e) =>
        e.localBook != null && !e.isFinished && e.nextPart?.id != currentBookId;
    _SeriesEntry? next;
    for (final e in entries) {
      if (openable(e) && e.hasStarted) {
        next = e;
        break;
      }
    }
    if (next == null) {
      for (final e in entries) {
        if (openable(e)) {
          next = e;
          break;
        }
      }
    }
    final frontier = entries.indexWhere((e) => !e.isFinished);

    void open(_SeriesEntry e) {
      final target = e.nextPart;
      if (target == null) return;
      BookDetailScreen.open(
        context,
        bookId: target.id,
        openedFromPlayer: openedFromPlayer,
      );
    }

    Widget button(String label, _SeriesEntry e) => SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: () => open(e),
        icon: const Icon(Icons.headphones_rounded, size: 18),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );

    // Nothing started: where the story begins.
    if (!started) {
      return ChapterCard(
        key: const ValueKey('series-progress'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Your progress',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Text(
                  '0 of ${entries.length} finished',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.inkMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: ChapterSpacing.sm),
            Text(
              'Book 1 is where the story begins.',
              style: theme.textTheme.bodyMedium,
            ),
            if (next != null) ...[
              const SizedBox(height: ChapterSpacing.md),
              button('Start with ${next.title}', next),
            ],
          ],
        ),
      );
    }

    final allDone = finished == entries.length;
    return ChapterCard(
      key: const ValueKey('series-progress'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Your progress',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Text(
                '$finished of ${entries.length} finished',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.inkMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: ChapterSpacing.sm),
          _SeriesSegments(entries: entries, frontier: frontier),
          if (allDone) ...[
            const SizedBox(height: ChapterSpacing.md),
            Text(
              "You've finished every book in this series.",
              style: theme.textTheme.bodyMedium,
            ),
          ] else if (next != null) ...[
            const SizedBox(height: ChapterSpacing.md),
            button(
              next.hasStarted
                  ? 'Keep listening to ${next.title}'
                  : 'Continue with ${next.title}',
              next,
            ),
          ],
        ],
      ),
    );
  }
}

/// A segment per book with its number beneath, as on Chapter's series page.
/// A book split into audio parts is one segment, divided into them.
class _SeriesSegments extends StatelessWidget {
  const _SeriesSegments({required this.entries, required this.frontier});

  final List<_SeriesEntry> entries;
  final int frontier;

  static const double _height = 10;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 3.0;
        final n = entries.length;
        final width = (constraints.maxWidth - gap * (n - 1)) / n;
        final showAll = width >= 16;
        String label(int i) {
          final pos = entries[i].position;
          return pos == null ? '${i + 1}' : _SeriesTabBody._formatPos(pos);
        }

        return Column(
          children: [
            Row(
              children: [
                for (var i = 0; i < n; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  Expanded(
                    child: KeyedSubtree(
                      key: ValueKey(
                        'segment-${label(i)}-${entries[i].state.name}',
                      ),
                      child: entries[i].audioParts.length > 1
                          ? Row(
                              children: [
                                for (
                                  var p = 0;
                                  p < entries[i].audioParts.length;
                                  p++
                                ) ...[
                                  if (p > 0) const SizedBox(width: 1.5),
                                  Expanded(
                                    child: _segment(
                                      scheme,
                                      _partState(entries[i].audioParts[p]),
                                      entries[i].audioParts[p].progress,
                                      BorderRadius.horizontal(
                                        left: Radius.circular(
                                          p == 0 ? _height / 2 : 2,
                                        ),
                                        right: Radius.circular(
                                          p == entries[i].audioParts.length - 1
                                              ? _height / 2
                                              : 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            )
                          : _segment(
                              scheme,
                              entries[i].state,
                              entries[i].progress,
                              BorderRadius.circular(_height / 2),
                            ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: ChapterSpacing.xs),
            Row(
              children: [
                for (var i = 0; i < n; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  Expanded(
                    child: Text(
                      showAll || i == 0 || i == n - 1 || i == frontier
                          ? label(i)
                          : '',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.visible,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: i == frontier ? FontWeight.w700 : null,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }

  static _SeriesState _partState(Audiobook b) => b.isCompleted
      ? _SeriesState.read
      : b.hasStarted
      ? _SeriesState.reading
      : _SeriesState.inLibrary;

  static Widget _segment(
    ColorScheme scheme,
    _SeriesState state,
    double progress,
    BorderRadius radius,
  ) => switch (state) {
    _SeriesState.read => Container(
      height: _height,
      decoration: BoxDecoration(color: scheme.primary, borderRadius: radius),
    ),
    _SeriesState.reading => ClipRRect(
      borderRadius: radius,
      child: Container(
        height: _height,
        color: scheme.tertiary.withValues(alpha: 0.3),
        alignment: AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: progress.clamp(0.08, 1.0),
          child: Container(color: scheme.tertiary),
        ),
      ),
    ),
    _SeriesState.inLibrary => Container(
      height: _height,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: scheme.primary, width: 1.5),
      ),
    ),
    _SeriesState.notInLibrary => Container(
      height: _height,
      decoration: BoxDecoration(
        color: scheme.outlineVariant.withValues(alpha: 0.5),
        borderRadius: radius,
      ),
    ),
  };
}

class _SeriesBookCard extends StatelessWidget {
  const _SeriesBookCard({
    super.key,
    required this.entry,
    required this.currentBookId,
    required this.library,
    required this.openedFromPlayer,
  });

  final _SeriesEntry entry;
  final String currentBookId;
  final LibraryController library;
  final bool openedFromPlayer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final isThisBook = entry.contains(currentBookId);
    final parts = entry.audioParts;

    final facts = <String>[
      if (entry.year != null && entry.year! > 0) '${entry.year}',
      if (entry.duration != null) formatHumanDuration(entry.duration!),
      if (entry.rating != null && entry.rating! > 0)
        '★ ${entry.rating!.toStringAsFixed(1)}',
    ];
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.inkMuted);

    final target = isThisBook && parts.length == 1 ? null : entry.nextPart;
    final canOpenChapter =
        parts.isEmpty && entry.chapterBook != null && library.hasChapterApp;

    final status = switch (entry.state) {
      _SeriesState.read => 'Finished',
      _SeriesState.reading when parts.isNotEmpty =>
        '${(entry.progress * 100).round()}% listened',
      _SeriesState.reading => 'Reading in Chapter',
      _ => null,
    };

    return ChapterCard(
      padding: const EdgeInsets.all(ChapterSpacing.md),
      borderColor: isThisBook ? colors.accent.withValues(alpha: 0.45) : null,
      onTap: target != null
          ? () => BookDetailScreen.open(
              context,
              bookId: target.id,
              openedFromPlayer: openedFromPlayer,
            )
          : canOpenChapter
          ? () => openBookInChapter(context, entry.chapterBook!.workId)
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MarkedSeriesCover(entry: entry, width: 76),
          const SizedBox(width: ChapterSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (entry.position != null)
                  Text(
                    'Book ${_SeriesTabBody._formatPos(entry.position!)}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.highlight,
                    ),
                  ),
                Text(
                  entry.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
                if (facts.isNotEmpty) Text(facts.join(' · '), style: muted),
                // Binding 13 Part 1 and Part 2: one book in two files.
                if (parts.length > 1)
                  Text(
                    '${parts.length} audiobook parts',
                    key: ValueKey('series-audio-parts-${entry.title}'),
                    style: muted,
                  ),
                // A Storm of Swords: one book, also sold in two volumes.
                if (entry.publishedParts.length > 1)
                  Text(
                    'Published in ${entry.publishedParts.length} parts',
                    key: ValueKey('series-published-parts-${entry.title}'),
                    style: muted,
                  ),
                if (entry.description != null) ...[
                  const SizedBox(height: ChapterSpacing.xs),
                  Text(
                    entry.description!,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (isThisBook || status != null || parts.isEmpty) ...[
                  const SizedBox(height: ChapterSpacing.sm),
                  Wrap(
                    spacing: ChapterSpacing.xs,
                    runSpacing: ChapterSpacing.xs,
                    children: [
                      if (isThisBook)
                        const ChapterPill(
                          label: 'This audiobook',
                          tone: ChapterPillTone.accent,
                        ),
                      if (status != null)
                        ChapterPill(
                          label: status,
                          tone: ChapterPillTone.accent,
                        ),
                      if (parts.isEmpty)
                        const ChapterPill(
                          label: 'Not in Audiobooks',
                          tone: ChapterPillTone.highlight,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (target != null)
            Icon(Icons.chevron_right_rounded, color: colors.inkMuted)
          else if (canOpenChapter)
            Icon(Icons.open_in_new_rounded, size: 18, color: colors.inkMuted),
        ],
      ),
    );
  }
}

/// The cover with Chapter's status badge in its corner: a tick when
/// finished, a book when being read, a bookmark when the audiobook is here.
class _MarkedSeriesCover extends StatelessWidget {
  const _MarkedSeriesCover({required this.entry, required this.width});

  final _SeriesEntry entry;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cover = _SeriesCoverBox(entry: entry, width: width);
    final (icon, color) = switch (entry.state) {
      _SeriesState.read => (Icons.check_rounded, scheme.primary),
      _SeriesState.reading => (Icons.auto_stories_rounded, scheme.tertiary),
      _SeriesState.inLibrary => (Icons.bookmark_rounded, scheme.secondary),
      _SeriesState.notInLibrary => (null, null),
    };
    if (icon == null) return cover;
    final size = (width * 0.22).clamp(18.0, 26.0);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        cover,
        PositionedDirectional(
          top: 4,
          start: 4,
          child: ExcludeSemantics(
            child: Container(
              key: ValueKey('book-mark-${entry.state.name}'),
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surface, width: 1.5),
              ),
              child: Icon(icon, size: size * 0.62, color: scheme.surface),
            ),
          ),
        ),
      ],
    );
  }
}

/// A book's cover at Chapter's 2:3 shape: the audiobook's own art when
/// Prologue has it, else Chapter's catalogue cover.
class _SeriesCoverBox extends StatelessWidget {
  const _SeriesCoverBox({required this.entry, required this.width});

  final _SeriesEntry entry;
  final double width;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final height = width * 1.5;
    final local = entry.localBook;
    if (local != null) {
      return SizedBox(
        width: width,
        height: height,
        child: Center(
          child: BookCover(
            book: local,
            size: width,
            maxWidth: width,
            maxHeight: height,
            borderRadius: ChapterRadius.cover,
          ),
        ),
      );
    }

    final coverUrl = entry.coverUrl?.trim();
    Widget fallback() => ColoredBox(
      color: colors.surfaceMuted,
      child: Center(
        child: Icon(
          Icons.menu_book_rounded,
          size: width * 0.36,
          color: colors.inkMuted,
        ),
      ),
    );

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(ChapterRadius.cover),
        boxShadow: ChapterShadows.cover,
      ),
      clipBehavior: Clip.antiAlias,
      child: (coverUrl != null && coverUrl.isNotEmpty)
          ? Image.network(
              coverUrl,
              width: width,
              height: height,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback(),
            )
          : fallback(),
    );
  }
}
