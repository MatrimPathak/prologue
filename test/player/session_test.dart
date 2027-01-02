import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_progress.dart';

import '../support/fakes.dart';

const _m = Duration(minutes: 1);
const _match = ChapterBookDetails(
  workId: 'w',
  title: 'Heir of Fire',
  audiobookEditionId: 'e',
);

void main() {
  /// A linked book of ten chapters, playing from [at].
  Future<TestPrologue> playing({
    Duration at = Duration.zero,
    List<int> completed = const [],
    int chapters = 10,
    ChapterBookDetails? match = _match,
  }) async {
    final t = await TestPrologue.start([
      bookOf(
        'b',
        position: at,
        chapters: chapters,
        completed: completed,
        match: match,
      ),
    ]);
    await t.play();
    return t;
  }

  Future<void> pause(TestPrologue t) async {
    await t.player.togglePlayPause();
    await settle();
  }

  group('Works', () {
    test(
      'Chapter hears of it after 15 seconds, then every 5 minutes',
      () async {
        final t = await playing();
        await t.listen(_m * 11);
        expect(t.chapter.places.map((s) => s.endPositionSec), [15, 315, 615]);
        expect(t.chapter.written, isEmpty, reason: 'still listening');
        await pause(t);
        expect(t.chapter.written.single.activeDurationSec, 660);
        expect(
          {...t.chapter.places, ...t.chapter.written}.map((s) => s.id).toSet(),
          hasLength(1),
          reason: 'all about one session',
        );
        expect(t.storage.history, hasLength(1), reason: 'counted once here');
      },
    );

    test('a pause sends what was listened to', () async {
      final t = await playing(at: _m * 20, completed: [0, 1]);
      await t.listen(_m * 5);
      await pause(t);
      final sent = t.chapter.written.single;
      expect((sent.workId, sent.editionId), ('w', 'e'));
      expect(sent.activeDurationSec, 300);
      expect((sent.startPositionSec, sent.endPositionSec), (1200, 1500));
      expect(sent.totalDurationSec, 6000);
      expect(sent.isCompleted, isFalse);
    });

    test('the end of the book sends one finished session', () async {
      final t = await playing(chapters: 0);
      await t.playToEnd();
      final sent = t.chapter.written.single;
      expect((sent.isCompleted, sent.endPositionSec), (true, 6000));
      expect(t.book().isCompleted, isTrue);
    });

    test('listening is kept on the phone for Insights', () async {
      final t = await playing(match: null);
      await t.listen(_m);
      await pause(t);
      expect(t.storage.history.single.activeDurationSec, 60);
      expect(t.chapter.written, isEmpty, reason: 'not linked to Chapter');
    });
  });

  group('Nothing there', () {
    test('leaving Prologue with nothing playing sends nothing', () async {
      final t = await playing();
      await t.listen(_m);
      await pause(t);
      final sent = t.chapter.places.length;
      await t.player.sendPlace();
      expect(t.chapter.places, hasLength(sent));
    });

    test('a book not linked to Chapter sends nothing', () async {
      final t = await playing(match: null);
      await t.listen(_m);
      await pause(t);
      expect(t.chapter.written, isEmpty);
      expect(await t.storage.loadListeningOutbox(), isEmpty);
    });

    test('with Chapter turned off nothing is sent or queued', () async {
      final t = await TestPrologue.start([
        bookOf('b', match: _match),
      ], settings: const AppSettings(audiobooksFolderPath: '/Audiobooks'));
      await t.play();
      await t.listen(_m);
      await pause(t);
      expect(t.chapter.written, isEmpty);
      expect(await t.storage.loadListeningOutbox(), isEmpty);
    });
  });

  group('Offline and errors', () {
    test('a long listen offline waits as one session, not many', () async {
      final t = await playing();
      t.chapter.nextResult = ListeningWriteResult.failed;
      await t.listen(_m * 30);
      expect(await t.storage.loadListeningOutbox(), hasLength(1));
      await pause(t);
      final waiting = (await t.storage.loadListeningOutbox()).single;
      expect(
        (waiting.stillListening, waiting.activeDurationSec),
        (false, 1800),
      );
    });

    test('what could not be sent waits, and goes in order', () async {
      final t = await playing();
      t.chapter.nextResult = ListeningWriteResult.failed;
      await t.listen(_m);
      await pause(t);
      await t.player.togglePlayPause();
      await settle();
      await t.listen(_m * 2);
      await pause(t);
      final waiting = await t.storage.loadListeningOutbox();
      expect(waiting, hasLength(2));
      expect(waiting.first.attempts, greaterThan(0));

      t.chapter.nextResult = ListeningWriteResult.written;
      await t.library.flushListeningOutbox();
      expect(t.chapter.written.map((s) => s.activeDurationSec), [60, 120]);
      expect(await t.storage.loadListeningOutbox(), isEmpty);
    });

    test('signed out, the session waits for the next sign-in', () async {
      final t = await playing();
      t.chapter.nextResult = ListeningWriteResult.signedOut;
      await t.listen(_m);
      await pause(t);
      expect(await t.storage.loadListeningOutbox(), hasLength(1));
      await t.library.signOutChapter();
      t.chapter.nextResult = ListeningWriteResult.written;
      await t.library.signInChapterGoogle();
      expect(t.chapter.written, hasLength(1));
    });

    test('a book taken off the Chapter shelf is not sent again', () async {
      final t = await playing();
      t.chapter.nextResult = ListeningWriteResult.notOnShelf;
      await t.listen(_m);
      await pause(t);
      expect(await t.storage.loadListeningOutbox(), isEmpty);
    });
  });

  group('Edge case', () {
    test('leaving Prologue twice in the same place sends it once', () async {
      final t = await playing();
      await t.listen(_m);
      await t.player.sendPlace();
      await t.player.sendPlace();
      expect(t.chapter.places.map((s) => s.endPositionSec), [15, 60]);
    });

    test('a pause and play again starts the count again', () async {
      final t = await playing();
      await t.listen(_m);
      await pause(t);
      await t.player.togglePlayPause();
      await settle();
      await t.listen(_m);
      expect(t.chapter.places.map((s) => s.endPositionSec), [15, 75]);
      expect(t.chapter.places.map((s) => s.id).toSet(), hasLength(2));
    });

    test('a place waiting to be sent is still one after a restart', () async {
      final t = await playing();
      t.chapter.nextResult = ListeningWriteResult.failed;
      await t.listen(_m);
      final saved = (await t.storage.loadListeningOutbox()).single;
      final again = ListeningSession.fromJson(saved.toJson());
      expect((again.stillListening, again.id), (true, saved.id));
    });

    test('under ten seconds is not a session', () async {
      final t = await playing();
      await t.listen(const Duration(seconds: 5));
      await pause(t);
      expect(t.chapter.written, isEmpty);
      expect(t.storage.history, isEmpty);
    });

    test('switching books sends the first one its own time', () async {
      final t = await TestPrologue.start([
        bookOf('b', match: _match),
        bookOf(
          'c',
          match: const ChapterBookDetails(workId: 'x', title: 'C'),
        ),
      ]);
      await t.play();
      await t.listen(_m);
      await t.play('c');
      expect(t.chapter.written.single.workId, 'w');
      expect(t.chapter.written.single.activeDurationSec, 60);
    });

    test(
      'the end of the file with a chapter missing is not a finish',
      () async {
        final t = await playing(completed: [0, 1, 2]);
        await t.playToEnd();
        expect(t.book().isCompleted, isFalse);
        expect(t.chapter.written.where((s) => s.isCompleted), isEmpty);
      },
    );

    test('playing a finished book again does not finish it twice', () async {
      final t = await playing(chapters: 0);
      await t.playToEnd();
      await t.play();
      await t.listen(_m);
      await pause(t);
      expect(t.chapter.written.map((s) => s.isCompleted), [true, false]);
      expect(t.chapter.written.last.startPositionSec, 0);
    });
  });

  group('Past bug', () {
    test('finishing the book that is open tells Chapter', () async {
      final t = await playing(completed: [0, 1, 2, 3, 4, 5, 6, 7, 8]);
      await t.listen(_m);
      await t.player.setChapterStatus(t.book(), 9, finished: true);
      await settle();
      expect(t.book().isCompleted, isTrue);
      expect(t.player.isPlaying, isFalse);
      expect(t.chapter.written.map((s) => s.isCompleted), [false, true]);
      expect(t.chapter.written.first.activeDurationSec, 60);
    });

    test('Mark as finished on the open book tells Chapter too', () async {
      final t = await playing();
      await t.player.markWholeBookFinished(t.book());
      await settle();
      expect(t.chapter.written.single.isCompleted, isTrue);
    });

    test('a look at another chapter counts only what was finished', () async {
      final t = await playing(at: _m * 23, completed: [0, 1]);
      await t.listen(_m * 2);
      await t.player.goToChapter(8);
      await t.listen(_m * 8);
      expect(t.book().progressAt(t.player.position), 0.25);
      expect(
        t.book().remainingWith(positionOverride: t.player.position),
        _m * 75,
      );
      await pause(t);
      final sent = t.chapter.written.single;
      expect((sent.startPositionSec, sent.endPositionSec), (23 * 60, 25 * 60));
      expect(sent.activeDurationSec, 600);

      // Finishing that chapter adds its ten minutes; going back resumes.
      await t.player.togglePlayPause();
      await settle();
      await t.listen(_m * 3);
      expect(t.book().completedChapters, [0, 1, 8]);
      expect(t.book().progressAt(t.player.position), closeTo(0.36, 0.001));
      await t.player.goToChapter(2);
      expect(t.player.position, _m * 25);
    });

    test('going back to an old chapter loses nothing', () async {
      final t = await playing(at: _m * 23, completed: [0, 1]);
      await t.player.goToChapter(0);
      await t.listen(_m);
      await pause(t);
      expect(t.chapter.written.single.endPositionSec, 23 * 60);

      // Our own report, read back, does not move the listener.
      t.chapter.progress = {
        'w': ChapterBookProgress(
          audioProgressSec: 23 * 60,
          audioProgressRecordedAt: DateTime.now().add(_m),
        ),
      };
      await t.library.refreshProgress();
      expect(t.book().position, _m);
    });

    test('without chapters, a long jump counts after five minutes', () async {
      final t = await playing(at: _m * 23, chapters: 0);
      await t.player.seekTo(_m * 60);
      await t.listen(_m);
      expect(t.book().progress, 0.23);
      await t.listen(_m * 5);
      expect(t.book().progressAt(t.player.position), closeTo(0.66, 0.001));
    });

    test('what was heard before "not started" is sent first', () async {
      final t = await playing();
      await t.listen(_m * 5);
      await t.player.markBookNotStarted(t.book());
      await settle();
      expect(t.chapter.written.map((s) => s.markNotStarted), [false, true]);
      expect(t.chapter.written.first.activeDurationSec, 300);
    });
  });
}
