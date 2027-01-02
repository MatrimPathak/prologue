import '../models/audio_parts.dart';

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../models/audiobook.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';
import '../utils/duration_format.dart';
import 'book_cover.dart';

@immutable
class ChapterNavItem {
  const ChapterNavItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Bottom navigation bar matching Chapter's hairline + terracotta indicator.
class ChapterNavBar extends StatelessWidget {
  const ChapterNavBar({
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    super.key,
  });

  final List<ChapterNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.line)),
      ),
      child: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelected,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          for (var i = 0; i < items.length; i++)
            NavigationDestination(
              label: items[i].label,
              icon: Icon(items[i].icon),
              selectedIcon: Icon(items[i].selectedIcon),
            ),
        ],
      ),
    );
  }
}

/// Paper-white raised card with hairline and subtle warm shadow in light mode.
class ChapterCard extends StatelessWidget {
  const ChapterCard({
    required this.child,
    super.key,
    this.padding = const EdgeInsets.all(ChapterSpacing.lg),
    this.onTap,
    this.color,
    this.borderColor,
    this.borderWidth = 1,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;
  final double borderWidth;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(ChapterRadius.lg);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: isDark ? null : ChapterShadows.card,
      ),
      child: Material(
        color: color ?? (isDark ? colors.surface : colors.surfaceRaised),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: borderColor ?? colors.line.withValues(alpha: 0.5),
            width: borderWidth,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Editorial serif section header matching Chapter's section headings.
class ChapterSectionHeader extends StatelessWidget {
  const ChapterSectionHeader({
    required this.title,
    super.key,
    this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: textTheme.headlineMedium),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: textTheme.bodySmall?.copyWith(color: colors.inkMuted),
                ),
            ],
          ),
        ),
        if (actionLabel != null && onAction != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(foregroundColor: colors.highlight),
            child: Text(actionLabel!),
          ),
      ],
    );
  }
}

/// Thin linear progress bar matching Chapter's progress bar.
class ChapterProgressBar extends StatelessWidget {
  const ChapterProgressBar({
    required this.fraction,
    super.key,
    this.height = 6,
    this.color,
  });

  final double fraction;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final value = fraction.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(ChapterRadius.pill),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: colors.surfaceMuted),
            FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: value,
              child: ColoredBox(color: color ?? colors.accent),
            ),
          ],
        ),
      ),
    );
  }
}

/// Circular progress ring matching Chapter's timer/goal ring.
/// How far a chapter has been heard: "12:34 / 30:00 • 42%" over a bar. Muted
/// for one left partway, in colour for the one being listened to.
class ChapterPlaceProgress extends StatelessWidget {
  const ChapterPlaceProgress({
    super.key,
    required this.heard,
    required this.length,
    this.color,
  });

  final Duration heard;
  final Duration length;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final muted = context.chapterColors.inkMuted;
    final fraction = (heard.inMilliseconds / length.inMilliseconds).clamp(
      0.0,
      1.0,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${formatClockDuration(heard)} / ${formatClockDuration(length)} • ${(fraction * 100).round()}%',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: color ?? muted),
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(ChapterRadius.pill),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 4,
              color: color == null ? muted : null,
            ),
          ),
        ],
      ),
    );
  }
}

class ChapterProgressRing extends StatelessWidget {
  const ChapterProgressRing({
    required this.fraction,
    super.key,
    this.size = 64,
    this.strokeWidth = 5,
    this.center,
    this.color,
  });

  final double fraction;
  final double size;
  final double strokeWidth;
  final Widget? center;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final value = fraction.clamp(0.0, 1.0);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RingPainter(
          fraction: value,
          strokeWidth: strokeWidth,
          trackColor: colors.surfaceMuted,
          fillColor: color ?? colors.accent,
        ),
        child: center == null ? null : Center(child: center),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.fraction,
    required this.strokeWidth,
    required this.trackColor,
    required this.fillColor,
  });

  final double fraction;
  final double strokeWidth;
  final Color trackColor;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final track = Paint()
      ..color = trackColor
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, radius, track);
    if (fraction > 0) {
      final fill = Paint()
        ..color = fillColor
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        math.pi * 2 * fraction,
        false,
        fill,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction ||
      old.strokeWidth != strokeWidth ||
      old.trackColor != trackColor ||
      old.fillColor != fillColor;
}

enum ChapterPillTone { neutral, accent, highlight }

/// Rounded status pill matching Chapter's `ChapterPill`.
class ChapterPill extends StatelessWidget {
  const ChapterPill({
    required this.label,
    this.icon,
    this.tone = ChapterPillTone.neutral,
    this.sidePadding = ChapterSpacing.md,
    super.key,
  });

  final String label;
  final IconData? icon;
  final ChapterPillTone tone;
  final double sidePadding;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final (bg, fg) = switch (tone) {
      ChapterPillTone.neutral => (colors.surfaceMuted, colors.inkMuted),
      ChapterPillTone.accent => (colors.accentSoft, colors.accent),
      ChapterPillTone.highlight => (
        colors.highlightSoft,
        colors.onHighlightSoft,
      ),
    };
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: sidePadding,
        vertical: ChapterSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(ChapterRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: tone == ChapterPillTone.neutral ? colors.ink : fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Stat tile matching Chapter's Insights / Profile stat cards.
class ChapterStatTile extends StatelessWidget {
  const ChapterStatTile({
    required this.value,
    required this.label,
    super.key,
    this.caption,
  });

  final String value;
  final String label;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.chapterColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: textTheme.displaySmall),
        Text(
          label,
          textAlign: TextAlign.center,
          style: textTheme.bodySmall?.copyWith(color: colors.inkMuted),
        ),
        if (caption != null)
          Text(
            caption!,
            textAlign: TextAlign.center,
            style: textTheme.labelSmall?.copyWith(color: colors.inkMuted),
          ),
      ],
    );
  }
}

/// Blurred audiobook cover backdrop matching Chapter's `CoverBackdrop`.
class AudiobookCoverBackdrop extends StatelessWidget {
  const AudiobookCoverBackdrop({
    required this.book,
    required this.builder,
    super.key,
    this.backdropKey,
  });

  final Audiobook book;
  final Widget Function(BuildContext context, {required bool backdrop}) builder;
  final Key? backdropKey;

  @override
  Widget build(BuildContext context) {
    ImageProvider? provider;
    if (book.coverPath != null && File(book.coverPath!).existsSync()) {
      provider = FileImage(File(book.coverPath!));
    } else if (book.displayCoverUrl != null &&
        book.displayCoverUrl!.isNotEmpty) {
      provider = NetworkImage(book.displayCoverUrl!);
    }
    if (provider == null) return builder(context, backdrop: false);

    final colors = context.chapterColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ClipRRect(
      key: backdropKey,
      borderRadius: BorderRadius.circular(ChapterRadius.lg),
      child: Stack(
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: 28,
                  sigmaY: 28,
                  tileMode: TileMode.decal,
                ),
                child: Image(
                  image: provider,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: ColoredBox(
              color: (isDark ? colors.surface : colors.surfaceRaised)
                  .withValues(alpha: 0.72),
            ),
          ),
          builder(context, backdrop: true),
        ],
      ),
    );
  }
}

/// Single-line title that loops smoothly when wider than its row, matching
/// Chapter's `_MarqueeTitle` in `ReadingNowCard`.
class MarqueeTitle extends StatefulWidget {
  const MarqueeTitle(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  State<MarqueeTitle> createState() => _MarqueeTitleState();
}

class _MarqueeTitleState extends State<MarqueeTitle>
    with SingleTickerProviderStateMixin {
  static const double _gap = 48;
  static const double _pxPerSecond = 34;
  static const Duration _pause = Duration(milliseconds: 1600);

  late final AnimationController _controller = AnimationController(vsync: this);
  double _textWidth = 0;
  double _maxWidth = 0;
  double _lineHeight = 0;
  bool _shouldScroll = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _syncAnimation(bool animate) {
    if (!animate) {
      if (_controller.isAnimating || _controller.value != 0) {
        _controller
          ..stop()
          ..value = 0;
      }
      return;
    }
    final distance = _textWidth + _gap;
    final scrollMs = ((distance / _pxPerSecond) * 1000).round().clamp(
      1500,
      30000,
    );
    final total = _pause + Duration(milliseconds: scrollMs);
    if (_controller.duration != total) {
      _controller.duration = total;
      unawaited(_controller.repeat());
    } else if (!_controller.isAnimating) {
      unawaited(_controller.repeat());
    }
  }

  void _measureAfterLayout(
    TextStyle effectiveStyle,
    TextScaler textScaler,
    TextDirection dir,
  ) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final renderObj = context.findRenderObject();
      if (renderObj is! RenderBox || !renderObj.hasSize) return;
      final availableWidth = renderObj.size.width;
      if (!availableWidth.isFinite || availableWidth <= 0) return;

      final painter = TextPainter(
        text: TextSpan(text: widget.text, style: effectiveStyle),
        maxLines: 1,
        textDirection: dir,
        textScaler: textScaler,
      )..layout();

      final disableAnimations = MediaQuery.disableAnimationsOf(context);
      final overflows =
          painter.width > availableWidth + 1 && !disableAnimations;
      final changed =
          (painter.width - _textWidth).abs() > 0.5 ||
          (availableWidth - _maxWidth).abs() > 0.5 ||
          (painter.height - _lineHeight).abs() > 0.5 ||
          overflows != _shouldScroll;

      _textWidth = painter.width;
      _maxWidth = availableWidth;
      _lineHeight = painter.height;
      _syncAnimation(overflows);

      if (changed) {
        setState(() => _shouldScroll = overflows);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style
        .merge(widget.style);
    final dir = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    _measureAfterLayout(effectiveStyle, textScaler, dir);

    if (!_shouldScroll || _maxWidth <= 0 || _lineHeight <= 0) {
      return SizedBox(
        width: double.infinity,
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: widget.style,
        ),
      );
    }

    final distance = _textWidth + _gap;
    final totalMs = (_pause.inMilliseconds + (distance / _pxPerSecond) * 1000)
        .clamp(1, 60000);
    final pauseWeight = _pause.inMilliseconds / totalMs;
    final scrollWeight = (1.0 - pauseWeight).clamp(0.05, 0.99);

    final offsetAnim = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0), weight: pauseWeight),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0, end: distance),
        weight: scrollWeight,
      ),
    ]).animate(_controller);

    return Semantics(
      label: widget.text,
      child: ClipRect(
        child: ShaderMask(
          shaderCallback: (bounds) {
            final fade = (_maxWidth > 0 ? 14 / _maxWidth : 0.06).clamp(
              0.02,
              0.12,
            );
            return LinearGradient(
              colors: const [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
              stops: [0.0, fade, 1.0 - fade, 1.0],
            ).createShader(bounds);
          },
          blendMode: BlendMode.dstIn,
          child: AnimatedBuilder(
            animation: offsetAnim,
            builder: (context, child) {
              final dx = offsetAnim.value;
              return SizedBox(
                width: _maxWidth,
                height: _lineHeight,
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerStart,
                  maxWidth: double.infinity,
                  child: Transform.translate(
                    offset: Offset(-dx, 0),
                    child: child,
                  ),
                ),
              );
            },
            child: ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.text,
                    maxLines: 1,
                    softWrap: false,
                    style: widget.style,
                  ),
                  const SizedBox(width: _gap),
                  Text(
                    widget.text,
                    maxLines: 1,
                    softWrap: false,
                    style: widget.style,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One recording of a book on [ContinueListeningCard]: who reads it, how far
/// of how long ("5h15m/10h30m"), and its share.
typedef EditionProgress = ({String label, String? detail, double fraction});

/// Each recording's own progress, as Chapter's card lists editions.
class _EditionList extends StatelessWidget {
  const _EditionList({required this.editions});

  final List<EditionProgress> editions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      key: const Key('continue-listening-editions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Editions', style: text.labelLarge),
        for (final e in editions)
          Padding(
            padding: const EdgeInsets.only(top: ChapterSpacing.sm),
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          e.detail == null
                              ? e.label
                              : '${e.label} (${e.detail})',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall,
                        ),
                      ),
                      const SizedBox(width: ChapterSpacing.sm),
                      Text(
                        '${(e.fraction * 100).round()}%',
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: ChapterSpacing.xxs),
                  ExcludeSemantics(
                    child: ChapterProgressBar(fraction: e.fraction, height: 4),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Editorial Continue Listening hero card matching Chapter's `ContinueReadingCard`.
class ContinueListeningCard extends StatelessWidget {
  const ContinueListeningCard({
    required this.book,
    required this.isPlaying,
    required this.onTap,
    required this.onTogglePlay,
    required this.onSecondary,
    super.key,
    this.positionOverride,
    this.durationOverride,
    this.chapterTitle,
    this.whole,
    this.editions = const [],
  });

  /// Each recording under way, under the overall bar (which shows the
  /// furthest), as on Chapter's card. Empty hides the list.
  final List<EditionProgress> editions;

  /// For a book split across several files: progress over all of them.
  final BookProgress? whole;

  final Audiobook book;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback onTogglePlay;
  final VoidCallback onSecondary;
  final Duration? positionOverride;
  final Duration? durationOverride;
  final String? chapterTitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final total = durationOverride ?? book.effectiveDuration;
    final pos = positionOverride ?? book.position;
    final ownFraction = book.progressAt(pos, total: total);
    final split = whole;
    final remaining = split != null
        ? split.remaining
        : book.remainingWith(
            positionOverride: pos,
            totalDurationOverride: total,
          );
    final fraction = split != null ? split.fraction : ownFraction;
    final pct = (fraction * 100).round();

    const coverWidth = 96.0;
    return AudiobookCoverBackdrop(
      backdropKey: const Key('continue-listening-backdrop'),
      book: book,
      builder: (context, {required backdrop}) => ChapterCard(
        onTap: onTap,
        color: backdrop ? Colors.transparent : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: coverWidth,
                  child: BookCover(
                    book: book,
                    size: coverWidth,
                    borderRadius: ChapterRadius.cover,
                  ),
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
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontFamily: ChapterTypography.serif,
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
                      if (chapterTitle != null && chapterTitle!.isNotEmpty) ...[
                        const SizedBox(height: ChapterSpacing.xs),
                        ChapterPill(
                          label: chapterTitle!,
                          icon: Icons.graphic_eq_rounded,
                        ),
                      ],
                      const SizedBox(height: ChapterSpacing.lg),
                      ChapterProgressBar(fraction: fraction),
                      const SizedBox(height: ChapterSpacing.xs),
                      Text(
                        // Each recording has its own time left.
                        editions.isNotEmpty
                            ? '$pct%'
                            : remaining != null && remaining > Duration.zero
                            ? '$pct% · ${formatHumanDuration(remaining)} left'
                            : '$pct% completed',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.inkMuted,
                        ),
                      ),
                      if (editions.isNotEmpty) ...[
                        const SizedBox(height: ChapterSpacing.md),
                        _EditionList(editions: editions),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: ChapterSpacing.lg),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onTogglePlay,
                      icon: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      label: Text(isPlaying ? 'Pause' : 'Listen'),
                    ),
                  ),
                  const SizedBox(width: ChapterSpacing.sm),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onSecondary,
                      child: const Text('Details'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Empty state matching Chapter's centered editorial EmptyState.
class ChapterEmptyState extends StatelessWidget {
  const ChapterEmptyState({
    required this.icon,
    required this.title,
    required this.body,
    super.key,
    this.actionLabel,
    this.onAction,
    this.extraActions = const [],
  });

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;
  final List<Widget> extraActions;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.chapterColors;
    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.all(ChapterSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 48, color: colors.inkMuted),
                const SizedBox(height: ChapterSpacing.lg),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: textTheme.headlineMedium?.copyWith(
                    fontFamily: ChapterTypography.serif,
                  ),
                ),
                const SizedBox(height: ChapterSpacing.sm),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
                ),
                if (actionLabel != null && onAction != null) ...[
                  const SizedBox(height: ChapterSpacing.xl),
                  FilledButton(onPressed: onAction, child: Text(actionLabel!)),
                ],
                for (final extra in extraActions) ...[
                  const SizedBox(height: ChapterSpacing.sm),
                  extra,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
