import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/audiobook.dart';
import '../services/listening_stats.dart';
import '../state/library_controller.dart';
import '../state/stats_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../utils/duration_format.dart';
import '../widgets/book_cover.dart';
import '../widgets/chapter_components.dart';
import '../widgets/insight_charts.dart';
import 'book_detail_screen.dart';

/// Listening only: streaks, the year day by day, habits and finished books.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key, this.now});

  /// Today, for tests.
  final DateTime? now;

  static Future<void> open(BuildContext context) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const InsightsScreen()));

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  int? _year;
  bool _showBooks = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<StatsController>().refresh());
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StatsController>();
    final stats = controller.stats;
    return Scaffold(
      appBar: AppBar(title: const Text('Insights')),
      body: !controller.isLoaded || (stats.isEmpty && controller.isRefreshing)
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: controller.refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(
                  ChapterSpacing.gutter,
                  ChapterSpacing.sm,
                  ChapterSpacing.gutter,
                  ChapterSpacing.xxxl,
                ),
                children: [
                  if (controller.error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: ChapterSpacing.md),
                      child: Text(
                        controller.error!,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  if (stats.isEmpty)
                    const InsightsMessage(
                      icon: Icons.insights_outlined,
                      title: 'Nothing here yet',
                      body: 'Your listening shows up here once you play an audiobook.',
                    )
                  else
                    ..._sections(context, stats),
                ],
              ),
            ),
    );
  }

  List<Widget> _sections(BuildContext context, ListeningStats stats) {
    final library = context.read<LibraryController>();
    final text = Theme.of(context).textTheme;
    final colors = context.chapterColors;
    final now = widget.now ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final year = _year ?? now.year;
    final from = '$year-01-01';
    final to = '$year-12-31';
    final streaks = stats.streaks(dayKey(today));
    final total = stats.seconds(from: from, to: to);
    final days = stats.daysListened(from: from, to: to);
    final finished = stats.finishedIn(from: from, to: to);
    final average = stats.averageSessionSeconds(from: from, to: to);
    final weekdays = stats.weekdaySeconds(from: from, to: to);
    final parts = stats.dayParts(from: from, to: to);
    final daysToFinish = stats.averageDaysToFinish(from: from, to: to);
    final monthly = _showBooks
        ? stats.monthlyFinishes(year)
        : stats.monthlySeconds(year);
    String time(int seconds) =>
        seconds == 0 ? '0m' : formatHumanDuration(Duration(seconds: seconds));

    Audiobook? bookOf({String? bookId, required String workId}) =>
        (bookId == null ? null : library.findById(bookId)) ??
        library.findByWorkId(workId) ??
        library.chapterBooks
            .where((b) => b.workId == workId)
            .map(
              (b) => Audiobook(
                id: '',
                filePath: '',
                fileName: '',
                fileSizeBytes: 0,
                title: b.title,
                chapterMatch: b,
              ),
            )
            .firstOrNull;
    Audiobook? ofSession(SessionRecord s) =>
        bookOf(bookId: s.bookId, workId: s.workId);

    final books = stats.ranked(
      (s) => [?ofSession(s)?.displayTitle],
      from: from,
      to: to,
    );
    final authors = stats.ranked(
      (s) => [?ofSession(s)?.displayAuthor],
      from: from,
      to: to,
    );
    final narrators = stats.ranked(
      (s) => [?ofSession(s)?.displayNarrator],
      from: from,
      to: to,
    );

    Widget ranking(List<MapEntry<String, int>> items) => ChapterCard(
      child: Column(
        children: [
          for (final (i, e) in items.indexed)
            InsightShareRow(
              label: e.key,
              value: time(e.value),
              fraction: e.value / items.first.value,
              highlighted: i == 0,
            ),
        ],
      ),
    );
    Widget heading(String title) => Padding(
      padding: const EdgeInsets.only(
        top: ChapterSpacing.xl,
        bottom: ChapterSpacing.sm,
      ),
      child: ChapterSectionHeader(title: title),
    );
    const notEnough = ChapterCard(
      child: Text('Listen a few more times to see this.'),
    );

    final (thisMonth, lastMonth) = _monthSoFar(stats, today);
    final (thisYear, lastYear) = _yearSoFar(stats, today);

    return [
      StreakCard(
        current: streaks.current,
        longest: streaks.longest,
        today: today,
        isActive: (d) => stats.secondsOn(dayKey(d)) > 0,
      ),
      const SizedBox(height: ChapterSpacing.lg),
      Row(
        children: [
          IconButton(
            tooltip: 'Previous year',
            icon: const Icon(Icons.chevron_left_rounded),
            onPressed: stats.years.any((y) => y < year)
                ? () => setState(() => _year = year - 1)
                : null,
          ),
          Expanded(
            child: Text(
              '$year',
              textAlign: TextAlign.center,
              style: text.titleLarge,
            ),
          ),
          IconButton(
            tooltip: 'Next year',
            icon: const Icon(Icons.chevron_right_rounded),
            onPressed: year < now.year
                ? () => setState(() => _year = year + 1)
                : null,
          ),
        ],
      ),
      ChapterCard(
        child: Row(
          children: [
            Expanded(
              child: ChapterStatTile(
                // Whole hours once there are many: the tile is narrow.
                value: total >= 36000 ? '${total ~/ 3600}h' : time(total),
                label: 'Listened',
              ),
            ),
            const SizedBox(width: ChapterSpacing.sm),
            Expanded(
              child: ChapterStatTile(
                value: '${finished.length}',
                label: 'Finished',
              ),
            ),
            const SizedBox(width: ChapterSpacing.sm),
            Expanded(
              child: ChapterStatTile(value: '$days', label: 'Days'),
            ),
          ],
        ),
      ),
      heading('Day by day'),
      ChapterCard(
        child: YearHeatmap(
          year: year,
          today: today,
          levelOf: (d) => activityLevel(stats.secondsOn(dayKey(d))),
          describe: (d) {
            final seconds = stats.secondsOn(dayKey(d));
            return '${DateFormat.MMMEd().format(d)}: '
                '${seconds == 0 ? 'no listening' : time(seconds)}';
          },
        ),
      ),
      heading('By month'),
      ChapterCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Time')),
                ButtonSegment(value: true, label: Text('Books finished')),
              ],
              selected: {_showBooks},
              onSelectionChanged: (s) => setState(() => _showBooks = s.first),
            ),
            const SizedBox(height: ChapterSpacing.lg),
            InsightBars(
              key: ValueKey((year, _showBooks)),
              values: monthly,
              labels: [
                for (var m = 1; m <= 12; m++)
                  DateFormat.MMM().format(DateTime(year, m)).substring(0, 1),
              ],
              describe: (i) =>
                  '${DateFormat.MMMM().format(DateTime(year, i + 1))}: '
                  '${_showBooks ? _books(monthly[i]) : time(monthly[i])}',
            ),
          ],
        ),
      ),
      if (year == now.year) ...[
        heading('Compared with before'),
        ChapterCard(
          child: Column(
            children: [
              _Comparison(
                label: DateFormat.MMMM().format(today),
                now: thisMonth,
                before: lastMonth,
                than: 'by this day last month',
              ),
              const Divider(height: ChapterSpacing.xl),
              _Comparison(
                label: '$year',
                now: thisYear,
                before: lastYear,
                than: 'by this day last year',
              ),
            ],
          ),
        ),
      ],
      heading('When you listen'),
      if (parts == null)
        notEnough
      else
        ChapterCard(
          child: _DayParts(parts: parts, time: time),
        ),
      heading('Days of the week'),
      if (weekdays == null)
        notEnough
      else
        ChapterCard(
          child: InsightBars(
            key: ValueKey(year),
            values: weekdays,
            labels: const ['M', 'T', 'W', 'T', 'F', 'S', 'S'],
            // 1 January 2024 was a Monday.
            describe: (i) =>
                '${DateFormat.EEEE().format(DateTime(2024, 1, 1 + i))}: '
                '${time(weekdays[i])}',
          ),
        ),
      heading('Finished'),
      ChapterCard(
        child: finished.isEmpty
            ? Text('No audiobooks finished in $year.')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      _books(finished.length),
                      if (daysToFinish != null)
                        'about ${_days(daysToFinish)} each',
                    ].join(' · '),
                    style: text.titleSmall,
                  ),
                  const SizedBox(height: ChapterSpacing.md),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: ChapterSpacing.md,
                      children: [
                        for (final f in finished)
                          if (bookOf(bookId: f.bookId, workId: f.workId)
                              case final book?)
                            _FinishedCover(book: book, days: f.days),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      if (books.isNotEmpty) ...[heading('Most listened'), ranking(books)],
      if (authors.length > 1) ...[heading('Authors'), ranking(authors)],
      if (narrators.length > 1) ...[heading('Narrators'), ranking(narrators)],
      if (average != null) ...[
        const SizedBox(height: ChapterSpacing.xl),
        Text(
          'You usually listen for ${time(average)} at a time.',
          textAlign: TextAlign.center,
          style: text.bodySmall?.copyWith(color: colors.inkMuted),
        ),
      ],
    ];
  }

  static String _books(int n) => n == 1 ? '1 book' : '$n books';
  static String _days(int n) => n == 1 ? '1 day' : '$n days';

  /// This month so far, and last month up to the same day.
  static (int, int) _monthSoFar(ListeningStats stats, DateTime today) {
    final last = DateTime(today.year, today.month - 1);
    final lastDay = DateUtils.getDaysInMonth(last.year, last.month);
    return (
      stats.seconds(
        from: dayKey(DateTime(today.year, today.month)),
        to: dayKey(today),
      ),
      stats.seconds(
        from: dayKey(last),
        to: dayKey(
          DateTime(
            last.year,
            last.month,
            today.day < lastDay ? today.day : lastDay,
          ),
        ),
      ),
    );
  }

  static (int, int) _yearSoFar(ListeningStats stats, DateTime today) => (
    stats.seconds(from: '${today.year}-01-01', to: dayKey(today)),
    stats.seconds(
      from: '${today.year - 1}-01-01',
      to: '${today.year - 1}${dayKey(today).substring(4)}',
    ),
  );
}

class _Comparison extends StatelessWidget {
  const _Comparison({
    required this.label,
    required this.now,
    required this.before,
    required this.than,
  });

  final String label;
  final int now;
  final int before;
  final String than;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final text = Theme.of(context).textTheme;
    String time(int s) =>
        s == 0 ? '0m' : formatHumanDuration(Duration(seconds: s));
    final more = now >= before;
    return Row(
      children: [
        Icon(
          before == 0
              ? Icons.horizontal_rule_rounded
              : more
              ? Icons.trending_up_rounded
              : Icons.trending_down_rounded,
          color: more && before > 0 ? colors.accent : colors.inkMuted,
        ),
        const SizedBox(width: ChapterSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$label: ${time(now)}', style: text.titleSmall),
              Text(
                before == 0
                    ? 'Nothing $than to compare with'
                    : '${time((now - before).abs())} '
                          '${more ? 'more' : 'less'} than ${time(before)} $than',
                style: text.bodySmall?.copyWith(color: colors.inkMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DayParts extends StatelessWidget {
  const _DayParts({required this.parts, required this.time});

  final Map<DayPart, int> parts;
  final String Function(int) time;

  @override
  Widget build(BuildContext context) {
    final top = parts.entries.reduce((a, b) => b.value > a.value ? b : a);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(switch (top.key) {
          DayPart.morning => 'Mostly in the morning',
          DayPart.afternoon => 'Mostly in the afternoon',
          DayPart.evening => 'Mostly in the evening',
          DayPart.night => 'Mostly at night',
        }, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: ChapterSpacing.sm),
        for (final e in parts.entries)
          InsightShareRow(
            icon: switch (e.key) {
              DayPart.morning => Icons.wb_twilight_rounded,
              DayPart.afternoon => Icons.wb_sunny_outlined,
              DayPart.evening => Icons.nights_stay_outlined,
              DayPart.night => Icons.bedtime_outlined,
            },
            label: switch (e.key) {
              DayPart.morning => 'Morning',
              DayPart.afternoon => 'Afternoon',
              DayPart.evening => 'Evening',
              DayPart.night => 'Night',
            },
            value: time(e.value),
            fraction: top.value == 0 ? 0 : e.value / top.value,
            highlighted: e.key == top.key,
          ),
      ],
    );
  }
}

class _FinishedCover extends StatelessWidget {
  const _FinishedCover({required this.book, required this.days});

  final Audiobook book;
  final int? days;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 84,
    child: InkWell(
      onTap: book.id.isEmpty
          ? null
          : () => BookDetailScreen.open(context, bookId: book.id),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BookCover(
            book: book,
            size: 84,
            maxHeight: 126,
            borderRadius: ChapterRadius.cover,
          ),
          const SizedBox(height: ChapterSpacing.xs),
          Text(
            book.displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium,
          ),
          if (days != null)
            Text(
              'in ${days == 1 ? '1 day' : '$days days'}',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: context.chapterColors.inkMuted),
            ),
        ],
      ),
    ),
  );
}

/// An icon, a title and a line, for a page with nothing to show.
class InsightsMessage extends StatelessWidget {
  const InsightsMessage({
    required this.icon,
    required this.title,
    required this.body,
    super.key,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ChapterSpacing.xxxl),
      child: Column(
        children: [
          Icon(icon, size: 48, color: colors.inkMuted),
          const SizedBox(height: ChapterSpacing.lg),
          Text(title, style: text.headlineSmall),
          const SizedBox(height: ChapterSpacing.sm),
          Text(
            body,
            textAlign: TextAlign.center,
            style: text.bodyMedium?.copyWith(color: colors.inkMuted),
          ),
        ],
      ),
    );
  }
}
