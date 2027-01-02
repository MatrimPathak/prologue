import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/book_detail_screen.dart';
import 'package:prologue/screens/search_screen.dart';

import '../support/app.dart';
import '../support/fakes.dart';

final _books = [
  bookOf(
    'dune',
    title: 'Dune',
    author: 'Frank Herbert',
    match: const ChapterBookDetails(
      workId: 'd',
      title: 'Dune',
      authors: ['Frank Herbert'],
      seriesName: 'Dune Chronicles',
      narrator: 'Scott Brick',
    ),
  ),
  bookOf('carl', title: 'Dungeon Crawler Carl', author: 'Matt Dinniman'),
];

Future<AppOnScreen> _search(WidgetTester tester, String text) async {
  final app = await AppOnScreen.open(tester, books: _books);
  await app.show(const SearchScreen());
  await tester.enterText(find.byType(TextField), text);
  await tester.pumpAndSettle();
  return app;
}

/// Searching the library.
void main() {
  group('Works', () {
    for (final (what, text, found, not) in [
      ('title', 'crawler', 'Dungeon Crawler Carl', 'Dune'),
      ('author', 'Herbert', 'Dune', 'Dungeon Crawler Carl'),
      ('series', 'chronicles', 'Dune', 'Dungeon Crawler Carl'),
      ('narrator', 'brick', 'Dune', 'Dungeon Crawler Carl'),
      ('file name', 'carl.m4b', 'Dungeon Crawler Carl', 'Dune'),
    ]) {
      testWidgets('finds a book by $what, in any case', (tester) async {
        await _search(tester, text);
        expect(find.text(found), findsWidgets);
        expect(find.text(not), findsNothing);
      });
    }

    testWidgets('a field chip limits what is searched', (tester) async {
      final app = await _search(tester, 'dun');
      expect(find.text('Dungeon Crawler Carl'), findsWidgets);
      final chip = find.widgetWithText(ChoiceChip, 'Series');
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await app.tap(chip);
      expect(find.text('Dungeon Crawler Carl'), findsNothing);
      expect(find.text('Dune'), findsWidgets);
    });

    testWidgets('a result opens the book', (tester) async {
      final app = await _search(tester, 'herbert');
      await app.tap(find.text('Dune').first);
      expect(find.byType(BookDetailScreen), findsOneWidget);
    });

    testWidgets('a result plays in place, and pauses', (tester) async {
      final app = await _search(tester, 'crawler');
      await app.tap(find.byIcon(Icons.play_arrow_rounded).last);
      expect(app.player.currentBookId, 'carl');
      expect(app.engine.isPlaying, isTrue);
      expect(find.byType(SearchScreen), findsOneWidget);
      await app.tap(find.byIcon(Icons.pause_rounded).last);
      expect(app.engine.isPlaying, isFalse);
    });

    testWidgets('before typing: series to browse, and the library', (
      tester,
    ) async {
      final app = await _search(tester, '');
      expect(find.text('In your library'), findsOneWidget);
      await app.tap(find.widgetWithText(ActionChip, 'Dune Chronicles'));
      expect(find.text('Dungeon Crawler Carl'), findsNothing);
      expect(find.text('Dune'), findsWidgets);
    });
  });

  group('Nothing there', () {
    testWidgets('no match says so, and clearing brings the books back', (
      tester,
    ) async {
      final app = await _search(tester, 'zzzz');
      expect(find.text('No matching audiobooks'), findsOneWidget);
      await app.tap(find.byTooltip('Clear search'));
      expect(find.text('Dune'), findsWidgets);
    });
  });

  group('Edge case', () {
    testWidgets('spaces around the words are ignored', (tester) async {
      await _search(tester, '  dune  ');
      expect(find.text('Dune'), findsWidgets);
    });

    testWidgets('only spaces is not a search', (tester) async {
      await _search(tester, '   ');
      expect(find.text('In your library'), findsOneWidget);
    });
  });
}
