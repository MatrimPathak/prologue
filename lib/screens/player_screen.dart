import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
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
import '../widgets/chapter_components.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/skip_icon.dart';
import 'book_detail_screen.dart';

enum _PlayerMenuAction {
  chapters,
  bookmarks,
  speed,
  sleepTimer,
  togglePauseAfterChapter,
  toggleViewMode,
  markCompleted,
  info,
}

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  /// Opens [PlayerScreen] at most once until popped, optionally loading [book]
  /// in parallel without blocking navigation.
  static Future<void> open(
    BuildContext context, {
    Audiobook? book,
    bool autoPlay = false,
  }) async {
    final player = context.read<PlayerController>();
    if (player.isPlayerOpen) return;
    player.setPlayerOpen(true);
    if (book != null) {
      unawaited(player.openBook(book, autoPlay: autoPlay));
    }
    try {
      await Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const PlayerScreen()));
    } finally {
      player.setPlayerOpen(false);
    }
  }

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  double? _dragSeconds;

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final library = context.watch<LibraryController>();
    final book = player.currentBook;

    if (book == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Now Playing')),
        body: const PullToRefresh.still(
          child: Center(
            child: Text('Select an audiobook from your library to play.'),
          ),
        ),
      );
    }

    final totalBookDuration =
        book.effectiveDuration ?? player.duration ?? const Duration(seconds: 1);
    final bookDuration = player.duration ?? totalBookDuration;
    final useChapterMode = player.chapterViewEnabled;
    final activeChapter = player.currentChapter;
    final activeChapterIdx = player.currentChapterIndex;

    // A book in several files is shown and moved through as one.
    final place = useChapterMode ? null : player.placeInBook;
    final whole = audioPartsOf(book, library.allBooks).length > 1
        ? progressAcrossParts(
            book,
            library.allBooks,
            liveFraction: book.progressAt(
              player.position,
              total: player.duration,
            ),
          )
        : null;

    final scrubberDuration = useChapterMode
        ? (player.chapterDuration > Duration.zero
              ? player.chapterDuration
              : const Duration(seconds: 1))
        : place?.length ?? bookDuration;
    final scrubberBasePos = useChapterMode
        ? player.chapterPosition
        : (place?.start ?? Duration.zero) + player.position;

    final totalSec = scrubberDuration.inSeconds > 0
        ? scrubberDuration.inSeconds.toDouble()
        : 1.0;
    final currentSec = (_dragSeconds ?? scrubberBasePos.inSeconds.toDouble())
        .clamp(0.0, totalSec);
    final displayPos = Duration(seconds: currentSec.round());
    final remaining = scrubberDuration - displayPos;

    final currentBookPos = (!useChapterMode && _dragSeconds != null)
        ? displayPos
        : player.position;
    final computedLeft = book.remainingWith(
      positionOverride: currentBookPos,
      totalDurationOverride: totalBookDuration,
    );
    final rawBookLeft =
        whole?.remaining ??
        computedLeft ??
        (totalBookDuration - currentBookPos);
    final bookLeft = rawBookLeft.isNegative ? Duration.zero : rawBookLeft;
    final completedPct =
        ((whole?.fraction ??
                    book.progressAt(currentBookPos, total: totalBookDuration)) *
                100)
            .round();

    final skipBack = library.settings.skipBackSeconds;
    final skipForward = library.settings.skipForwardSeconds;

    return CoverThemed(
      coverUrl: book.displayCoverUrl,
      coverFilePath: book.coverPath,
      tinted: true,
      child: Builder(
        builder: (themedContext) {
          final theme = Theme.of(themedContext);
          final colors = themedContext.chapterColors;
          return Scaffold(
            appBar: AppBar(
              centerTitle: true,
              title: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    book.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFamily: ChapterTypography.serif,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                  Text(
                    book.displayAuthor,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                ],
              ),
              actions: [
                PopupMenuButton<_PlayerMenuAction>(
                  tooltip: 'More options',
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (action) {
                    switch (action) {
                      case _PlayerMenuAction.chapters:
                        _showChaptersSheet(themedContext, player, book);
                      case _PlayerMenuAction.bookmarks:
                        _showBookmarksSheet(themedContext);
                      case _PlayerMenuAction.speed:
                        _showSpeedSheet(themedContext, player);
                      case _PlayerMenuAction.sleepTimer:
                        _showSleepTimerSheet(themedContext, player);
                      case _PlayerMenuAction.togglePauseAfterChapter:
                        player.setPauseAfterChapter(!player.pauseAfterChapter);
                      case _PlayerMenuAction.toggleViewMode:
                        setState(() => _dragSeconds = null);
                        player.setChapterViewEnabled(!useChapterMode);
                      case _PlayerMenuAction.markCompleted:
                        player.markWholeBookFinished(book);
                      case _PlayerMenuAction.info:
                        BookDetailScreen.open(
                          themedContext,
                          bookId: book.id,
                          openedFromPlayer: true,
                        );
                    }
                  },
                  itemBuilder: (_) {
                    final speedText =
                        '${player.speed.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '')}x';
                    final sleepText = player.hasSleepTimer
                        ? 'Sleep (${_sleepLabel(player)})'
                        : 'Sleep timer';
                    return [
                      if (book.chapters.isNotEmpty)
                        _buildMenuItem(
                          value: _PlayerMenuAction.chapters,
                          icon: Icons.format_list_bulleted_rounded,
                          label: 'Chapters (${book.chapters.length})',
                          accent: colors.accent,
                        ),
                      _buildMenuItem(
                        value: _PlayerMenuAction.bookmarks,
                        icon: Icons.bookmark_outline_rounded,
                        label: 'Bookmarks (${book.bookmarks.length})',
                        accent: colors.accent,
                      ),
                      _buildMenuItem(
                        value: _PlayerMenuAction.speed,
                        icon: Icons.speed_rounded,
                        label: 'Speed ($speedText)',
                        active: (player.speed - 1.0).abs() > 0.01,
                        accent: colors.accent,
                      ),
                      _buildMenuItem(
                        value: _PlayerMenuAction.sleepTimer,
                        icon: Icons.bedtime_outlined,
                        label: sleepText,
                        active: player.hasSleepTimer,
                        accent: colors.accent,
                      ),
                      if (player.hasChapters) ...[
                        _buildMenuItem(
                          value: _PlayerMenuAction.togglePauseAfterChapter,
                          icon: Icons.pause_circle_outline_rounded,
                          label: player.pauseAfterChapter
                              ? 'Stop at ch. end'
                              : 'Auto-next ch.',
                          active: player.pauseAfterChapter,
                          accent: colors.accent,
                        ),
                        _buildMenuItem(
                          value: _PlayerMenuAction.toggleViewMode,
                          icon: Icons.swap_horiz_rounded,
                          label: useChapterMode ? 'Full book' : 'By chapter',
                          accent: colors.accent,
                        ),
                      ],
                      _buildMenuItem(
                        value: _PlayerMenuAction.markCompleted,
                        icon: Icons.check_circle_outline_rounded,
                        label: book.isCompleted ? 'Completed' : 'Mark Done',
                        active: book.isCompleted,
                        accent: colors.accent,
                      ),
                      _buildMenuItem(
                        value: _PlayerMenuAction.info,
                        icon: Icons.info_outline_rounded,
                        label: 'Book info',
                        accent: colors.accent,
                      ),
                    ];
                  },
                ),
              ],
            ),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final topProgressLabel = Text(
                    '${formatLongRemainingDuration(bookLeft)} | $completedPct% completed',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 15,
                      color: colors.inkMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  );

                  Widget buildCoverBox(double maxWidth, double maxHeight) {
                    return Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(ChapterRadius.sm),
                        boxShadow: ChapterShadows.floating,
                      ),
                      child: BookCover(
                        book: book,
                        size: maxWidth,
                        maxWidth: maxWidth,
                        maxHeight: maxHeight,
                        borderRadius: ChapterRadius.sm,
                      ),
                    );
                  }

                  final bottomControls = <Widget>[
                    if (player.hasChapters && activeChapter != null) ...[
                      InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () =>
                            _showChaptersSheet(themedContext, player, book),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          child: Text(
                            activeChapter.title.trim().isNotEmpty
                                ? activeChapter.title.trim()
                                : 'Chapter ${activeChapterIdx + 1}',
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontFamily: ChapterTypography.serif,
                              color: colors.ink,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (player.errorMessage != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          player.errorMessage!,
                          style: TextStyle(
                            color: theme.colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    SliderTheme(
                      data: SliderTheme.of(themedContext).copyWith(
                        trackHeight: 4,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 7,
                        ),
                      ),
                      child: Slider(
                        value: currentSec,
                        max: totalSec,
                        onChanged: (value) {
                          setState(() => _dragSeconds = value);
                        },
                        onChangeEnd: (value) async {
                          setState(() => _dragSeconds = null);
                          final target = Duration(seconds: value.round());
                          if (useChapterMode) {
                            await player.seekWithinChapter(target);
                          } else {
                            await player.seekAcross(
                              target - (place?.start ?? Duration.zero),
                            );
                          }
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                formatClockDuration(displayPos),
                                style: ChapterTypography.tabularFigures(
                                  theme.textTheme.bodySmall ??
                                      const TextStyle(),
                                ),
                              ),
                            ),
                          ),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '-${formatClockDuration(remaining.isNegative ? Duration.zero : remaining)}',
                                style: ChapterTypography.tabularFigures(
                                  (theme.textTheme.bodySmall ??
                                          const TextStyle())
                                      .copyWith(color: colors.inkMuted),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    // Smaller only where the buttons don't fit (320 wide).
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: math.max(0, constraints.maxWidth - 48),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            if (player.hasChapters)
                              IconButton(
                                tooltip: 'Previous chapter',
                                iconSize: 30,
                                onPressed: player.previousChapter,
                                icon: const Icon(Icons.skip_previous_rounded),
                              ),
                            _SkipButton(
                              tooltip: 'Rewind ${skipBack}s',
                              seconds: skipBack,
                              forward: false,
                              onTap: () => player.skipBackward(),
                            ),
                            SizedBox(
                              width: 72,
                              height: 72,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      ChapterRadius.lg,
                                    ),
                                  ),
                                  padding: EdgeInsets.zero,
                                ),
                                onPressed: player.togglePlayPause,
                                child: player.isLoading
                                    ? SizedBox.square(
                                        key: const Key('player-loading'),
                                        dimension: 32,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 3,
                                          color: theme.colorScheme.onPrimary,
                                        ),
                                      )
                                    : Icon(
                                        player.isPlaying
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        size: 40,
                                      ),
                              ),
                            ),
                            _SkipButton(
                              tooltip: 'Forward ${skipForward}s',
                              seconds: skipForward,
                              forward: true,
                              onTap: () => player.skipForward(),
                            ),
                            if (player.hasChapters)
                              IconButton(
                                tooltip: 'Next chapter',
                                iconSize: 30,
                                onPressed:
                                    activeChapterIdx + 1 < book.chapters.length
                                    ? player.nextChapter
                                    : null,
                                icon: const Icon(Icons.skip_next_rounded),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ];

                  // Larger text needs more height before the cover fits
                  // above the controls; below that the page scrolls.
                  final textScale = MediaQuery.textScalerOf(context).scale(1);
                  if (constraints.maxHeight >=
                      540 + math.max(0, textScale - 1) * 400) {
                    return PullToRefresh(
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        child: SizedBox(
                          height: constraints.maxHeight,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: LayoutBuilder(
                                    builder: (context, artConstraints) {
                                      const labelReserve = 32.0;
                                      final coverMaxH = math.max(
                                        120.0,
                                        artConstraints.maxHeight - labelReserve,
                                      );
                                      return Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            topProgressLabel,
                                            const SizedBox(height: 8),
                                            buildCoverBox(
                                              artConstraints.maxWidth,
                                              coverMaxH,
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(height: 14),
                                ...bottomControls,
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }

                  final fallbackWidth = (constraints.maxWidth * 0.55).clamp(
                    160.0,
                    260.0,
                  );
                  return PullToRefresh(
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          topProgressLabel,
                          const SizedBox(height: 8),
                          buildCoverBox(fallbackWidth, 240.0),
                          const SizedBox(height: 16),
                          ...bottomControls,
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  PopupMenuItem<_PlayerMenuAction> _buildMenuItem({
    required _PlayerMenuAction value,
    required IconData icon,
    required String label,
    required Color accent,
    bool active = false,
  }) {
    return PopupMenuItem<_PlayerMenuAction>(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 20, color: active ? accent : null),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: active
                  ? TextStyle(color: accent, fontWeight: FontWeight.w600)
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  String _sleepLabel(PlayerController player) {
    if (player.sleepAtEndOfChapter) return 'End of ch.';
    if (player.sleepAtEndOfBook) return 'End of book';
    final rem = player.sleepRemaining;
    if (rem == null) return 'Sleep';
    final mins = rem.inMinutes;
    final secs = rem.inSeconds.remainder(60);
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  Future<void> _showSpeedSheet(
    BuildContext context,
    PlayerController player,
  ) async {
    const presets = [0.75, 1.0, 1.15, 1.25, 1.5, 1.75, 2.0, 2.25, 2.5];
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Playback Speed',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: presets.map((sp) {
                  final selected = (player.speed - sp).abs() < 0.01;
                  return ChoiceChip(
                    label: Text('${sp}x'),
                    selected: selected,
                    onSelected: (_) async {
                      await player.setSpeed(sp);
                      if (sheetContext.mounted) {
                        Navigator.of(sheetContext).pop();
                      }
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSleepTimerSheet(
    BuildContext context,
    PlayerController player,
  ) async {
    const minutes = [10, 15, 30, 45, 60, 90];
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Sleep Timer',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    label: const Text('Off'),
                    onPressed: () {
                      player.setSleepTimer(null);
                      Navigator.of(sheetContext).pop();
                    },
                  ),
                  ...minutes.map(
                    (m) => ActionChip(
                      label: Text('$m min'),
                      onPressed: () {
                        player.setSleepTimer(Duration(minutes: m));
                        Navigator.of(sheetContext).pop();
                      },
                    ),
                  ),
                  if (player.hasChapters)
                    ActionChip(
                      label: const Text('End of chapter'),
                      onPressed: () {
                        player.setSleepAtEndOfChapter(true);
                        Navigator.of(sheetContext).pop();
                      },
                    ),
                  ActionChip(
                    label: const Text('End of book'),
                    onPressed: () {
                      player.setSleepAtEndOfBook(true);
                      Navigator.of(sheetContext).pop();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showChaptersSheet(
    BuildContext context,
    PlayerController player,
    Audiobook book,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Builder(
          builder: (innerContext) {
            final livePlayer = innerContext.watch<PlayerController>();
            final liveBook = livePlayer.currentBook ?? book;
            final colors = innerContext.chapterColors;
            final theme = Theme.of(innerContext);
            final currentIdx = livePlayer.currentChapterIndex;
            final totalDur = livePlayer.duration ?? liveBook.effectiveDuration;
            final completedCount = liveBook.completedChapterCount;

            return SizedBox(
              height: 460,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
                    child: Row(
                      children: [
                        Text(
                          'Chapters',
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontFamily: ChapterTypography.serif,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '$completedCount/${liveBook.chapters.length} completed',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.builder(
                      itemCount: liveBook.chapters.length,
                      itemBuilder: (context, idx) {
                        final ch = liveBook.chapters[idx];
                        final (chStart, chEnd) = liveBook.chapterRangeAt(
                          idx,
                          totalDur,
                        );
                        final chDur = chEnd > chStart
                            ? chEnd - chStart
                            : Duration.zero;
                        final isCompleted = liveBook.isChapterCompleted(idx);
                        final isCurrent =
                            !liveBook.isCompleted && idx == currentIdx;

                        final heard = chDur > Duration.zero
                            ? liveBook.chapterPlaceAt(
                                idx,
                                livePlayer.position,
                                total: totalDur,
                              )
                            : Duration.zero;

                        return ListTile(
                          selected: isCurrent,
                          selectedTileColor: colors.accentSoft.withValues(
                            alpha: theme.brightness == Brightness.dark
                                ? 0.28
                                : 0.35,
                          ),
                          leading: Icon(
                            isCompleted
                                ? Icons.check_circle_rounded
                                : (isCurrent
                                      ? Icons.graphic_eq_rounded
                                      : Icons.play_circle_outline_rounded),
                            color: isCompleted
                                ? colors.success
                                : (isCurrent
                                      ? colors.highlight
                                      : colors.inkMuted),
                          ),
                          title: Text(
                            ch.title,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: isCompleted ? colors.inkMuted : colors.ink,
                              fontWeight: isCurrent
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          subtitle: isCurrent && chDur == Duration.zero
                              ? Text(
                                  'Listening',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.highlight,
                                  ),
                                )
                              : isCurrent ||
                                    (!isCompleted && heard > Duration.zero)
                              ? ChapterPlaceProgress(
                                  heard: heard,
                                  length: chDur,
                                  color: isCurrent ? colors.highlight : null,
                                )
                              : Text(
                                  isCompleted
                                      ? (chDur > Duration.zero
                                            ? 'Completed • ${formatHumanDuration(chDur)}'
                                            : 'Completed')
                                      : (chDur > Duration.zero
                                            ? formatHumanDuration(chDur)
                                            : ''),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: isCompleted
                                        ? colors.success
                                        : colors.inkMuted,
                                  ),
                                ),
                          trailing: Text(
                            formatClockDuration(ch.start),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.inkMuted,
                            ),
                          ),
                          onTap: () async {
                            await livePlayer.goToChapter(idx);
                            if (sheetContext.mounted) {
                              Navigator.of(sheetContext).pop();
                            }
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _showBookmarksSheet(BuildContext context) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => const _BookmarksSheet(),
      );
}

class _BookmarksSheet extends StatefulWidget {
  const _BookmarksSheet();

  @override
  State<_BookmarksSheet> createState() => _BookmarksSheetState();
}

class _BookmarksSheetState extends State<_BookmarksSheet> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerController>();
    final library = context.watch<LibraryController>();
    final book = player.currentBook;
    if (book == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SizedBox(
          height: 430,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _note,
                        decoration: InputDecoration(
                          hintText:
                              'Note at ${formatClockDuration(player.position)}...',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        await player.addBookmarkAtCurrentPosition(_note.text);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: book.bookmarks.isEmpty
                    ? const Center(
                        child: Text('No bookmarks saved for this book yet.'),
                      )
                    : ListView.builder(
                        itemCount: book.bookmarks.length,
                        itemBuilder: (context, idx) {
                          final bm = book.bookmarks[idx];
                          return ListTile(
                            leading: const Icon(Icons.bookmark_rounded),
                            title: Text(bm.note),
                            subtitle: Text(formatClockDuration(bm.position)),
                            trailing: IconButton(
                              tooltip: 'Delete bookmark',
                              icon: const Icon(Icons.delete_outline_rounded),
                              onPressed: () =>
                                  library.removeBookmark(book.id, bm.id),
                            ),
                            onTap: () async {
                              await player.seekTo(bm.position);
                              if (context.mounted) Navigator.of(context).pop();
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({
    required this.tooltip,
    required this.seconds,
    required this.forward,
    required this.onTap,
  });

  final String tooltip;
  final int seconds;
  final bool forward;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      tooltip: tooltip,
      padding: const EdgeInsets.all(14),
      onPressed: onTap,
      icon: SkipIcon(seconds: seconds, forward: forward, size: 30),
    );
  }
}
