import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_parts.dart';
import '../models/audiobook.dart';
import '../screens/player_screen.dart';
import '../state/library_controller.dart';
import '../state/player_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';
import '../theme/cover_palette.dart';
import '../utils/duration_format.dart';
import 'book_cover.dart';
import 'skip_icon.dart';

/// Sticky bottom bar showing either the active playback session (`NOW PLAYING`)
/// or the most recent unfinished track (`CONTINUE LISTENING`) in a unified
/// cover-themed card whose background fills left-to-right with progress.
class MiniPlayerBar extends StatefulWidget {
  const MiniPlayerBar({
    super.key,
    this.resumeBook,
    this.coverSchemeLoader = loadCoverScheme,
  });

  final Audiobook? resumeBook;
  final CoverSchemeLoader coverSchemeLoader;

  @override
  State<MiniPlayerBar> createState() => _MiniPlayerBarState();
}

class _MiniPlayerBarState extends State<MiniPlayerBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slideController;
  double _dragOffsetX = 0;
  double _animFrom = 0;
  double _animTo = 0;
  int _swipeToken = 0;

  @override
  void initState() {
    super.initState();
    _slideController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 180),
        )..addListener(() {
          final t = Curves.easeOutCubic.transform(_slideController.value);
          setState(() {
            _dragOffsetX = _animFrom + (_animTo - _animFrom) * t;
          });
        });
  }

  @override
  void dispose() {
    _slideController.dispose();
    super.dispose();
  }

  Future<void> _animateOffset(
    double target, {
    Duration duration = const Duration(milliseconds: 180),
  }) async {
    _animFrom = _dragOffsetX;
    _animTo = target;
    _slideController.duration = duration;
    await _slideController.forward(from: 0);
  }

  Future<void> _handleHorizontalDragEnd(
    DragEndDetails details,
    PlayerController player,
    Audiobook book,
  ) async {
    if (book.chapters.isEmpty) {
      if (_dragOffsetX != 0) {
        await _animateOffset(0);
      }
      return;
    }
    final vx = details.primaryVelocity ?? 0;
    final shouldCommit = vx.abs() >= 240 || _dragOffsetX.abs() >= 48;
    if (!shouldCommit) {
      await _animateOffset(0);
      return;
    }

    final isNext = vx.abs() >= 240 ? vx < 0 : _dragOffsetX < 0;
    final token = ++_swipeToken;

    await _animateOffset(
      isNext ? -120.0 : 120.0,
      duration: const Duration(milliseconds: 90),
    );
    if (!mounted || token != _swipeToken) return;

    unawaited(player.swipeChapter(book, next: isNext));
    setState(() {
      _dragOffsetX = isNext ? 90.0 : -90.0;
    });
    await _animateOffset(0, duration: const Duration(milliseconds: 160));
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final activeBook = player.currentBook;
    final book = activeBook ?? widget.resumeBook;
    if (book == null) return const SizedBox.shrink();

    final isActive = activeBook != null;
    final total = player.duration;
    final useChapter = isActive && player.chapterViewEnabled;
    final chapter = isActive ? player.currentChapter : null;
    final chapterDur = isActive ? player.chapterDuration : Duration.zero;
    final activeFullRemaining = isActive
        ? book.remainingWith(
            positionOverride: player.position,
            totalDurationOverride: total,
          )
        : null;
    final ownProgress = isActive
        ? (useChapter && chapterDur > Duration.zero
              ? (player.chapterPosition.inMilliseconds /
                        chapterDur.inMilliseconds)
                    .clamp(0.0, 1.0)
              : book.chapters.isNotEmpty
              ? book.progress.clamp(0.0, 1.0)
              : (total != null && total > Duration.zero)
              ? (player.position.inMilliseconds / total.inMilliseconds).clamp(
                  0.0,
                  1.0,
                )
              : 0.0)
        : book.progress.clamp(0.0, 1.0);

    // A book split across files (Binding 13 Part One, Part Two) shows its
    // progress through the whole book; chapter view still shows the chapter.
    final library = context.watch<LibraryController>();
    final showsChapter = useChapter && chapterDur > Duration.zero;
    final whole = audioPartsOf(book, library.allBooks).length > 1
        ? progressAcrossParts(
            book,
            library.allBooks,
            liveFraction: showsChapter ? null : ownProgress,
          )
        : null;
    final progress = whole != null && !showsChapter
        ? whole.fraction
        : ownProgress;
    final wholeLeft = whole?.remaining;

    final subtitle = whole != null && wholeLeft != null && !showsChapter
        ? '${book.displayAuthor} • ${formatHumanDuration(wholeLeft)} left'
        : isActive
        ? (useChapter && chapter != null
              ? '${chapter.title} • ${formatHumanDuration(chapterDur - player.chapterPosition)} left'
              : (activeFullRemaining != null
                    ? '${book.displayAuthor} • ${formatHumanDuration(activeFullRemaining)} left'
                    : book.displayAuthor))
        : (book.remaining != null
              ? '${book.displayAuthor} • ${formatHumanDuration(book.remaining!)} left'
              : book.displayAuthor);

    void onCardTap() {
      unawaited(
        PlayerScreen.open(
          context,
          book: isActive ? null : book,
          autoPlay: false,
        ),
      );
    }

    Future<void> onPlayPauseTap() async {
      if (isActive) {
        await player.togglePlayPause();
      } else {
        await player.openBook(book, autoPlay: true);
      }
    }

    return CoverThemed(
      coverUrl: book.displayCoverUrl,
      coverFilePath: book.coverPath,
      tinted: true,
      loader: widget.coverSchemeLoader,
      child: Builder(
        builder: (themedContext) {
          final theme = Theme.of(themedContext);
          final colors = themedContext.chapterColors;
          final settings = themedContext.watch<LibraryController>().settings;
          final baseColor = theme.brightness == Brightness.dark
              ? colors.surface
              : colors.surfaceRaised;
          final coverUrl = book.displayCoverUrl?.trim();
          final hasRemoteCover = coverUrl != null && coverUrl.isNotEmpty;
          final coverPath = book.coverPath?.trim();
          final hasLocalCover =
              coverPath != null &&
              coverPath.isNotEmpty &&
              File(coverPath).existsSync();
          final hasBackdrop = hasRemoteCover || hasLocalCover;
          final fillColor = colors.accent.withValues(
            alpha: theme.brightness == Brightness.dark ? 0.28 : 0.18,
          );
          final radius = BorderRadius.circular(ChapterRadius.lg);

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    ChapterSpacing.lg,
                    ChapterSpacing.xs,
                    ChapterSpacing.lg,
                    ChapterSpacing.sm,
                  ),
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragStart: (_) {
                      if (book.chapters.isEmpty) return;
                      _slideController.stop();
                      _swipeToken++;
                    },
                    onHorizontalDragUpdate: (details) {
                      if (book.chapters.isEmpty) return;
                      setState(() {
                        _dragOffsetX = (_dragOffsetX + details.delta.dx).clamp(
                          -140.0,
                          140.0,
                        );
                      });
                    },
                    onHorizontalDragCancel: () {
                      if (_dragOffsetX != 0) {
                        unawaited(_animateOffset(0));
                      }
                    },
                    onHorizontalDragEnd: (details) => unawaited(
                      _handleHorizontalDragEnd(details, player, book),
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        color: hasBackdrop ? Colors.transparent : baseColor,
                        borderRadius: radius,
                        border: Border.all(
                          color: colors.accent.withValues(alpha: 0.30),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          if (hasBackdrop) ...[
                            Positioned.fill(
                              child: ExcludeSemantics(
                                key: const Key('bottom-player-cover-backdrop'),
                                child: ImageFiltered(
                                  imageFilter: ImageFilter.blur(
                                    sigmaX: 28,
                                    sigmaY: 28,
                                    tileMode: TileMode.decal,
                                  ),
                                  child: _CoverBackdropImage(
                                    coverUrl: hasRemoteCover ? coverUrl : null,
                                    coverFilePath: hasLocalCover
                                        ? coverPath
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                            Positioned.fill(
                              child: ColoredBox(
                                color: baseColor.withValues(alpha: 0.72),
                              ),
                            ),
                          ],
                          if (progress > 0)
                            Positioned.fill(
                              child: FractionallySizedBox(
                                key: const Key('bottom-player-progress-fill'),
                                alignment: Alignment.centerLeft,
                                widthFactor: progress,
                                child: ColoredBox(color: fillColor),
                              ),
                            ),
                          Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              borderRadius: radius,
                              onTap: onCardTap,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 50,
                                      height: 62,
                                      child: Center(
                                        child: BookCover(
                                          book: book,
                                          size: 50,
                                          maxHeight: 62,
                                          borderRadius: ChapterRadius.cover,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: ClipRect(
                                        child: Transform.translate(
                                          offset: Offset(_dragOffsetX, 0),
                                          child: Opacity(
                                            opacity:
                                                (1.0 -
                                                        (_dragOffsetX.abs() /
                                                                140.0) *
                                                            0.7)
                                                    .clamp(0.25, 1.0),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  isActive
                                                      ? 'NOW PLAYING'
                                                      : 'CONTINUE LISTENING',
                                                  style: theme
                                                      .textTheme
                                                      .labelSmall
                                                      ?.copyWith(
                                                        color: colors.highlight,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        letterSpacing: 0.8,
                                                      ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  book.displayTitle,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme
                                                      .titleMedium
                                                      ?.copyWith(
                                                        fontFamily:
                                                            ChapterTypography
                                                                .serif,
                                                        fontSize: 16,
                                                        color: colors.ink,
                                                      ),
                                                ),
                                                const SizedBox(height: 1),
                                                Text(
                                                  subtitle,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: colors.inkMuted,
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    if (isActive)
                                      IconButton(
                                        key: const Key('bottom-player-rewind'),
                                        visualDensity: VisualDensity.compact,
                                        iconSize: 24,
                                        tooltip:
                                            'Rewind ${settings.skipBackSeconds}s',
                                        onPressed: player.skipBackward,
                                        icon: SkipIcon(
                                          seconds: settings.skipBackSeconds,
                                          forward: false,
                                          size: 24,
                                        ),
                                      ),
                                    IconButton.filled(
                                      key: const Key(
                                        'bottom-player-play-pause',
                                      ),
                                      tooltip: isActive && player.isPlaying
                                          ? 'Pause'
                                          : 'Play',
                                      style: IconButton.styleFrom(
                                        minimumSize: const Size.square(44),
                                        fixedSize: const Size.square(44),
                                        padding: EdgeInsets.zero,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            ChapterRadius.md,
                                          ),
                                        ),
                                      ),
                                      onPressed: onPlayPauseTap,
                                      icon: isActive && player.isLoading
                                          ? SizedBox.square(
                                              key: const Key(
                                                'bottom-player-loading',
                                              ),
                                              dimension: 20,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.5,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onPrimary,
                                              ),
                                            )
                                          : Icon(
                                              isActive && player.isPlaying
                                                  ? Icons.pause_rounded
                                                  : Icons.play_arrow_rounded,
                                            ),
                                    ),
                                    if (isActive)
                                      IconButton(
                                        key: const Key('bottom-player-forward'),
                                        visualDensity: VisualDensity.compact,
                                        iconSize: 24,
                                        tooltip:
                                            'Forward ${settings.skipForwardSeconds}s',
                                        onPressed: player.skipForward,
                                        icon: SkipIcon(
                                          seconds: settings.skipForwardSeconds,
                                          forward: true,
                                          size: 24,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CoverBackdropImage extends StatelessWidget {
  const _CoverBackdropImage({this.coverUrl, this.coverFilePath});

  final String? coverUrl;
  final String? coverFilePath;

  Widget _localImage() {
    final path = coverFilePath;
    if (path == null) return const SizedBox.shrink();
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = coverUrl;
    if (url != null) {
      return Image.network(
        url,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _localImage(),
      );
    }
    return _localImage();
  }
}
