import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_progress.dart';

import '../support/fakes.dart';

const _m = Duration(minutes: 1);
const _match = ChapterBookDetails(workId: 'w', title: 'Heir of Fire');

/// What can be done to a book: bookmarks, links, finished, not started.
void main() {
  group('Works', () {
    test('bookmarks are kept in the order of the book', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      await t.library.addBookmark('b', position: _m * 9, note: ' Later ');
      await t.library.addBookmark('b', position: _m * 2, note: '  ');
      expect(t.book().bookmarks.map((b) => b.note), ['Bookmark', 'Later']);
      final saved = (await t.storage.loadAudiobooks()).single;
      expect(saved.bookmarks, hasLength(2));

      await t.library.removeBookmark('b', t.book().bookmarks.first.id);
      expect(t.book().bookmarks.single.note, 'Later');
    });

    test('a link to a Chapter book shows its title, until unlinked', () async {
      final t = await TestPrologue.start([bookOf('b', title: 'track01')]);
      await t.library.linkBookToChapter('b', _match);
      expect(t.book().displayTitle, 'Heir of Fire');
      expect(t.book().chapterMatchManual, isTrue);
      await t.library.unlinkChapterBook('b');
      expect(t.book().displayTitle, 'track01');
      expect(t.book().chapterMatchManual, isFalse);
    });

    test('Mark as finished finishes every chapter and tells Chapter', () async {
      final t = await TestPrologue.start([
        bookOf('b', chapters: 10, position: _m * 5, match: _match),
      ]);
      await t.player.markWholeBookFinished(t.book());
      await settle();
      expect(t.book().isCompleted, isTrue);
      expect(t.book().completedChapters, hasLength(10));
      final sent = t.chapter.written.single;
      expect((sent.isCompleted, sent.activeDurationSec), (true, 0));
      expect(t.library.listeningHistory, isEmpty, reason: 'nothing was heard');
    });

    test('Mark as not started clears the listen and tells Chapter', () async {
      final t = await TestPrologue.start([
        bookOf('b', chapters: 10, finished: true, match: _match),
      ]);
      await t.player.markWholeBookNotStarted(t.book());
      await settle();
      expect((t.book().hasStarted, t.book().position), (false, Duration.zero));
      expect(t.book().lastPlayedAt, isNull);
      expect(t.library.countForFilter(LibraryFilter.unstarted), 1);
      expect(t.chapter.written.single.markNotStarted, isTrue);
    });

    test('deleting a read clears it here and tells Chapter once', () async {
      final t = await TestPrologue.start([
        bookOf('b', finished: true, match: _match),
      ]);
      await t.player.deleteRead(t.book());
      expect((t.book().isCompleted, t.book().position), (false, Duration.zero));
      final told = t.chapter.written.single;
      expect((told.deleteRead, told.markNotStarted), (true, false));
    });
  });

  group('Wrong input', () {
    test('a book that is gone is left alone', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      await t.library.addBookmark('x', position: _m, note: 'n');
      await t.library.removeBookmark('x', 'n');
      await t.library.markBookFinished('x');
      await t.library.markBookNotStarted('x');
      await t.library.linkBookToChapter('x', _match);
      await t.library.unlinkChapterBook('x');
      await t.library.updatePlaybackProgress('x', position: _m);
      expect(t.library.allBooks.single.toJson(), t.book().toJson());
      expect(t.book().hasStarted, isFalse);
    });

    test('chapter numbers outside the book are ignored', () async {
      final t = await TestPrologue.start([bookOf('b', chapters: 3)]);
      await t.library.updateChaptersCompleted('b', add: [-1, 1, 99]);
      expect(t.book().completedChapters, [1]);
    });
  });

  group('Nothing there', () {
    test('a book not in Chapter is only changed here', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      await t.player.markWholeBookFinished(t.book());
      await t.player.deleteRead(t.book());
      await settle();
      expect(t.chapter.written, isEmpty);
    });
  });

  group('Edge case', () {
    test('a book in two files is finished as one', () async {
      ChapterBookDetails part(int n) => ChapterBookDetails(
        workId: 'w',
        title: 'Binding 13',
        readingStatus: 'reading',
      );
      final t = await TestPrologue.start([
        bookOf('p1', title: 'Binding 13 Part One', match: part(1)),
        bookOf('p2', title: 'Binding 13 Part Two', match: part(2)),
      ]);
      await t.player.markWholeBookFinished(t.book('p1'));
      await settle();
      expect(t.library.allBooks.every((b) => b.isCompleted), isTrue);
      expect(t.chapter.written, hasLength(1), reason: 'one read, not two');
    });

    test('a waiting reset or deleted read survives a restart', () {
      final at = DateTime.utc(2026, 12, 30);
      ListeningSession again({bool reset = false, bool delete = false}) =>
          ListeningSession.fromJson(
            ListeningSession(
              id: 's',
              eventId: 'e',
              bookId: 'b',
              workId: 'w',
              startedAt: at,
              endedAt: at,
              activeDurationSec: 0,
              startPositionSec: 0,
              endPositionSec: 0,
              markNotStarted: reset,
              deleteRead: delete,
            ).withAttempt().toJson(),
          );
      expect(again(reset: true).markNotStarted, isTrue);
      expect(again(delete: true).deleteRead, isTrue);
      expect(again().deleteRead, isFalse);
    });
  });

  group('Past bug', () {
    test('not started stays that way when Chapter is read again', () async {
      final before = DateTime.now().subtract(const Duration(hours: 1));
      ChapterBookDetails old(String status) => ChapterBookDetails(
        workId: 'w',
        title: 'Heir of Fire',
        readingStatus: status,
        statusChangedAt: before,
        audioProgressSec: 2400,
        audioProgressRecordedAt: before,
      );
      final t = await TestPrologue.start([
        bookOf('b', position: _m * 40, match: old('reading')),
      ]);
      await t.player.markWholeBookNotStarted(t.book());
      await settle();
      for (final status in ['reading', 'read']) {
        t.chapter
          ..books = [old(status)]
          ..progress = {
            'w': ChapterBookProgress(
              readingStatus: status,
              statusChangedAt: before,
              audioProgressSec: 2400,
              audioProgressRecordedAt: before,
            ),
          };
        await t.library.syncWithChapter();
        expect(t.book().hasStarted, isFalse, reason: 'sync, $status');
        await t.library.refreshProgress();
        expect(t.book().hasStarted, isFalse, reason: 'refresh, $status');
      }
      await t.library.scanLibrary();
      expect(t.book().resetAt, isNotNull);

      // Listening logged in Chapter afterwards does count.
      final later = DateTime.now().add(_m);
      t.chapter.books = [
        ChapterBookDetails(
          workId: 'w',
          title: 'Heir of Fire',
          readingStatus: 'reading',
          statusChangedAt: later,
          audioProgressSec: 2400,
          audioProgressRecordedAt: later,
        ),
      ];
      await t.library.syncWithChapter();
      expect(t.book().position, _m * 40);
    });

    test('a book missing its first ticks is corrected once', () async {
      const settings = AppSettings(audiobooksFolderPath: '/Audiobooks');
      final stuck = bookOf('b', chapters: 10, position: _m * 74);
      final t = await TestPrologue.start([stuck], settings: settings);
      expect(t.book().completedChapters, [0, 1, 2, 3, 4, 5, 6]);
      expect(t.book().position, _m * 74);
      expect(t.library.settings.missedChaptersRepaired, isTrue);

      // Not again: skipped chapters stay skipped.
      final later = await TestPrologue.start([stuck]);
      expect(later.book().completedChapters, isEmpty);
      expect(
        bookOf(
          'b',
          chapters: 10,
          position: _m * 74,
          completed: [2, 4, 5, 6],
        ).withMissedChaptersFinished().completedChapters,
        [2, 4, 5, 6],
      );
    });

    test('a book saved before chapters could be ticked still opens', () {
      final json = bookOf('b', chapters: 3).toJson()
        ..remove('completedChapters')
        ..remove('chapterStops');
      final book = Audiobook.fromJson(json);
      expect(book.completedChapters, isEmpty);
      expect(book.chapters, hasLength(3));
    });
  });
}
