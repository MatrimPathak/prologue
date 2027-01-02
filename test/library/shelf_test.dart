import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';

import '../support/fakes.dart';

const _m = Duration(minutes: 1);

ChapterBookDetails _series(String name, double at, String title) =>
    ChapterBookDetails(
      workId: title,
      title: title,
      seriesName: name,
      seriesPosition: at,
      genres: const ['Fantasy'],
    );

/// The library's lists: sorting, filtering and searching.
void main() {
  List<String> ids(TestPrologue t, [LibraryFilter f = LibraryFilter.all]) => [
    for (final b in t.library.booksForFilter(f)) b.id,
  ];

  group('Works', () {
    test('each filter shows its own books, and counts them', () async {
      final t = await TestPrologue.start([
        bookOf('new'),
        bookOf('half', position: _m * 50),
        bookOf('ticked', chapters: 10, completed: [0]),
        bookOf('done', finished: true),
      ]);
      expect(ids(t, LibraryFilter.unstarted), ['new']);
      expect(ids(t, LibraryFilter.listening), ['half', 'ticked']);
      expect(ids(t, LibraryFilter.completed), ['done']);
      expect(t.library.countForFilter(LibraryFilter.all), 4);
      expect(t.library.countForFilter(LibraryFilter.listening), 2);
    });

    test('sorts by title, author, progress and length', () async {
      final t = await TestPrologue.start([
        bookOf('1', title: 'beta', author: 'Zed', duration: _m * 10),
        bookOf('2', title: 'Alpha', author: 'Yan', position: _m * 50),
        bookOf('3', title: 'Gamma', author: 'yan', duration: _m * 300),
      ]);
      Future<List<String>> by(LibrarySortOrder order) async {
        await t.library.setSortOrder(order);
        return ids(t);
      }

      expect(await by(LibrarySortOrder.title), ['2', '1', '3']);
      expect(await by(LibrarySortOrder.author), ['2', '3', '1']);
      expect((await by(LibrarySortOrder.progress)).first, '2');
      expect(await by(LibrarySortOrder.duration), ['3', '2', '1']);
    });

    test('recent: last played first, then by title', () async {
      final t = await TestPrologue.start([
        bookOf('z', title: 'Z'),
        bookOf('a', title: 'A'),
        bookOf('old', lastPlayedAt: DateTime(2026, 1)),
        bookOf('new', lastPlayedAt: DateTime(2026, 12)),
      ]);
      expect(ids(t), ['new', 'old', 'a', 'z']);
    });

    test('series in reading order, books without one last', () async {
      final t = await TestPrologue.start([
        bookOf('alone', title: 'Alone'),
        bookOf('ten', match: _series('Glass', 10, 'Ten')),
        bookOf('two', match: _series('Glass', 2, 'Two')),
        bookOf('novella', match: _series('Glass', 0.1, 'Novella')),
        bookOf('ember', match: _series('Ember', 1, 'Ember')),
      ]);
      await t.library.setSortOrder(LibrarySortOrder.series);
      expect(ids(t), ['ember', 'novella', 'two', 'ten', 'alone']);
      expect(
        (await t.storage.loadSettings()).sortOrder,
        LibrarySortOrder.series,
      );
    });

    test('search looks in title, author, series, genre and file', () async {
      final t = await TestPrologue.start([
        bookOf('one', match: _series('Throne of Glass', 1, 'Heir')),
        bookOf('two', title: 'Dune', author: 'Frank Herbert'),
      ]);
      for (final (query, found) in [
        ('heir', 'one'),
        ('THRONE', 'one'),
        ('fantasy', 'one'),
        (' herbert ', 'two'),
        ('two.m4b', 'two'),
      ]) {
        t.library.setSearchQuery(query);
        expect(t.library.visibleBooks.single.id, found, reason: query);
      }
      t.library.setSearchQuery('');
      expect(t.library.visibleBooks, hasLength(2));
    });

    test('Continue listening is the unfinished book played last', () async {
      final t = await TestPrologue.start([
        bookOf('a', position: _m, lastPlayedAt: DateTime(2026, 5)),
        bookOf('b', position: _m, lastPlayedAt: DateTime(2026, 6)),
        bookOf('c', finished: true, lastPlayedAt: DateTime(2026, 7)),
      ]);
      expect(t.library.mostRecentInProgress!.id, 'b');
    });

    test('Chapter finds a book by id, by its work, or by title', () async {
      final t = await TestPrologue.start([
        bookOf('one', match: _series('Glass', 1, 'Heir of Fire')),
      ]);
      expect(t.library.findForBridge(bookId: 'one')?.id, 'one');
      expect(t.library.findForBridge(workId: ' Heir of Fire ')?.id, 'one');
      expect(t.library.findForBridge(title: 'heir of fire!')?.id, 'one');
      expect(
        t.library.findForBridge(bookId: 'gone', title: 'Heir of Fire')?.id,
        'one',
        reason: 'tries the next clue',
      );
    });
  });

  group('Wrong input', () {
    test('a search for nothing in the library finds nothing', () async {
      final t = await TestPrologue.start([bookOf('one')]);
      t.library.setSearchQuery('zzz');
      expect(t.library.visibleBooks, isEmpty);
    });

    test('a short title does not match every longer one', () async {
      final t = await TestPrologue.start([bookOf('one', title: 'It Ends')]);
      expect(t.library.findForBridge(title: 'It'), isNull);
      expect(t.library.findForBridge(title: ' ', workId: '', bookId: ''), null);
    });
  });

  group('Nothing there', () {
    test('an empty library has empty lists', () async {
      final t = await TestPrologue.start([]);
      expect(ids(t), isEmpty);
      expect(t.library.mostRecentInProgress, isNull);
      expect(t.library.findByWorkId('w'), isNull);
    });
  });

  group('Edge case', () {
    test('only finished books: the last one played is offered', () async {
      final t = await TestPrologue.start([
        bookOf('a', finished: true, lastPlayedAt: DateTime(2026, 5)),
        bookOf('b', finished: true, lastPlayedAt: DateTime(2026, 6)),
      ]);
      expect(t.library.mostRecentInProgress!.id, 'b');
    });

    test('a filter and a search work together', () async {
      final t = await TestPrologue.start([
        bookOf('dune', title: 'Dune', finished: true),
        bookOf('dune2', title: 'Dune Messiah'),
      ]);
      t.library
        ..setFilter(LibraryFilter.completed)
        ..setSearchQuery('dune');
      expect(t.library.visibleBooks.single.id, 'dune');
    });
  });
}
