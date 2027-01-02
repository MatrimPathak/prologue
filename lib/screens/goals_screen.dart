import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/goal.dart';
import '../services/chapter_progress.dart';
import '../services/listening_stats.dart';
import '../state/library_controller.dart';
import '../state/stats_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../utils/duration_format.dart';
import '../widgets/chapter_components.dart';
import 'insights_screen.dart';

/// The reader's goals, the same ones as in Chapter. They count reading and
/// listening together, in both apps.
class GoalsScreen extends StatefulWidget {
  const GoalsScreen({super.key, this.now});

  /// Today, for tests.
  final DateTime? now;

  static Future<void> open(BuildContext context) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const GoalsScreen()));

  @override
  State<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends State<GoalsScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The date may have changed while Prologue was in the background.
    _lifecycle = AppLifecycleListener(onResume: () => setState(() {}));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<StatsController>().refresh());
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _edit([Goal? goal]) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _GoalForm(goal: goal, now: widget.now),
  );

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StatsController>();
    final stats = controller.stats;
    final goals = controller.goals;
    final today = dayKey(widget.now ?? DateTime.now());
    final running = goals.where((g) => !g.isEnded(today)).toList();
    final past = goals.where((g) => g.isEnded(today)).toList();
    final signedIn = controller.isSignedIn;

    Widget card(Goal g) => Padding(
      padding: const EdgeInsets.only(bottom: ChapterSpacing.md),
      child: _GoalCard(
        goal: g,
        progress: stats.goalProgress(g, today: today),
        onTap: signedIn ? () => _edit(g) : null,
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Goals')),
      floatingActionButton: signedIn
          ? FloatingActionButton.extended(
              key: const Key('add-goal'),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add a goal'),
              onPressed: _edit,
            )
          : null,
      body: !controller.isLoaded || (goals.isEmpty && controller.isRefreshing)
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: controller.refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(
                  ChapterSpacing.gutter,
                  ChapterSpacing.sm,
                  ChapterSpacing.gutter,
                  96,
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
                  if (goals.isEmpty)
                    InsightsMessage(
                      icon: Icons.flag_outlined,
                      title: 'No goals yet',
                      body: signedIn
                          ? 'Goals are shared with Chapter and count reading and listening together.'
                          : 'Sign in to Chapter in Settings to use your goals here.',
                    ),
                  for (final g in running) card(g),
                  if (past.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.only(
                        top: ChapterSpacing.lg,
                        bottom: ChapterSpacing.sm,
                      ),
                      child: ChapterSectionHeader(title: 'Past goals'),
                    ),
                    for (final g in past) card(g),
                  ],
                ],
              ),
            ),
    );
  }
}

String goalPeriodLabel(Goal goal, GoalProgress progress) {
  final start = DateTime.parse(goal.start);
  final streak = progress.streak ?? 0;
  return switch (goal.period) {
    GoalPeriod.daily =>
      streak > 0 ? 'Every day · $streak-day streak' : 'Every day',
    GoalPeriod.year => '${start.year}',
    GoalPeriod.month => DateFormat.yMMMM().format(start),
    GoalPeriod.custom =>
      '${formatDate(start)} – ${formatDate(DateTime.parse(goal.end))}',
  };
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({required this.goal, required this.progress, this.onTap});

  final Goal goal;
  final GoalProgress progress;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final daily = goal.period == GoalPeriod.daily;
    return ChapterCard(
      onTap: onTap,
      child: Row(
        children: [
          ChapterProgressRing(
            fraction: progress.fraction,
            size: 56,
            center: Text(
              '${(progress.fraction * 100).round()}%',
              style: text.labelMedium,
            ),
          ),
          const SizedBox(width: ChapterSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${progress.value} of ${progress.target} '
                  '${goal.metric.name}${daily ? ' today' : ''}',
                  style: text.titleMedium,
                ),
                Text(
                  goalPeriodLabel(goal, progress),
                  style: text.bodySmall?.copyWith(
                    color: context.chapterColors.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GoalForm extends StatefulWidget {
  const _GoalForm({this.goal, this.now});

  final Goal? goal;
  final DateTime? now;

  @override
  State<_GoalForm> createState() => _GoalFormState();
}

class _GoalFormState extends State<_GoalForm> {
  GoalMetric _metric = GoalMetric.minutes;
  GoalPeriod _period = GoalPeriod.daily;
  late final _target = TextEditingController(
    text: widget.goal?.target.toString() ?? '',
  );
  DateTimeRange? _custom;
  String? _error;
  bool _saving = false;

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  (String, String)? _range() => switch (_period) {
    GoalPeriod.daily => (dayKey(_now), Goal.dailyEnd),
    GoalPeriod.year => ('${_now.year}-01-01', '${_now.year}-12-31'),
    GoalPeriod.month => (
      dayKey(DateTime(_now.year, _now.month)),
      dayKey(DateTime(_now.year, _now.month + 1, 0)),
    ),
    GoalPeriod.custom =>
      _custom == null ? null : (dayKey(_custom!.start), dayKey(_custom!.end)),
  };

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(_now.year - 5),
      lastDate: DateTime(_now.year + 5),
      currentDate: _now,
      initialDateRange: _custom,
    );
    if (picked != null && mounted) setState(() => _custom = picked);
  }

  Future<void> _run(Future<bool> Function() action) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await action();
    if (!mounted) return;
    if (ok) return Navigator.of(context).pop();
    setState(() {
      _saving = false;
      _error = "Couldn't reach Chapter. Check your connection and try again.";
    });
  }

  Future<void> _save() async {
    final target = int.tryParse(_target.text.trim());
    if (target == null || target <= 0 || target > 1000000) {
      setState(() => _error = 'Enter a whole number above zero.');
      return;
    }
    final stats = context.read<StatsController>();
    final existing = widget.goal;
    if (existing != null) {
      return _run(() => stats.saveGoal(existing.withTarget(target)));
    }
    final range = _range();
    if (range == null) {
      setState(() => _error = 'Choose the dates first.');
      return;
    }
    context.read<LibraryController>().telemetry.event('goal_created');
    await _run(
      () => stats.saveGoal(
        Goal(
          id: newUuidV7(),
          metric: _metric,
          period: _period,
          start: range.$1,
          end: range.$2,
          target: target,
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final stats = context.read<StatsController>();
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Delete this goal?'),
        content: const Text(
          'It goes from Chapter too. Your listening history isn’t affected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure == true) await _run(() => stats.deleteGoal(widget.goal!.id));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final editing = widget.goal != null;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        ChapterSpacing.gutter,
        0,
        ChapterSpacing.gutter,
        ChapterSpacing.xl + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            editing ? 'Edit goal' : 'Add a goal',
            style: text.headlineMedium,
          ),
          const SizedBox(height: ChapterSpacing.lg),
          if (!editing) ...[
            Text('What to count', style: text.titleSmall),
            Wrap(
              spacing: ChapterSpacing.sm,
              children: [
                for (final m in GoalMetric.values)
                  if (_period != GoalPeriod.daily || m != GoalMetric.books)
                    ChoiceChip(
                      label: Text(switch (m) {
                        GoalMetric.books => 'Books',
                        GoalMetric.pages => 'Pages',
                        GoalMetric.minutes => 'Minutes',
                      }),
                      selected: _metric == m,
                      onSelected: (_) => setState(() => _metric = m),
                    ),
              ],
            ),
            const SizedBox(height: ChapterSpacing.md),
            Text('When', style: text.titleSmall),
            Wrap(
              spacing: ChapterSpacing.sm,
              children: [
                for (final p in GoalPeriod.values)
                  ChoiceChip(
                    label: Text(switch (p) {
                      GoalPeriod.daily => 'Every day',
                      GoalPeriod.year => 'This year',
                      GoalPeriod.month => 'This month',
                      GoalPeriod.custom => 'Custom',
                    }),
                    selected: _period == p,
                    onSelected: (_) {
                      setState(() {
                        _period = p;
                        if (p == GoalPeriod.daily &&
                            _metric == GoalMetric.books) {
                          _metric = GoalMetric.minutes;
                        }
                      });
                      if (p == GoalPeriod.custom) unawaited(_pickRange());
                    },
                  ),
              ],
            ),
            if (_period == GoalPeriod.custom && _custom != null)
              Text(
                '${formatDate(_custom!.start)} – ${formatDate(_custom!.end)}',
              ),
            const SizedBox(height: ChapterSpacing.md),
          ],
          TextField(
            key: const Key('goal-target'),
            controller: _target,
            autofocus: editing,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Target',
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: ChapterSpacing.lg),
          FilledButton(
            key: const Key('goal-save'),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
          if (editing)
            TextButton(
              onPressed: _saving ? null : _delete,
              child: const Text('Delete goal'),
            ),
        ],
      ),
    );
  }
}
