import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/state/library_controller.dart';

import '../support/fakes.dart';

ChapterBookDetails _dune({int? progressSec, int day = 1, String? status}) =>
    ChapterBookDetails(
      workId: 'w_dune',
      title: 'Dune',
      authors: const ['Frank Herbert'],
      audioDurationSec: 6000,
      audioProgressSec: progressSec,
      audioProgressRecordedAt: progressSec == null
          ? null
          : DateTime(2026, 12, day),
      readingStatus: status,
    );

/// Listening and reading logged in Chapter, shown here.
void main() {
  group('Works', () {
    test('the time logged in Chapter becomes the place here', () async {
      final t = await TestPrologue.start([bookOf('b', match: _dune())]);
      t.chapter.books = [_dune(progressSec: 1800)];
      await t.library.syncWithChapter();
      expect(t.book().position, const Duration(minutes: 30));
      expect(t.book().isCompleted, isFalse);
    });

    test('a listen Chapter has at the end counts as finished', () async {
      final t = await TestPrologue.start([bookOf('b', match: _dune())]);
      t.chapter.books = [_dune(progressSec: 6000, day: 2)];
      await t.library.syncWithChapter();
      expect(t.book().isCompleted, isTrue);
      expect(t.library.countForFilter(LibraryFilter.listening), 0);
    });

    test('a book read in Chapter counts as finished', () async {
      final t = await TestPrologue.start([bookOf('b', match: _dune())]);
      t.chapter.books = [_dune(status: 'read')];
      await t.library.syncWithChapter();
      expect(t.book().isCompleted, isTrue);
      expect(t.library.countForFilter(LibraryFilter.unstarted), 0);
    });

    test('progress logged in Chapter carries over as the same time', () {
      // Shatter Me: 5 h logged on Audible is 5 h into this file.
      final book = Audiobook(
        id: 'd',
        filePath: '',
        fileName: 'd',
        fileSizeBytes: 0,
        title: 'Shatter Me',
        duration: const Duration(hours: 10),
        chapters: const [
          AudiobookChapter(start: Duration.zero, title: 'Chapter 1'),
          AudiobookChapter(start: Duration(hours: 4), title: 'Chapter 2'),
          AudiobookChapter(start: Duration(hours: 8), title: 'Chapter 3'),
        ],
        chapterMatch: ChapterBookDetails(
          workId: 'w',
          title: 'Shatter Me',
          audioProgressSec: 18000,
          audioProgressRecordedAt: DateTime(2026, 12, 23),
          readingStatus: 'reading',
        ),
      );
      final withProgress = LibraryController.withChapterProgress(book);
      expect(withProgress.position, const Duration(hours: 5));
      expect(withProgress.isInProgress, isTrue);
      // Chapter 1 is behind it; the time left counts from 5 h, not the start.
      expect(withProgress.completedChapters, [0]);
      expect(withProgress.remaining, const Duration(hours: 5));

      // Taken from Chapter before this was fixed: its chapters are ticked too.
      final earlier = LibraryController.withChapterProgress(
        book.copyWith(
          position: const Duration(hours: 5),
          lastPlayedAt: DateTime(2026, 12, 23),
        ),
      );
      expect(earlier.completedChapters, [0]);
      expect(earlier.position, const Duration(hours: 5));

      // A time past this file's end (a longer edition) stops at its end.
      final longer = LibraryController.withChapterProgress(
        Audiobook(
          id: 'd2',
          filePath: '',
          fileName: 'd2',
          fileSizeBytes: 0,
          title: 'Shatter Me',
          duration: const Duration(hours: 10),
          chapterMatch: ChapterBookDetails(
            workId: 'w',
            title: 'Shatter Me',
            audioProgressSec: 11 * 3600,
            audioProgressRecordedAt: DateTime(2026, 12, 23),
          ),
        ),
      );
      expect(longer.position, const Duration(hours: 10));
    });
  });

  group('Past bug', () {
    test('played to its end here and read in Chapter: finished', () async {
      final t = await TestPrologue.start([
        bookOf(
          'b',
          match: _dune(),
          position: const Duration(minutes: 100),
          lastPlayedAt: DateTime(2026, 12, 23),
        ),
      ]);
      expect(t.book().isInProgress, isTrue);
      t.chapter.books = [_dune(status: 'read')];
      await t.library.syncWithChapter();
      expect(t.book().isCompleted, isTrue);
    });
  });

  group('Edge case', () {
    test('an older time in Chapter does not move the book back', () async {
      final t = await TestPrologue.start([
        bookOf(
          'b',
          match: _dune(),
          position: const Duration(minutes: 60),
          lastPlayedAt: DateTime(2026, 12, 23),
        ),
      ]);
      t.chapter.books = [_dune(progressSec: 600, day: 1)];
      await t.library.syncWithChapter();
      expect(t.book().position, const Duration(minutes: 60));
    });

    test('coming back to the app fetches at most once a minute', () async {
      final t = await TestPrologue.start([bookOf('b', match: _dune())]);
      final at = DateTime(2026, 12, 23, 19);
      await t.library.syncOnResume(now: at);
      final after = t.chapter.fullFetches;
      await t.library.syncOnResume(now: at.add(const Duration(seconds: 30)));
      expect(t.chapter.fullFetches, after);
      await t.library.syncOnResume(now: at.add(const Duration(minutes: 2)));
      expect(t.chapter.fullFetches, greaterThan(after));
    });
  });

  group('Nothing there', () {
    test('a book Chapter has no progress for stays not started', () async {
      final t = await TestPrologue.start([bookOf('b', match: _dune())]);
      t.chapter.books = [_dune()];
      await t.library.syncWithChapter();
      expect(t.book().hasStarted, isFalse);
    });
  });
}
