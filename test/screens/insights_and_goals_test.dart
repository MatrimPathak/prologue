import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/goal.dart';
import 'package:prologue/screens/goals_screen.dart';
import 'package:prologue/screens/insights_screen.dart';
import 'package:prologue/services/listening_stats.dart';

import '../support/app.dart';

final _now = DateTime(2026, 6, 17, 12); // a Wednesday

SessionRecord _session(String id, DateTime day, {int minutes = 30}) =>
    SessionRecord(
      id: id,
      workId: 'w1',
      day: dayKey(day),
      hour: 20,
      seconds: minutes * 60,
      isAudio: true,
    );

ChapterReadingData _busy() => ChapterReadingData(
  uid: 'u1',
  sessions: [
    for (var i = 0; i < 150; i++)
      if (i % 11 != 7)
        _session('s$i', DateTime(2026, 6, 17 - i), minutes: 10 + i * 17 % 75),
  ],
  finishes: const [
    FinishRecord(
      id: 'f',
      workId: 'w1',
      day: '2026-06-01',
      startedDay: '2026-05-20',
      isAudio: true,
    ),
  ],
);

ChapterReadingData _with(Goal goal) => ChapterReadingData(
  uid: 'u1',
  sessions: [_session('s', _now)],
  goals: [goal],
);

const _minutes = Goal(
  id: 'g',
  metric: GoalMetric.minutes,
  period: GoalPeriod.year,
  start: '2026-01-01',
  end: '2026-12-31',
  target: 60,
);

Future<AppOnScreen> _insights(
  WidgetTester tester, {
  ChapterReadingData? reading,
  double textScale = 1,
}) async {
  final app = await AppOnScreen.open(
    tester,
    reading: reading,
    textScale: textScale,
  );
  await app.show(InsightsScreen(now: _now));
  return app;
}

Future<AppOnScreen> _goals(
  WidgetTester tester, {
  ChapterReadingData? reading,
  bool signedIn = true,
}) async {
  final app = await AppOnScreen.open(
    tester,
    signedIn: signedIn,
    reading:
        reading ??
        ChapterReadingData(uid: 'u1', sessions: [_session('s', _now)]),
  );
  await app.show(GoalsScreen(now: _now));
  return app;
}

Future<void> _target(WidgetTester tester, String text) =>
    tester.enterText(find.byKey(const Key('goal-target')), text);

/// The Insights and Goals screens.
void main() {
  group('Works', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets('Insights shows every chart at ${scale}x text', (
        tester,
      ) async {
        await _insights(tester, reading: _busy(), textScale: scale);
        expect(find.text('7 days in a row'), findsOneWidget);
        for (final heading in [
          'Day by day',
          'By month',
          'When you listen',
          'Days of the week',
          'Finished',
        ]) {
          await tester.scrollUntilVisible(
            find.text(heading),
            300,
            scrollable: find.byType(Scrollable).first,
          );
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Insights moves between years', (tester) async {
      final app = await _insights(
        tester,
        reading: ChapterReadingData(
          uid: 'u1',
          sessions: [
            _session('now', _now, minutes: 90),
            _session('then', DateTime(2025, 6, 1), minutes: 30),
          ],
        ),
      );
      expect(find.text('2026'), findsWidgets);
      await app.tap(find.byTooltip('Previous year'));
      expect(find.text('2025'), findsWidgets);
      expect(find.text('30m'), findsWidgets);
    });

    testWidgets('a daily goal is made, counted and deleted', (tester) async {
      final app = await _goals(tester);
      expect(find.text('No goals yet'), findsOneWidget);
      await app.tapKey('add-goal');
      await _target(tester, '20');
      await app.tapKey('goal-save');
      final (id, fields) = app.chapter.goalWrites.single;
      expect(fields.keys.toSet(), {
        'metric',
        'period',
        'start',
        'end',
        'target',
        'createdAt',
      });
      expect(
        (fields['metric'], fields['start'], fields['end']),
        ('minutes', '2026-06-17', Goal.dailyEnd),
      );
      expect(find.text('30 of 20 minutes today'), findsOneWidget);
      expect(find.text('Every day · 1-day streak'), findsOneWidget);

      await app.tapText('30 of 20 minutes today');
      await app.tapText('Delete goal');
      await app.tapText('Delete');
      expect(app.chapter.goalWrites.last.$1, id);
      expect(app.chapter.goalWrites.last.$2, {'deleted': true});
      expect(find.text('No goals yet'), findsOneWidget);
    });

    testWidgets('a monthly pages goal covers the month', (tester) async {
      final app = await _goals(tester);
      await app.tapKey('add-goal');
      await app.tapText('This month');
      await app.tapText('Pages');
      await _target(tester, '300');
      await app.tapKey('goal-save');
      final fields = app.chapter.goalWrites.single.$2;
      expect(
        (fields['metric'], fields['start'], fields['end'], fields['target']),
        ('pages', '2026-06-01', '2026-06-30', 300),
      );
    });

    testWidgets('a goal between chosen dates', (tester) async {
      final app = await _goals(tester);
      await app.tapKey('add-goal');
      await app.tapText('Custom');
      expect(find.byType(DateRangePickerDialog), findsOneWidget);
      await app.tap(find.text('20').first);
      await app.tap(find.text('25').first);
      await app.tapText('Save');
      await _target(tester, '100');
      await app.tapKey('goal-save');
      final fields = app.chapter.goalWrites.single.$2;
      expect(
        (fields['period'], fields['start'], fields['end']),
        ('custom', '2026-06-20', '2026-06-25'),
      );
    });

    testWidgets('changing a goal sends only its new target', (tester) async {
      final app = await _goals(tester, reading: _with(_minutes));
      await app.tapText('30 of 60 minutes');
      await _target(tester, '90');
      await app.tapKey('goal-save');
      expect(app.chapter.goalWrites.single.$2, {'target': 90});
      expect(find.text('30 of 90 minutes'), findsOneWidget);
    });
  });

  group('Wrong input', () {
    for (final text in ['', '0', '-5', 'ten', '1000001']) {
      testWidgets('a goal of "$text" is not saved', (tester) async {
        final app = await _goals(tester);
        await app.tapKey('add-goal');
        await _target(tester, text);
        await app.tapKey('goal-save');
        expect(find.text('Enter a whole number above zero.'), findsOneWidget);
        expect(app.chapter.goalWrites, isEmpty);
      });
    }

    testWidgets('books cannot be a daily goal', (tester) async {
      final app = await _goals(tester);
      await app.tapKey('add-goal');
      expect(find.widgetWithText(ChoiceChip, 'Books'), findsNothing);
      await app.tapText('This year');
      await app.tap(find.widgetWithText(ChoiceChip, 'Books'));
      await app.tapText('Every day');
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Minutes'))
            .selected,
        isTrue,
      );
    });
  });

  group('Wrong input', () {
    testWidgets('chosen dates must be chosen', (tester) async {
      final app = await _goals(tester);
      await app.tapKey('add-goal');
      await app.tapText('Custom');
      await app.tap(find.byIcon(Icons.close).last);
      await _target(tester, '100');
      await app.tapKey('goal-save');
      expect(find.text('Choose the dates first.'), findsOneWidget);
      expect(app.chapter.goalWrites, isEmpty);
    });
  });

  group('Nothing there', () {
    testWidgets('no listening: Insights says so', (tester) async {
      await _insights(tester);
      expect(find.text('Nothing here yet'), findsOneWidget);
    });

    testWidgets('signed out: goals ask to sign in', (tester) async {
      await _goals(tester, signedIn: false);
      expect(find.textContaining('Sign in to Chapter'), findsOneWidget);
      expect(find.byKey(const Key('add-goal')), findsNothing);
    });
  });

  group('Edge case', () {
    testWidgets('a goal whose time is over is under Past goals', (
      tester,
    ) async {
      await _goals(
        tester,
        reading: _with(
          const Goal(
            id: 'old',
            metric: GoalMetric.minutes,
            period: GoalPeriod.year,
            start: '2025-01-01',
            end: '2025-12-31',
            target: 60,
          ),
        ),
      );
      expect(find.text('Past goals'), findsOneWidget);
      expect(find.text('0 of 60 minutes'), findsOneWidget);
    });

    testWidgets('deleting a goal can be cancelled', (tester) async {
      final app = await _goals(tester, reading: _with(_minutes));
      await app.tapText('30 of 60 minutes');
      await app.tapText('Delete goal');
      await app.tapText('Cancel');
      expect(app.chapter.goalWrites, isEmpty);
    });
  });

  group('Offline and errors', () {
    testWidgets('a goal not saved says so and stays open', (tester) async {
      final app = await _goals(tester);
      app.chapter.offline = true;
      await app.tapKey('add-goal');
      await _target(tester, '20');
      await app.tapKey('goal-save');
      expect(find.textContaining("Couldn't reach Chapter"), findsOneWidget);
      expect(find.byKey(const Key('goal-target')), findsOneWidget);
    });

    testWidgets('with no connection the last saved numbers show', (
      tester,
    ) async {
      final app = await AppOnScreen.open(
        tester,
        savedReading: _busy(),
        offline: true,
      );
      await app.show(InsightsScreen(now: _now));
      expect(find.text('7 days in a row'), findsOneWidget);
      expect(find.textContaining('last saved numbers'), findsOneWidget);
    });

    testWidgets("another reader's saved numbers are never shown", (
      tester,
    ) async {
      final app = await AppOnScreen.open(
        tester,
        savedReading: ChapterReadingData(
          uid: 'someone else',
          sessions: [_session('s', _now)],
        ),
        offline: true,
      );
      await app.show(InsightsScreen(now: _now));
      expect(find.text('Nothing here yet'), findsOneWidget);
    });
  });
}
