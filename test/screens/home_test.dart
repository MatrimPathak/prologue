import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/book_detail_screen.dart';
import 'package:prologue/screens/insights_screen.dart';
import 'package:prologue/screens/search_screen.dart';
import 'package:prologue/screens/settings_screen.dart';
import 'package:prologue/services/listening_stats.dart';
import 'package:prologue/theme/chapter_theme.dart';
import 'package:prologue/widgets/insight_charts.dart';

import '../support/app.dart';
import '../support/fakes.dart';

ChapterBookDetails _glass(int number) => ChapterBookDetails(
  workId: 'tog$number',
  title: 'Glass $number',
  seriesName: 'Throne of Glass',
  seriesPosition: number.toDouble(),
);

final _reading = bookOf(
  'b',
  title: 'Dune',
  position: const Duration(minutes: 40),
  chapters: 10,
  lastPlayedAt: DateTime(2026, 12, 20),
);

final _weekCard = find.byKey(const Key('week-card'));

/// [minutes] listened to today, and nothing else.
ChapterReadingData _today(int minutes, {String uid = 'u1'}) =>
    ChapterReadingData(
      uid: uid,
      sessions: [
        SessionRecord(
          id: 's',
          workId: 'w1',
          day: dayKey(DateTime.now()),
          hour: 8,
          seconds: minutes * 60,
          isAudio: true,
        ),
      ],
    );

/// This week on Wednesday 17 June 2026, with [seconds] by day.
Future<void> _showWeek(
  WidgetTester tester,
  Map<String, int> seconds, {
  int streak = 0,
}) => tester.pumpWidget(
  MaterialApp(
    theme: ChapterTheme.light(),
    home: Scaffold(
      body: WeekCard(
        today: DateTime(2026, 6, 17),
        streak: streak,
        secondsOn: (d) => seconds[dayKey(d)] ?? 0,
        onOpen: () {},
      ),
    ),
  ),
);

/// The Home tab.
void main() {
  group('Works', () {
    testWidgets('the book last listened to is on top, and plays from there', (
      tester,
    ) async {
      final app = await AppOnScreen.open(
        tester,
        books: [
          _reading,
          bookOf(
            'older',
            title: 'Emma',
            position: const Duration(minutes: 5),
            lastPlayedAt: DateTime(2026, 12, 1),
          ),
        ],
      );
      expect(find.text('Continue listening'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('featured-cover-theme')),
          matching: find.text('Dune'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('home-also-listening')),
          matching: find.text('Emma'),
        ),
        findsWidgets,
      );
      await app.tap(find.widgetWithText(FilledButton, 'Listen'));
      expect(app.engine.isPlaying, isTrue);
      expect(app.player.currentBookId, 'b');
      expect(find.text('Playing now'), findsOneWidget);
    });

    testWidgets('Listen and Details sit side by side; Details opens the book', (
      tester,
    ) async {
      final app = await AppOnScreen.open(tester, books: [_reading]);
      final listen = tester.getRect(
        find.widgetWithText(FilledButton, 'Listen'),
      );
      final details = find.widgetWithText(OutlinedButton, 'Details');
      expect(listen.center.dy, closeTo(tester.getCenter(details).dy, 1));
      expect(listen.right, lessThanOrEqualTo(tester.getRect(details).left));
      await app.tap(details);
      expect(find.byType(BookDetailScreen), findsOneWidget);
    });

    testWidgets('the next book of a series being read is offered', (
      tester,
    ) async {
      final app = await AppOnScreen.open(
        tester,
        books: [
          _reading,
          bookOf('t1', title: 'Glass 1', match: _glass(1), finished: true),
          bookOf('t3', title: 'Glass 3', match: _glass(3)),
          bookOf('t2', title: 'Glass 2', match: _glass(2)),
        ],
      );
      final row = find.byKey(const Key('home-continue-series'));
      await app.scrollTo(row);
      expect(
        find.descendant(of: row, matching: find.text('Glass 2')),
        findsWidgets,
      );
      expect(
        find.descendant(of: row, matching: find.text('Glass 3')),
        findsNothing,
      );
    });

    testWidgets('the shelf card counts the books in each state', (
      tester,
    ) async {
      final app = await AppOnScreen.open(
        tester,
        books: [_reading, bookOf('n'), bookOf('f', finished: true)],
      );
      await app.scrollTo(find.text('In library'));
      String over(String label) {
        final column = find.ancestor(
          of: find.text(label),
          matching: find.byType(Column),
        );
        return tester
            .widgetList<Text>(
              find.descendant(of: column.first, matching: find.byType(Text)),
            )
            .first
            .data!;
      }

      expect(over('In library'), '3');
      expect(over('Listening'), '1');
      expect(over('Finished'), '1');
    });

    testWidgets('This week shows the time listened and opens Insights', (
      tester,
    ) async {
      final app = await AppOnScreen.open(
        tester,
        books: [_reading],
        reading: _today(95),
      );
      await app.scrollTo(find.byKey(const Key('see-stats')));
      expect(find.text('1h 35m listened this week'), findsOneWidget);
      expect(find.text('1-day streak'), findsOneWidget);
      await app.tapKey('see-stats');
      expect(find.byType(InsightsScreen), findsOneWidget);
    });

    testWidgets('This week has a bar a day, tallest for the longest', (
      tester,
    ) async {
      // Sunday the 14th belongs to the week before.
      await _showWeek(tester, {
        '2026-06-14': 9000,
        '2026-06-15': 3600,
        '2026-06-16': 1800,
      }, streak: 2);
      double height(int i) =>
          tester.getSize(find.byKey(ValueKey('week-bar-$i'))).height;
      expect(find.text('1h 30m listened this week'), findsOneWidget);
      expect(find.text('2-day streak'), findsOneWidget);
      expect(height(0), 72);
      expect(height(1), 38);
      expect([for (var i = 2; i < 7; i++) height(i)], everyElement(4));
    });

    testWidgets('pulling Home down brings the week up to date', (tester) async {
      final app = await AppOnScreen.open(
        tester,
        books: [_reading],
        reading: _today(10),
      );
      app.chapter.reading = _today(40);
      await tester.fling(
        find.byType(CustomScrollView).first,
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      await app.scrollTo(find.byKey(const Key('see-stats')));
      expect(find.text('40m listened this week'), findsOneWidget);
    });

    testWidgets('a book in a row opens its page', (tester) async {
      final app = await AppOnScreen.open(
        tester,
        books: [
          _reading,
          bookOf(
            'older',
            title: 'Emma',
            position: const Duration(minutes: 5),
            lastPlayedAt: DateTime(2026, 12, 1),
          ),
        ],
      );
      final row = find.byKey(const Key('home-also-listening'));
      await app.scrollTo(row);
      await app.tap(find.descendant(of: row, matching: find.text('Emma')).last);
      expect(find.byType(BookDetailScreen), findsOneWidget);
    });

    testWidgets('covers from the internet are drawn behind the bar', (
      tester,
    ) async {
      await AppOnScreen.open(
        tester,
        books: [
          bookOf(
            'b',
            title: 'Dune',
            position: const Duration(minutes: 40),
            lastPlayedAt: DateTime(2026, 12, 20),
            match: const ChapterBookDetails(
              workId: 'w',
              title: 'Dune',
              coverUrl: 'https://covers.test/none.jpg',
            ),
          ),
        ],
      );
      expect(
        find.byKey(const Key('bottom-player-cover-backdrop')),
        findsOneWidget,
      );
      // The picture cannot load here: the title still shows.
      expect(find.text('Dune'), findsWidgets);
    });

    testWidgets('Search and the tabs open their screens', (tester) async {
      final app = await AppOnScreen.open(tester, books: [_reading]);
      await app.tap(find.byTooltip('Search library'));
      expect(find.byType(SearchScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await app.tapText('Library');
      expect(find.text('All (1)'), findsOneWidget);
      await app.tapText('Settings');
      expect(find.text('APPEARANCE'), findsOneWidget);
    });
  });

  group('Edge case', () {
    testWidgets('a finished book gives way to the next one', (tester) async {
      await AppOnScreen.open(
        tester,
        books: [
          bookOf('f', title: 'Done', finished: true),
          _reading,
        ],
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('featured-cover-theme')),
          matching: find.text('Dune'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('nothing started yet: a book is ready to listen', (
      tester,
    ) async {
      await AppOnScreen.open(tester, books: [bookOf('n', title: 'Emma')]);
      expect(find.text('Ready to listen'), findsOneWidget);
      expect(find.text('Continue listening'), findsNothing);
      expect(find.byKey(const Key('home-also-listening')), findsNothing);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      await AppOnScreen.open(
        tester,
        books: [
          _reading,
          bookOf('t2', match: _glass(2)),
        ],
        size: const Size(320, 640),
        textScale: 1.6,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('This week fits a small phone with large text', (tester) async {
      final app = await AppOnScreen.open(
        tester,
        books: [_reading],
        reading: _today(95),
        size: const Size(320, 640),
        textScale: 2,
      );
      expect(tester.takeException(), isNull, reason: 'before the card');
      await app.scrollTo(find.byKey(const Key('see-stats')));
      expect(tester.takeException(), isNull, reason: 'at the card');
    });

    testWidgets('signing in fills This week without a pull', (tester) async {
      final app = await AppOnScreen.open(
        tester,
        books: [_reading],
        signedIn: false,
        reading: _today(20),
      );
      expect(_weekCard, findsNothing);
      await app.library.signInChapterGoogle();
      await tester.pumpAndSettle();
      await app.scrollTo(find.byKey(const Key('see-stats')));
      expect(find.text('20m listened this week'), findsOneWidget);
    });

    testWidgets("another reader's listening is never shown", (tester) async {
      await AppOnScreen.open(
        tester,
        books: [_reading],
        reading: _today(95, uid: 'someone-else'),
      );
      expect(_weekCard, findsNothing);
    });
  });

  group('Nothing there', () {
    testWidgets('no listening at all: no This week card', (tester) async {
      final app = await AppOnScreen.open(tester, books: [_reading]);
      await app.scrollTo(find.text('In library'));
      expect(_weekCard, findsNothing);
    });

    testWidgets('nothing listened to this week says so, without a streak', (
      tester,
    ) async {
      await _showWeek(tester, {'2026-06-01': 600});
      expect(find.text('0m listened this week'), findsOneWidget);
      expect(find.textContaining('streak'), findsNothing);
    });

    testWidgets('an empty shelf offers Chapter, not a folder scan', (
      tester,
    ) async {
      final app = await AppOnScreen.open(tester, signedIn: false);
      expect(find.byKey(const Key('empty-connect-chapter')), findsOneWidget);
      expect(find.text('Scan Audiobooks'), findsNothing);
      expect(find.text('Choose Folder'), findsNothing);
      await app.tapText('Connect Chapter');
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('signed in with no audiobooks offers a sync', (tester) async {
      final app = await AppOnScreen.open(tester);
      expect(find.text('No audiobooks yet'), findsOneWidget);
      final before = app.chapter.fullFetches;
      await app.tapText('Sync with Chapter');
      expect(app.chapter.fullFetches, greaterThan(before));
    });
  });

  group('Offline and errors', () {
    testWidgets('offline, This week keeps the last saved numbers', (
      tester,
    ) async {
      final app = await AppOnScreen.open(
        tester,
        books: [_reading],
        reading: _today(25),
      );
      app.chapter.offline = true;
      await tester.fling(
        find.byType(CustomScrollView).first,
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      await app.scrollTo(find.byKey(const Key('see-stats')));
      expect(find.text('25m listened this week'), findsOneWidget);
    });

    testWidgets('a sync that fails says so on the empty shelf', (tester) async {
      final app = await AppOnScreen.open(tester);
      app.chapter.offline = true;
      await app.tapText('Sync with Chapter');
      expect(
        find.textContaining("Couldn't get your audiobooks from Chapter"),
        findsOneWidget,
      );
    });
  });

  group('Past bug', () {
    testWidgets('rows of books are only as tall as their books', (
      tester,
    ) async {
      final app = await AppOnScreen.open(
        tester,
        books: [
          _reading,
          bookOf('t1', match: _glass(1), finished: true),
          bookOf('t2', match: _glass(2)),
        ],
      );
      final row = find.byKey(const Key('home-continue-series'));
      await app.scrollTo(row);
      final last = find.descendant(of: row, matching: find.byType(Text)).last;
      expect(
        tester.getBottomLeft(row).dy - tester.getBottomLeft(last).dy,
        lessThan(4),
      );
    });
  });
}
