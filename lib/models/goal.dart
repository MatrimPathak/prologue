/// A reading goal, shared with Chapter (`users/{uid}/goals`). The fields and
/// their meaning are Chapter's (`features/goals/domain/goal.dart` there).
enum GoalMetric { books, pages, minutes }

enum GoalPeriod { daily, year, month, custom }

class Goal {
  const Goal({
    required this.id,
    required this.metric,
    required this.period,
    required this.start,
    required this.end,
    required this.target,
  });

  /// Null for a deleted or incomplete goal.
  static Goal? fromFields(String id, Map<String, dynamic> f) {
    if (f['deleted'] == true) return null;
    final metric = GoalMetric.values
        .where((m) => m.name == f['metric'])
        .firstOrNull;
    final period = GoalPeriod.values
        .where((p) => p.name == f['period'])
        .firstOrNull;
    final start = f['start'];
    final end = f['end'];
    final target = f['target'];
    if (metric == null ||
        period == null ||
        start is! String ||
        end is! String ||
        target is! num) {
      return null;
    }
    return Goal(
      id: id,
      metric: metric,
      period: period,
      start: start,
      end: end,
      target: target.toInt(),
    );
  }

  final String id;
  final GoalMetric metric;
  final GoalPeriod period;

  /// Inclusive local dates, `YYYY-MM-DD`.
  final String start;
  final String end;
  final int target;

  /// [end] of a daily goal: it runs until deleted.
  static const dailyEnd = '9999-12-31';

  bool isEnded(String today) => today.compareTo(end) > 0;

  Goal withTarget(int value) => Goal(
    id: id,
    metric: metric,
    period: period,
    start: start,
    end: end,
    target: value,
  );

  Map<String, dynamic> toFields() => {
    'metric': metric.name,
    'period': period.name,
    'start': start,
    'end': end,
    'target': target,
  };
}

class GoalProgress {
  const GoalProgress({required this.value, required this.target, this.streak});

  final int value;
  final int target;

  /// Days in a row a daily goal was met; null for other goals.
  final int? streak;

  double get fraction => target <= 0 ? 0 : (value / target).clamp(0.0, 1.0);
}
