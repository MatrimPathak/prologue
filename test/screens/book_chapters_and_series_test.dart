import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/player_screen.dart';
import 'package:prologue/widgets/mini_player_bar.dart';

import '../support/app.dart';
import '../support/fakes.dart';

ChapterBookDetails _in(
  String id,
  String title,
  double? number, {
  String? partOf,
  int? part,
}) => ChapterBookDetails(
  workId: id,
  title: title,
  seriesName: 'Test Saga',
  seriesPosition: number,
  partOfId: partOf,
  partNumber: part,
);

Future<AppOnScreen> _chapters(
  WidgetTester tester, {
  int count = 4,
  Duration position = const Duration(minutes: 13),
  List<int> completed = const [0],
}) async {
  final app = await AppOnScreen.open(
    tester,
    books: [
      bookOf('b', position: position, chapters: count, completed: completed),
    ],
  );
  await app.showBook();
  await app.tapKey('book-detail-tab-chapters');
  return app;
}

Future<AppOnScreen> _series(
  WidgetTester tester,
  List<Audiobook> books, {
  List<ChapterBookDetails> chapterBooks = const [],
}) async {
  final app = await AppOnScreen.open(
    tester,
    books: books,
    chapterBooks: chapterBooks,
  );
  await app.showBook(books.first.id);
  await app.tapKey('book-detail-tab-series');
  await app.scrollTo(find.byKey(const ValueKey('series-progress')));
  return app;
}

/// One book in two files, only the first matched to Chapter.
List<Audiobook> _split() => [
  bookOf(
    'p1',
    title: 'Binding 13 Part 1',
    author: 'Chloe Walsh',
    position: const Duration(minutes: 60),
    chapters: 10,
    completed: const [0, 1, 2, 3, 4, 5],
    lastPlayedAt: DateTime(2026, 12, 17),
    match: _in('b13', 'Binding 13', 1),
  ),
  bookOf(
    'p2',
    title: 'Binding 13 Part 2',
    author: 'Chloe Walsh',
    chapters: 10,
  ).copyWith(album: 'Test Saga'),
];

/// The Chapters and In this series tabs of a book's page.
void main() {
  group('Works', () {
    testWidgets('chapters show what is heard and play in place', (
      tester,
    ) async {
      final app = await _chapters(tester);
      expect(find.text('1/4 completed'), findsOneWidget);
      expect(find.text('03:00 / 10:00 • 30%'), findsOneWidget);
      await app.tapValue('book-detail-chapter-2');
      expect(app.engine.isPlaying, isTrue);
      expect(app.engine.currentPosition, const Duration(minutes: 20));
      expect(find.byType(PlayerScreen), findsNothing);
    });

    testWidgets('a chapter is marked finished and not started', (tester) async {
      final app = await _chapters(tester, completed: const []);
      await app.tapValue('book-detail-chapter-menu-0');
      await app.tapText('Mark as finished');
      expect(app.book().completedChapters, [0]);
      await app.tapValue('book-detail-chapter-menu-0');
      await app.tapText('Mark as not started');
      expect(app.book().completedChapters, isEmpty);
    });

    testWidgets('this and all before are marked together', (tester) async {
      final app = await _chapters(tester, completed: const []);
      await app.tapValue('book-detail-chapter-menu-2');
      await app.tapText('Mark this and previous as finished');
      expect(app.book().completedChapters, [0, 1, 2]);
      expect(app.book().isCompleted, isFalse);
    });

    testWidgets('the series lists every book, owned or not, in order', (
      tester,
    ) async {
      final app = await _series(
        tester,
        [
          bookOf(
            'one',
            title: 'First Light',
            finished: true,
            match: _in('1', 'First Light', 1),
          ),
          bookOf(
            'three',
            title: 'Third Dawn',
            match: _in('3', 'Third Dawn', 3),
          ),
        ],
        chapterBooks: [
          _in('1', 'First Light', 1),
          _in('2', 'Second Noon', 2),
          _in('3', 'Third Dawn', 3),
        ],
      );
      expect(find.text('1 of 3 finished'), findsOneWidget);
      expect(find.text('Continue with Third Dawn'), findsOneWidget);
      await app.scrollTo(find.text('Second Noon'));
      expect(find.text('Not in Audiobooks'), findsOneWidget);
      await app.scrollTo(find.text('Third Dawn'));
      await app.tap(find.text('Third Dawn').last);
      expect(find.text('Not started · 1h 40m'), findsOneWidget);
    });

    testWidgets('a book in two files is one entry, measured as a whole', (
      tester,
    ) async {
      final app = await _series(tester, _split());
      await app.scrollTo(find.text('2 audiobook parts'));
      expect(find.text('Binding 13 Part 2'), findsNothing);
      expect(find.text('30% listened'), findsOneWidget);
    });

    testWidgets('Chapters lists both files; a chapter of the second plays it', (
      tester,
    ) async {
      final app = await AppOnScreen.open(tester, books: _split());
      await app.showBook('p1');
      expect(find.text('30% completed · 2h 20m left'), findsOneWidget);
      await app.tapKey('book-detail-tab-chapters');
      expect(find.text('2 audiobook parts'), findsOneWidget);
      // Only this file's part is open; a tap on a heading opens or closes.
      await app.tapValue('book-detail-part-1');
      await app.tapValue('book-detail-part-2');
      final chapter = find.byKey(const ValueKey('book-detail-chapter-p2-1'));
      await app.scrollTo(chapter);
      await app.tap(chapter);
      expect(app.player.currentBookId, 'p2');
      expect(app.engine.currentPosition, const Duration(minutes: 10));
    });

    testWidgets('About says which file this is', (tester) async {
      final app = await AppOnScreen.open(tester, books: _split());
      await app.showBook('p1');
      await app.scrollTo(find.textContaining('Part 1 of 2'));
      expect(find.text('Part 1 of 2 · 3:20:00 in all'), findsOneWidget);
    });
  });

  group('Edge case', () {
    testWidgets('the first chapter has nothing before it to mark', (
      tester,
    ) async {
      final app = await _chapters(tester);
      await app.tapValue('book-detail-chapter-menu-0');
      expect(find.text('Mark this and previous as finished'), findsNothing);
    });

    testWidgets('the last chapter finished finishes the book', (tester) async {
      final app = await _chapters(tester, completed: const [0, 1, 2]);
      final menu = find.byKey(const ValueKey('book-detail-chapter-menu-3'));
      await app.scrollTo(menu);
      await app.tap(menu);
      await app.tapText('Mark as finished');
      expect(app.book().isCompleted, isTrue);
    });

    testWidgets('a book Chapter also lists in parts is one entry', (
      tester,
    ) async {
      final app = await _series(
        tester,
        [
          bookOf(
            'sos',
            title: 'A Storm of Swords',
            match: _in('sos', 'A Storm of Swords', 3),
          ),
        ],
        chapterBooks: [
          _in('sos', 'A Storm of Swords', 3),
          _in('s1', 'Steel and Snow', 3, partOf: 'sos', part: 1),
          _in('s2', 'Blood and Gold', 3, partOf: 'sos', part: 2),
        ],
      );
      expect(find.text('0 of 1 finished'), findsOneWidget);
      await app.scrollTo(find.text('Published in 2 parts'));
      expect(find.text('Steel and Snow'), findsNothing);
    });

    testWidgets('every book finished says so, with nothing to continue', (
      tester,
    ) async {
      await _series(tester, [
        bookOf('one', finished: true, match: _in('1', 'First Light', 1)),
        bookOf('two', finished: true, match: _in('2', 'Second Noon', 2)),
      ]);
      expect(
        find.text("You've finished every book in this series."),
        findsOneWidget,
      );
      expect(find.textContaining('Continue with'), findsNothing);
    });

    testWidgets('the player bar fills by the whole book, not the file', (
      tester,
    ) async {
      await AppOnScreen.open(tester, books: _split());
      final fill = tester.widget<FractionallySizedBox>(
        find.byKey(const Key('bottom-player-progress-fill')),
      );
      expect(fill.widthFactor, closeTo(0.3, 1e-6));
      expect(
        find.descendant(
          of: find.byType(MiniPlayerBar),
          matching: find.textContaining('2h 20m left'),
        ),
        findsOneWidget,
      );
    });
  });

  group('Nothing there', () {
    testWidgets('a file of the book without chapters plays as one', (
      tester,
    ) async {
      final files = _split();
      final app = await AppOnScreen.open(
        tester,
        books: [
          files.first,
          bookOf(
            'p2',
            title: 'Binding 13 Part 2',
            author: 'Chloe Walsh',
          ).copyWith(album: 'Test Saga'),
        ],
      );
      await app.showBook('p1');
      await app.tapKey('book-detail-tab-chapters');
      await app.tapValue('book-detail-part-1');
      await app.tapValue('book-detail-part-2');
      await app.tapValue('book-detail-part-play-p2');
      expect(app.player.currentBookId, 'p2');
      expect(app.engine.isPlaying, isTrue);
    });

    testWidgets('a book without chapters says so', (tester) async {
      await _chapters(tester, count: 0, completed: const []);
      expect(find.text('No chapters available'), findsOneWidget);
    });

    testWidgets('a book in no series has no series progress', (tester) async {
      final app = await AppOnScreen.open(tester, books: [bookOf('b')]);
      await app.showBook();
      await app.tapKey('book-detail-tab-series');
      expect(find.byKey(const ValueKey('series-progress')), findsNothing);
    });
  });
}
