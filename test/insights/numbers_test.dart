import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/goal.dart';
import 'package:prologue/services/listening_stats.dart';

final _now = DateTime(2026, 6, 17, 12); // a Wednesday

SessionRecord _session(
  String id,
  DateTime day, {
  int minutes = 30,
  bool audio = true,
  String workId = 'w1',
}) => SessionRecord(
  id: id,
  workId: workId,
  day: dayKey(day),
  hour: 20,
  seconds: minutes * 60,
  isAudio: audio,
);

SessionRecord _at(String id, String day, int hour, {int minutes = 10}) =>
    SessionRecord(
      id: id,
      workId: id.substring(0, 1),
      day: day,
      hour: hour,
      seconds: minutes * 60,
      isAudio: true,
    );

FinishRecord _finish(String id, String? from, String to) =>
    FinishRecord(id: id, workId: id, day: to, startedDay: from, isAudio: true);

Goal _goal(
  GoalMetric metric,
  GoalPeriod period, {
  String start = '2026-01-01',
  String end = '2026-12-31',
  int target = 20,
}) => Goal(
  id: 'g',
  metric: metric,
  period: period,
  start: start,
  end: end,
  target: target,
);

/// The numbers behind Insights and Goals.
void main() {
  group('Works', () {
    test('split listening from reading and drop deleted sessions', () {
      final data = ChapterReadingData.fromDocs(
        uid: 'u1',
        sessions: {
          'a': {
            'workId': 'w1',
            'readThroughId': 'r1',
            'activeDurationSec': 600,
            'startedAt': '2026-06-17T20:00:00.000Z',
            'tzOffsetMin': 330,
            'endPosition': {'type': 'audio', 'seconds': 600},
          },
          'p': {
            'workId': 'w2',
            'readThroughId': 'r2',
            'activeDurationSec': 1200,
            'startedAt': '2026-06-17T08:00:00.000Z',
            'localDate': '2026-06-17',
            'endPosition': {'type': 'page', 'page': 20},
          },
          'gone': {
            'workId': 'w1',
            'activeDurationSec': 999,
            'startedAt': '2026-06-17T08:00:00.000Z',
            'endPosition': {'type': 'audio', 'seconds': 1},
          },
        },
        deletedSessionIds: ['gone'],
        readThroughs: {
          'r1': {
            'workId': 'w1',
            'outcome': 'finished',
            'startedAt': '2026-06-10T12:00:00.000',
            'finishedAt': '2026-06-17T12:00:00.000',
          },
          'r2': {
            'workId': 'w2',
            'outcome': 'finished',
            'finishedAt': '2026-06-16T12:00:00.000',
          },
        },
        goals: {
          'g': {
            'metric': 'minutes',
            'period': 'daily',
            'start': '2026-06-01',
            'end': '9999-12-31',
            'target': 25,
          },
          'dead': {'deleted': true},
        },
      );
      // Half past one in the morning where the reader was.
      final a = data.sessions.firstWhere((s) => s.id == 'a');
      expect((a.day, a.hour, a.isAudio), ('2026-06-18', 1, true));
      expect(data.sessions, hasLength(2));

      final stats = ListeningStats(chapter: data);
      expect(stats.seconds(), 600);
      expect(stats.finishes.single.workId, 'w1');
      expect(stats.finishes.single.days, 8);

      // The minutes goal counts reading and listening.
      final p = stats.goalProgress(data.goals.single, today: '2026-06-17');
      expect((p.value, p.target), (20, 25));
    });

    test('survive being saved for offline use', () {
      final data = ChapterReadingData(
        uid: 'u1',
        sessions: [_session('s', _now)],
        finishes: const [
          FinishRecord(id: 'f', workId: 'w1', day: '2026-06-01', isAudio: true),
        ],
        pagesByDay: const {'2026-06-01': 12.5},
        goals: const [
          Goal(
            id: 'g',
            metric: GoalMetric.books,
            period: GoalPeriod.year,
            start: '2026-01-01',
            end: '2026-12-31',
            target: 20,
          ),
        ],
        deletedSessionIds: const {'x'},
      );
      final back = ChapterReadingData.fromJson(data.toJson());
      expect(back.toJson(), data.toJson());
      expect(back.goals.single.target, 20);
    });

    test('each month and weekday gets its own listening', () {
      final stats = ListeningStats(
        local: [
          _at('a1', '2026-01-31', 8),
          _at('a2', '2026-02-01', 8),
          _at('a3', '2026-06-15', 8), // Monday
          _at('a4', '2026-06-15', 8),
          _at('a5', '2026-06-21', 8), // Sunday
          _at('a6', '2026-06-21', 8),
          _at('a7', '2025-06-21', 8),
        ],
      );
      final months = stats.monthlySeconds(2026);
      expect((months[0], months[1], months[5]), (600, 600, 2400));
      expect(months[11], 0);
      final week = stats.weekdaySeconds(from: '2025-01-01')!;
      expect((week.first, week.last), (1200, 1800));
      expect(stats.years, {2025, 2026});
    });

    test('the parts of the day split at 5, 12, 17 and 22', () {
      final hours = [4, 5, 11, 12, 16, 17, 21, 22];
      final parts = ListeningStats(
        local: [for (final h in hours) _at('a$h', '2026-06-15', h, minutes: 1)],
      ).dayParts()!;
      expect(parts.values, everyElement(120));
    });

    test('most listened comes first, ties by name', () {
      final stats = ListeningStats(
        local: [
          _at('a1', '2026-06-01', 8, minutes: 5),
          _at('b1', '2026-06-01', 8, minutes: 9),
          _at('c1', '2026-06-01', 8, minutes: 5),
        ],
      );
      expect(stats.ranked((s) => [s.workId]).map((e) => e.key), [
        'b',
        'a',
        'c',
      ]);
      expect(stats.ranked((s) => [s.workId], limit: 1), hasLength(1));
    });

    test('books, pages and minutes goals each count their own', () {
      final stats = ListeningStats(
        chapter: ChapterReadingData(
          uid: 'u',
          sessions: [
            _session('listen', _now),
            _session('read', _now, audio: false),
            _session('last year', DateTime(2025, 6, 1)),
          ],
          finishes: [
            _finish('in', null, '2026-03-01'),
            _finish('out', null, '2025-03-01'),
          ],
          pagesByDay: const {'2026-03-01': 12.6, '2025-03-01': 99},
        ),
      );
      int value(GoalMetric m) => stats
          .goalProgress(_goal(m, GoalPeriod.year), today: '2026-06-17')
          .value;
      expect(value(GoalMetric.books), 1);
      expect(value(GoalMetric.pages), 13);
      expect(value(GoalMetric.minutes), 60);
    });
  });

  group('Edge case', () {
    test('a streak lasts through today until the day is over', () {
      ListeningStats of(List<int> daysAgo) => ListeningStats(
        local: [
          for (final d in daysAgo)
            _session('$d', DateTime(_now.year, _now.month, _now.day - d)),
        ],
      );
      expect(of([1, 2, 3]).streaks(dayKey(_now)), (current: 3, longest: 3));
      expect(of([0, 1]).streaks(dayKey(_now)), (current: 2, longest: 2));
      expect(of([2, 3, 4, 9]).streaks(dayKey(_now)), (current: 0, longest: 3));
      expect(of([]).streaks(dayKey(_now)), (current: 0, longest: 0));
    });

    test('an unlinked audiobook counts in Insights, not in shared goals', () {
      final stats = ListeningStats(
        chapter: const ChapterReadingData(uid: 'u1'),
        local: [_session('s', _now, workId: '')],
      );
      expect(stats.seconds(), 30 * 60);
      const goal = Goal(
        id: 'g',
        metric: GoalMetric.minutes,
        period: GoalPeriod.year,
        start: '2026-01-01',
        end: '2026-12-31',
        target: 100,
      );
      expect(stats.goalProgress(goal, today: dayKey(_now)).value, 0);
    });

    test('counts a session in both places once', () {
      final stats = ListeningStats(
        chapter: ChapterReadingData(
          uid: 'u1',
          sessions: [_session('same', _now)],
          deletedSessionIds: const {'deleted'},
        ),
        local: [
          _session('same', _now),
          _session('unsent', _now, minutes: 10),
          _session('deleted', _now),
        ],
      );
      expect(stats.seconds(), 40 * 60);
    });

    test('pages count forward movement only, as Chapter does', () {
      Map<String, dynamic> event(int page, String at, [String? session]) => {
        'workId': 'w',
        'readThroughId': 'r',
        'editionId': 'e',
        'fraction': 0.0,
        'recordedAt': at,
        'sessionId': session,
        'position': {'type': 'page', 'page': page},
      };
      final data = ChapterReadingData.fromDocs(
        uid: 'u1',
        editions: {
          'e': {'format': 'paperback', 'pageCount': 200},
        },
        events: {
          '1': event(50, '2026-06-15T12:00:00.000'),
          '2': event(30, '2026-06-16T12:00:00.000'),
          '3': event(80, '2026-06-16T13:00:00.000'),
          '4': event(100, '2026-06-17T13:00:00.000', 'gone'),
        },
        deletedSessionIds: ['gone'],
        readThroughs: {
          'r': {'workId': 'w', 'outcome': 'reading'},
        },
      );
      expect(data.pagesByDay.map((k, v) => MapEntry(k, v.round())), {
        '2026-06-15': 50,
        '2026-06-16': 30,
      });
    });

    test('days to finish count both ends, and never go backwards', () {
      expect(_finish('a', '2026-06-01', '2026-06-01').days, 1);
      expect(_finish('a', '2026-06-01', '2026-06-10').days, 10);
      expect(_finish('a', '2026-06-10', '2026-06-01').days, isNull);
      expect(_finish('a', null, '2026-06-01').days, isNull);
    });

    test('a daily goal streak starts no earlier than the goal', () {
      final stats = ListeningStats(
        chapter: ChapterReadingData(
          uid: 'u',
          sessions: [
            for (var d = 10; d <= 17; d++) _session('$d', DateTime(2026, 6, d)),
          ],
        ),
      );
      final goal = _goal(
        GoalMetric.minutes,
        GoalPeriod.daily,
        start: '2026-06-15',
        end: Goal.dailyEnd,
      );
      expect(stats.goalProgress(goal, today: '2026-06-17').streak, 3);
    });

    test('a goal ends after its last day, and never fills past full', () {
      final goal = _goal(
        GoalMetric.minutes,
        GoalPeriod.custom,
        end: '2026-06-17',
      );
      expect(goal.isEnded('2026-06-17'), isFalse);
      expect(goal.isEnded('2026-06-18'), isTrue);
      expect(const GoalProgress(value: 50, target: 20).fraction, 1);
      expect(const GoalProgress(value: 5, target: 0).fraction, 0);
    });
  });

  group('Past bug', () {
    test('a read deleted in Chapter adds no book and no pages', () {
      ChapterReadingData data(String? workId) => ChapterReadingData.fromDocs(
        uid: 'u1',
        editions: {
          'e': {'format': 'paperback', 'pageCount': 200},
        },
        events: {
          '1': {
            'workId': 'w',
            'readThroughId': 'r',
            'editionId': 'e',
            'fraction': 1,
            'recordedAt': '2026-06-15T12:00:00.000',
            'position': {'type': 'finished'},
          },
        },
        readThroughs: {
          'r': {
            'workId': workId,
            'outcome': workId == null ? 'abandoned' : 'finished',
            'finishedAt': workId == null ? null : '2026-06-15T12:00:00.000',
          },
        },
      );
      expect(data('w').pagesByDay, isNotEmpty);
      expect(data('w').finishes, hasLength(1));
      expect(data(null).pagesByDay, isEmpty);
      expect(data(null).finishes, isEmpty);
    });
  });

  group('Wrong input', () {
    test('a goal with a missing or unknown part is left out', () {
      final good = _goal(GoalMetric.books, GoalPeriod.year).toFields();
      expect(Goal.fromFields('g', good), isNotNull);
      expect(Goal.fromFields('g', {...good, 'metric': 'chapters'}), isNull);
      expect(Goal.fromFields('g', {...good, 'target': 'ten'}), isNull);
      expect(Goal.fromFields('g', {...good, 'deleted': true}), isNull);
      expect(Goal.fromFields('g', {...good}..remove('end')), isNull);
    });
  });

  group('Nothing there', () {
    test('too little listening shows no habits or averages', () {
      final stats = ListeningStats(
        local: [_at('a1', '2026-06-15', 8), _at('a2', '2026-06-16', 8)],
      );
      expect(stats.dayParts(), isNull);
      expect(stats.weekdaySeconds(), isNull);
      expect(stats.averageSessionSeconds(), isNull);
      expect(stats.averageDaysToFinish(), isNull);
      expect(ListeningStats().isEmpty, isTrue);
    });
  });
}
