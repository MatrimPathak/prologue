import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/book_detail_screen.dart';
import 'package:prologue/screens/player_screen.dart';
import 'package:prologue/widgets/book_cover.dart';

import '../support/app.dart';
import '../support/fakes.dart';

final _books = [
  bookOf(
    'b',
    title: 'Dune',
    position: const Duration(minutes: 40),
    lastPlayedAt: DateTime(2026, 12, 20),
  ),
  bookOf('n', title: 'Emma', author: 'Jane Austen'),
  bookOf('f', title: 'Carrie', finished: true),
];

/// The Library tab.
void main() {
  for (final grid in [true, false]) {
    final view = grid ? 'grid' : 'list';
    group('Works', () {
      testWidgets('$view: play plays in place, the card opens the book', (
        tester,
      ) async {
        final app = await AppOnScreen.open(
          tester,
          books: _books,
          tab: 1,
          grid: grid,
        );
        await app.tapValue('book-card-play-n');
        expect(app.engine.isPlaying, isTrue);
        expect(app.player.currentBookId, 'n');
        expect(find.byType(PlayerScreen), findsNothing);
        await app.tapValue('book-card-play-n');
        expect(app.engine.isPlaying, isFalse);
        await app.tap(find.text('Emma').first);
        expect(find.byType(BookDetailScreen), findsOneWidget);
      });

      testWidgets('$view: the menu marks a book finished, then not started', (
        tester,
      ) async {
        final app = await AppOnScreen.open(
          tester,
          books: _books,
          tab: 1,
          grid: grid,
        );
        await app.tapValue('book-card-menu-b');
        await app.tapText('Mark as finished');
        expect(app.book().isCompleted, isTrue);
        expect(app.book().position, const Duration(minutes: 100));
        expect(app.engine.isPlaying, isFalse);
        expect(find.text('Completed (2)'), findsOneWidget);

        await app.tapValue('book-card-menu-b');
        await app.tapText('Mark as not started');
        expect(app.book().isCompleted, isFalse);
        expect(app.book().position, Duration.zero);
        expect(app.book().lastPlayedAt, isNull);
        expect(find.text('Not started yet (2)'), findsOneWidget);
      });
    });
  }

  group('Works', () {
    testWidgets('each tab shows its own books', (tester) async {
      final app = await AppOnScreen.open(tester, books: _books, tab: 1);
      expect(find.text('All (3)'), findsOneWidget);
      await app.tapText('Listening (1)');
      expect(find.text('Dune'), findsWidgets);
      expect(find.text('Emma'), findsNothing);
      await app.tapText('Not started yet (1)');
      expect(find.text('Emma'), findsWidgets);
      await app.tapText('Completed (1)');
      expect(find.text('Carrie'), findsWidgets);
      expect(find.text('Emma'), findsNothing);
    });

    testWidgets('sorting changes the order and is remembered', (tester) async {
      final app = await AppOnScreen.open(
        tester,
        books: _books,
        tab: 1,
        grid: false,
      );
      Future<void> sort(String by) async {
        await app.tap(find.byIcon(Icons.sort_rounded).first);
        await app.tapText(by);
      }

      List<String> order() {
        final titles = ['Dune', 'Emma', 'Carrie']
          ..sort(
            (a, b) => tester
                .getTopLeft(find.text(a).first)
                .dy
                .compareTo(tester.getTopLeft(find.text(b).first).dy),
          );
        return titles;
      }

      await sort('Title');
      expect(order(), ['Carrie', 'Dune', 'Emma']);
      await sort('Progress');
      expect(order().first, isNot('Emma'));
      expect(find.byTooltip('Sort (Progress)'), findsOneWidget);
    });

    testWidgets('grid and list switch, and the choice is saved', (
      tester,
    ) async {
      final app = await AppOnScreen.open(tester, books: _books, tab: 1);
      await app.tap(find.byTooltip('List View'));
      expect(find.byTooltip('Grid View'), findsOneWidget);
      expect((await app.storage.loadSettings()).gridView, isFalse);
    });

    testWidgets(
      'list: the menu sits above the play button, right of the cover',
      (tester) async {
        await AppOnScreen.open(tester, books: _books, tab: 1, grid: false);
        final cover = tester.getRect(find.byType(BookCover).first);
        final menu = tester.getRect(
          find.byKey(const ValueKey('book-card-menu-b')),
        );
        final play = tester.getRect(
          find.byKey(const ValueKey('book-card-play-b')),
        );
        expect(menu.right, greaterThan(cover.right));
        expect(menu.bottom, lessThanOrEqualTo(play.top));
      },
    );

    testWidgets('list: a series name is in the accent colour', (tester) async {
      await AppOnScreen.open(
        tester,
        tab: 1,
        grid: false,
        books: [
          bookOf(
            'e',
            title: 'Elantris',
            match: const ChapterBookDetails(
              workId: 'e',
              title: 'Elantris',
              seriesName: 'Throne of Glass',
              seriesPosition: 5,
            ),
          ),
        ],
      );
      final series = find.text('Throne of Glass #5');
      expect(
        tester.widget<Text>(series).style?.color,
        Theme.of(tester.element(series)).colorScheme.primary,
      );
    });

    testWidgets('Refresh reads progress from Chapter', (tester) async {
      final app = await AppOnScreen.open(
        tester,
        tab: 1,
        books: [
          bookOf(
            'b',
            match: const ChapterBookDetails(workId: 'w', title: 'B'),
          ),
        ],
      );
      app.chapter.progress = {
        'w': ChapterBookProgress(
          readingStatus: 'reading',
          audioProgressSec: 1200,
          audioProgressRecordedAt: DateTime(2026, 12, 30),
        ),
      };
      await app.tap(find.byTooltip('Refresh'));
      expect(app.book().position, const Duration(minutes: 20));
    });
  });

  group('Nothing there', () {
    testWidgets('a tab with no books says what would be there', (tester) async {
      final app = await AppOnScreen.open(
        tester,
        books: [bookOf('n', title: 'Emma')],
        tab: 1,
      );
      await app.tapText('Listening (0)');
      expect(find.text('Nothing in progress'), findsOneWidget);
      await app.tapText('Completed (0)');
      expect(find.text('No finished books yet'), findsOneWidget);
    });

    testWidgets('every book started: nothing waits to be started', (
      tester,
    ) async {
      final app = await AppOnScreen.open(tester, books: [_books.first], tab: 1);
      await app.tapText('Not started yet (0)');
      expect(find.text('No books waiting to be started'), findsOneWidget);
    });
  });

  group('Edge case', () {
    for (final grid in [true, false]) {
      testWidgets('${grid ? 'grid' : 'list'} fits long titles and large text', (
        tester,
      ) async {
        await AppOnScreen.open(
          tester,
          books: [
            bookOf(
              'l',
              title: 'The Hitchhiker’s Guide to the Galaxy, the Whole Trilogy',
              author: 'Douglas Noel Adams and Several Other Long Names',
              position: const Duration(minutes: 5),
            ),
          ],
          tab: 1,
          grid: grid,
          size: const Size(340, 700),
          textScale: 1.3,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
