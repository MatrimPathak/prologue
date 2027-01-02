import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../utils/duration_format.dart';
import 'chapter_components.dart';

/// How strongly a day is coloured: 0 none, 1–4 by time.
int activityLevel(int seconds) => switch (seconds) {
  <= 0 => 0,
  < 15 * 60 => 1,
  < 30 * 60 => 2,
  < 60 * 60 => 3,
  _ => 4,
};

/// The run of days, the longest one, and this week's days.
class StreakCard extends StatelessWidget {
  const StreakCard({
    required this.current,
    required this.longest,
    required this.today,
    required this.isActive,
    super.key,
  });

  final int current;
  final int longest;
  final DateTime today;
  final bool Function(DateTime day) isActive;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final text = Theme.of(context).textTheme;
    final monday = DateTime(
      today.year,
      today.month,
      today.day - (today.weekday - 1),
    );
    final todayDone = isActive(today);
    return ChapterCard(
      color: colors.accent,
      borderColor: colors.accent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.local_fire_department_rounded,
                size: 40,
                color: colors.onAccent,
              ),
              const SizedBox(width: ChapterSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      current == 1
                          ? '1 day in a row'
                          : '$current days in a row',
                      style: text.headlineMedium?.copyWith(
                        color: colors.onAccent,
                      ),
                    ),
                    Text(
                      [
                        'Longest: ${longest == 1 ? '1 day' : '$longest days'}',
                        if (!todayDone && current > 0)
                          'listen today to keep it going',
                      ].join(' · '),
                      style: text.bodySmall?.copyWith(color: colors.onAccent),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: ChapterSpacing.lg),
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: _WeekDay(
                    day: DateTime(monday.year, monday.month, monday.day + i),
                    today: today,
                    isActive: isActive,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Home's This week, as in Chapter: the time listened on each day since
/// Monday, and the run of days.
class WeekCard extends StatelessWidget {
  const WeekCard({
    required this.today,
    required this.streak,
    required this.secondsOn,
    required this.onOpen,
    super.key,
  });

  final DateTime today;
  final int streak;
  final int Function(DateTime day) secondsOn;

  /// Opens Insights.
  final VoidCallback onOpen;

  static const _barArea = 72.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final text = Theme.of(context).textTheme;
    final days = [
      for (var i = 0; i < DateTime.daysPerWeek; i++)
        DateTime(today.year, today.month, today.day - (today.weekday - 1) + i),
    ];
    final seconds = [for (final d in days) secondsOn(d)];
    final most = seconds.fold(0, math.max);
    final total = seconds.fold(0, (a, b) => a + b);

    Widget bar(int i) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          key: ValueKey('week-bar-$i'),
          height: seconds[i] == 0
              ? ChapterSpacing.xs
              : ChapterSpacing.xs +
                    (_barArea - ChapterSpacing.xs) * seconds[i] / most,
          decoration: BoxDecoration(
            color: DateUtils.isSameDay(days[i], today)
                ? colors.highlight
                : seconds[i] == 0
                ? colors.surfaceMuted
                : colors.accent,
            borderRadius: BorderRadius.circular(ChapterRadius.cover),
          ),
        ),
        const SizedBox(height: ChapterSpacing.xs),
        Text(
          DateFormat.E().format(days[i]).substring(0, 1),
          style: text.labelSmall,
        ),
      ],
    );

    return ChapterCard(
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The streak goes below when large text leaves no room beside it.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: ChapterSpacing.sm,
            runSpacing: ChapterSpacing.xs,
            children: [
              Text('This week', style: text.headlineSmall),
              if (streak > 0)
                ChapterPill(
                  label: '$streak-day streak',
                  icon: Icons.local_fire_department_outlined,
                  tone: ChapterPillTone.highlight,
                  sidePadding: ChapterSpacing.sm + ChapterSpacing.xxs,
                ),
            ],
          ),
          Text(
            '${total == 0 ? '0m' : formatHumanDuration(Duration(seconds: total))} '
            'listened this week',
            style: text.bodySmall?.copyWith(color: colors.inkMuted),
          ),
          const SizedBox(height: ChapterSpacing.lg),
          // The words above say it all for screen readers.
          ExcludeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < days.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: ChapterSpacing.xs,
                      ),
                      child: bar(i),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: ChapterSpacing.sm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              key: const Key('see-stats'),
              icon: const Icon(Icons.insights_rounded),
              label: const Text('See your stats'),
              onPressed: onOpen,
            ),
          ),
        ],
      ),
    );
  }
}

class _WeekDay extends StatelessWidget {
  const _WeekDay({
    required this.day,
    required this.today,
    required this.isActive,
  });

  final DateTime day;
  final DateTime today;
  final bool Function(DateTime day) isActive;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final done = isActive(day);
    final isToday = DateUtils.isSameDay(day, today);
    return Semantics(
      label:
          '${DateFormat.EEEE().format(day)}: ${done ? 'listened' : 'no listening'}',
      excludeSemantics: true,
      child: Column(
        children: [
          Text(
            DateFormat.E().format(day).substring(0, 1),
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: colors.onAccent),
          ),
          const SizedBox(height: ChapterSpacing.xs),
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done ? colors.onAccent : null,
              border: Border.all(
                color: colors.onAccent.withValues(
                  alpha: done || isToday ? 1 : 0.35,
                ),
                width: isToday ? 2 : 1,
              ),
            ),
            child: done
                ? Icon(Icons.check_rounded, size: 16, color: colors.accent)
                : null,
          ),
        ],
      ),
    );
  }
}

/// Every day of a year, a column per week, deeper with more time. Tap a day
/// for its figure.
class YearHeatmap extends StatefulWidget {
  const YearHeatmap({
    required this.year,
    required this.today,
    required this.levelOf,
    required this.describe,
    super.key,
  });

  final int year;
  final DateTime today;
  final int Function(DateTime day) levelOf;
  final String Function(DateTime day) describe;

  @override
  State<YearHeatmap> createState() => _YearHeatmapState();
}

class _YearHeatmapState extends State<YearHeatmap> {
  static const _cell = 13.0;
  static const _step = 16.0;
  static const _top = 18.0;

  final _scroll = ScrollController();
  DateTime? _selected;

  DateTime get _first => DateTime(widget.year);
  int get _lead => _first.weekday - 1;
  int get _days => DateTime(widget.year + 1).difference(_first).inHours ~/ 24;
  int get _weeks => ((_lead + _days) / 7).ceil();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _showRecent());
  }

  @override
  void didUpdateWidget(YearHeatmap old) {
    super.didUpdateWidget(old);
    if (old.year != widget.year) {
      _selected = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _showRecent());
    }
  }

  /// Opens on today, or on the start of a past year.
  void _showRecent() {
    if (!_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    if (widget.year != widget.today.year) return _scroll.jumpTo(0);
    final week = (_lead + _dayOfYear(widget.today)) ~/ 7;
    _scroll.jumpTo(
      ((week + 2) * _step - _scroll.position.viewportDimension).clamp(0, max),
    );
  }

  static int _dayOfYear(DateTime d) => DateTime.utc(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime.utc(d.year)).inDays;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _tap(Offset at) {
    final week = at.dx ~/ _step;
    final row = (at.dy - _top) ~/ _step;
    final index = week * 7 + row - _lead;
    if (at.dy < _top || row > 6 || index < 0 || index >= _days) return;
    final day = DateTime(widget.year, 1, 1 + index);
    if (day.isAfter(widget.today)) return;
    setState(() => _selected = day == _selected ? null : day);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final text = Theme.of(context).textTheme;
    final shades = [
      colors.surfaceMuted,
      for (var i = 0; i < 4; i++)
        Color.lerp(colors.accentSoft, colors.accent, i / 3)!,
    ];
    final selected = _selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: Semantics(
            label: 'Every day of ${widget.year}, darker with more time',
            child: GestureDetector(
              key: const Key('year-heatmap'),
              onTapUp: (d) => _tap(d.localPosition),
              child: CustomPaint(
                size: Size(_weeks * _step, _top + 7 * _step),
                painter: _HeatmapPainter(
                  year: widget.year,
                  lead: _lead,
                  levels: [
                    for (var i = 0; i < _days; i++)
                      switch (DateTime(widget.year, 1, 1 + i)) {
                        final d when d.isAfter(widget.today) => -1,
                        final d => widget.levelOf(d),
                      },
                  ],
                  shades: shades,
                  selected: selected == null ? null : _dayOfYear(selected),
                  selectedColor: colors.highlight,
                  labels: text.labelSmall!.copyWith(color: colors.inkMuted),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: ChapterSpacing.sm),
        Row(
          children: [
            Expanded(
              child: Text(
                selected == null
                    ? 'Tap a day to see it'
                    : widget.describe(selected),
                key: const Key('heatmap-detail'),
                style: text.bodySmall?.copyWith(color: colors.inkMuted),
              ),
            ),
            ExcludeSemantics(
              child: Row(
                children: [
                  Text('Less ', style: text.labelSmall),
                  for (final c in shades)
                    Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      decoration: BoxDecoration(
                        color: c,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  Text(' More', style: text.labelSmall),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _HeatmapPainter extends CustomPainter {
  _HeatmapPainter({
    required this.year,
    required this.lead,
    required this.levels,
    required this.shades,
    required this.selected,
    required this.selectedColor,
    required this.labels,
  });

  final int year;
  final int lead;

  /// Per day; -1 for a day still to come.
  final List<int> levels;
  final List<Color> shades;
  final int? selected;
  final Color selectedColor;
  final TextStyle labels;

  static const _cell = _YearHeatmapState._cell;
  static const _step = _YearHeatmapState._step;
  static const _top = _YearHeatmapState._top;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < levels.length; i++) {
      final slot = lead + i;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          (slot ~/ 7) * _step,
          _top + (slot % 7) * _step,
          _cell,
          _cell,
        ),
        const Radius.circular(3),
      );
      final level = levels[i];
      canvas.drawRRect(
        rect,
        Paint()
          ..color = level < 0
              ? shades.first.withValues(alpha: 0.35)
              : shades[level],
      );
      if (i == selected) {
        canvas.drawRRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = selectedColor,
        );
      }
    }
    for (var m = 1; m <= 12; m++) {
      final day = DateTime.utc(year, m).difference(DateTime.utc(year)).inDays;
      TextPainter(
          text: TextSpan(
            text: DateFormat.MMM().format(DateTime(year, m)),
            style: labels,
          ),
          textDirection: TextDirection.ltr,
        )
        ..layout()
        ..paint(canvas, Offset(((lead + day) / 7).ceil() * _step, 0));
    }
  }

  @override
  bool shouldRepaint(_HeatmapPainter old) => true;
}

/// Rounded bars with the biggest one picked out. Tap one for its figure.
class InsightBars extends StatefulWidget {
  const InsightBars({
    required this.values,
    required this.labels,
    required this.describe,
    super.key,
    this.height = 110,
  });

  final List<int> values;
  final List<String> labels;

  /// The figure behind bar `i`, spoken and shown when tapped.
  final String Function(int i) describe;
  final double height;

  @override
  State<InsightBars> createState() => _InsightBarsState();
}

class _InsightBarsState extends State<InsightBars> {
  int? _selected;

  @override
  void didUpdateWidget(InsightBars old) {
    super.didUpdateWidget(old);
    if (_selected != null && _selected! >= widget.values.length) {
      _selected = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final text = Theme.of(context).textTheme;
    final top = widget.values.fold(0, math.max);
    final best = top == 0 ? -1 : widget.values.indexOf(top);
    final shown = _selected ?? best;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          shown < 0 ? 'Nothing yet' : widget.describe(shown),
          style: text.titleSmall,
        ),
        const SizedBox(height: ChapterSpacing.md),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < widget.values.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  label: widget.describe(i),
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: () =>
                        setState(() => _selected = _selected == i ? null : i),
                    borderRadius: BorderRadius.circular(ChapterRadius.sm),
                    child: Column(
                      children: [
                        SizedBox(
                          height: widget.height,
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: AnimatedContainer(
                              duration: ChapterMotion.normal,
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              height: top == 0
                                  ? 4
                                  : math.max(
                                      4,
                                      widget.values[i] / top * widget.height,
                                    ),
                              decoration: BoxDecoration(
                                color: widget.values[i] == 0
                                    ? colors.surfaceMuted
                                    : i == shown
                                    ? colors.accent
                                    : colors.accentSoft,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: ChapterSpacing.xs),
                        Text(
                          widget.labels[i],
                          maxLines: 1,
                          style: text.labelSmall?.copyWith(
                            color: i == shown ? colors.ink : colors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// A named amount with a bar as long as its share of the biggest.
class InsightShareRow extends StatelessWidget {
  const InsightShareRow({
    required this.label,
    required this.value,
    required this.fraction,
    super.key,
    this.icon,
    this.highlighted = false,
  });

  final String label;
  final String value;
  final double fraction;
  final IconData? icon;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ChapterSpacing.sm),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 20,
              color: highlighted ? colors.accent : colors.inkMuted,
            ),
            const SizedBox(width: ChapterSpacing.md),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: ChapterSpacing.sm),
                    Text(
                      value,
                      style: text.bodySmall?.copyWith(color: colors.inkMuted),
                    ),
                  ],
                ),
                const SizedBox(height: ChapterSpacing.xs),
                ChapterProgressBar(
                  fraction: fraction,
                  color: highlighted
                      ? colors.accent
                      : colors.accent.withValues(alpha: 0.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
