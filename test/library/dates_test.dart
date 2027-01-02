import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/services/chapter_sync_service.dart';

import '../support/fakes.dart';

final _may1 = DateTime(2026, 5, 1);
final _may9 = DateTime(2026, 5, 9);

ChapterBookDetails _read({DateTime? started, DateTime? finished}) =>
    ChapterBookDetails(
      workId: 'w',
      title: 'Heir of Fire',
      readingStatus: 'read',
      startedAt: started,
      finishedAt: finished,
    );

/// When a book was started and finished.
void main() {
  group('Works', () {
    test('a listen dates itself, and loses its dates when put back', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      expect(t.library.datesOf(t.book()), (started: null, finished: null));
      await t.library.updatePlaybackProgress(
        'b',
        position: const Duration(minutes: 5),
      );
      expect(t.library.datesOf(t.book()).started, isNotNull);
      expect(t.library.datesOf(t.book()).finished, isNull);
      await t.library.markBookFinished('b');
      expect(t.library.datesOf(t.book()).finished, isNotNull);
      await t.library.markBookNotStarted('b');
      expect(t.library.datesOf(t.book()), (started: null, finished: null));
    });

    test("Chapter's dates win over the phone's", () async {
      final t = await TestPrologue.start([
        bookOf(
          'b',
          finished: true,
          match: _read(started: _may1, finished: _may9),
        ).copyWith(startedAt: DateTime(2026, 6), finishedAt: DateTime(2026, 7)),
      ]);
      expect(t.library.datesOf(t.book()), (started: _may1, finished: _may9));
    });

    test('a date set here is sent to Chapter', () async {
      final t = await TestPrologue.start([
        bookOf('b', finished: true, match: _read()),
      ]);
      await t.library.setDates(t.book(), (started: _may1, finished: _may9));
      expect(t.library.datesOf(t.book()), (started: _may1, finished: _may9));
      expect(t.chapter.written.single.dates, (started: _may1, finished: _may9));
      expect(t.chapter.written.single.isCompleted, isTrue);
    });

    test('the dates read from Chapter are those of the latest read', () {
      final dates = FirestoreChapterDataSource.latestReadDates([
        {
          'workId': 'w',
          'ordinal': 2,
          'startedAt': '2026-12-01T00:00:00.000Z',
          'outcome': 'inProgress',
        },
        {
          'workId': 'w',
          'ordinal': 1,
          'startedAt': '2026-01-01T00:00:00.000Z',
          'finishedAt': '2026-02-01T00:00:00.000Z',
          'outcome': 'finished',
        },
      ]);
      expect(dates['w']!.startedAt, DateTime.utc(2026, 12));
      expect(dates['w']!.finishedAt, isNull);
    });
  });

  group('Wrong input', () {
    test('a finish before the start moves the start back', () async {
      final t = await TestPrologue.start([
        bookOf('b', finished: true, match: _read()),
      ]);
      final early = DateTime(2026, 4, 2);
      await t.library.setDates(t.book(), (started: _may1, finished: early));
      expect(t.library.datesOf(t.book()), (started: early, finished: early));
    });
  });

  group('Nothing there', () {
    test('a book not in Chapter keeps its dates on the phone', () async {
      final t = await TestPrologue.start([bookOf('b', finished: true)]);
      await t.library.setDates(t.book(), (started: _may1, finished: _may9));
      expect((await t.storage.loadAudiobooks()).single.startedAt, _may1);
      expect(t.chapter.written, isEmpty);
    });
  });

  group('Offline and errors', () {
    test("Chapter's old date does not return while a change waits", () async {
      final match = _read(started: _may1, finished: _may9);
      final t = await TestPrologue.start([
        bookOf('b', finished: true, match: match),
      ]);
      t.chapter
        ..books = [match]
        ..progress = {
          'w': ChapterBookProgress(
            readingStatus: 'read',
            startedAt: _may1,
            finishedAt: _may9,
          ),
        }
        ..nextResult = ListeningWriteResult.failed;
      await t.library.setDates(t.book(), (started: null, finished: _may9));
      await t.library.refreshProgress();
      expect(t.library.datesOf(t.book()), (started: null, finished: _may9));
      await t.library.syncWithChapter();
      expect(t.library.datesOf(t.book()), (started: null, finished: _may9));
      t.chapter.nextResult = ListeningWriteResult.written;
      await t.library.flushListeningOutbox();
      expect(t.chapter.written.last.dates, (started: null, finished: _may9));
    });

    test('a waiting change of dates survives a restart', () {
      final at = DateTime.utc(2026, 12, 30);
      final dates = (started: at, finished: null as DateTime?);
      final waiting = ListeningSession(
        id: 'i',
        eventId: 'e',
        bookId: 'b',
        workId: 'w',
        startedAt: at,
        endedAt: at,
        activeDurationSec: 0,
        startPositionSec: 0,
        endPositionSec: 0,
        dates: dates,
      );
      expect(
        ListeningSession.fromJson(waiting.withAttempt().toJson()).dates,
        dates,
      );
    });
  });

  group('Edge case', () {
    test('a read put back hides its old dates, a new read shows', () async {
      final reset = DateTime(2026, 6);
      final t = await TestPrologue.start([
        bookOf(
          'b',
          match: _read(started: _may1, finished: _may9),
        ).copyWith(resetAt: reset),
      ]);
      expect(t.library.datesOf(t.book()), (started: null, finished: null));

      // An earlier read left in Chapter after the newer one was deleted.
      t.chapter.progress = {
        'w': ChapterBookProgress(
          readingStatus: 'read',
          statusChangedAt: DateTime(2026, 7),
          finishedAt: DateTime(2020, 3, 4),
        ),
      };
      await t.library.refreshProgress();
      expect(t.book().isCompleted, isTrue);
      expect(t.library.datesOf(t.book()).finished, DateTime(2020, 3, 4));
    });

    test('an open read is sent no finish date', () {
      const clock = ChapterHlc(1, 0, 'prologue');
      final dates = (
        started: DateTime.utc(2026, 12, 30),
        finished: null as DateTime?,
      );
      final open = ChapterProgressDocs.readDates(
        dates,
        finished: false,
        clock: clock,
      );
      final done = ChapterProgressDocs.readDates(
        dates,
        finished: true,
        clock: clock,
      );
      expect(open.containsKey('finishedAt'), isFalse);
      expect(done['finishedAt'], isNull);
      expect(done['startedAt'], '2026-12-30T00:00:00.000Z');
      expect((done['fieldClock'] as Map).keys, ['startedAt', 'finishedAt']);
    });
  });

  group('Past bug', () {
    test('a date removed in Chapter goes here too', () async {
      final t = await TestPrologue.start([
        bookOf(
          'b',
          finished: true,
          match: _read(started: _may1, finished: _may9),
        ).copyWith(startedAt: DateTime(2026, 5, 2), finishedAt: _may9),
      ]);
      t.chapter.progress = {
        'w': ChapterBookProgress(readingStatus: 'read', startedAt: _may1),
      };
      await t.library.refreshProgress();
      expect(t.library.datesOf(t.book()), (started: _may1, finished: null));
    });
  });
}
