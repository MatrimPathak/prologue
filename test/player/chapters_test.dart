import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/theme/chapter_theme.dart';
import 'package:prologue/widgets/chapter_components.dart';

import '../support/fakes.dart';

const _m = Duration(minutes: 1);

void main() {
  /// Ten chapters of ten minutes, playing from [at].
  Future<TestPrologue> playing({
    Duration at = Duration.zero,
    List<int> completed = const [],
    int chapters = 10,
  }) async {
    final t = await TestPrologue.start([
      bookOf('b', position: at, chapters: chapters, completed: completed),
    ]);
    await t.play();
    return t;
  }

  group('Works', () {
    test('shows the chapter playing, its place and its length', () async {
      final t = await playing(at: _m * 23);
      expect(t.player.currentChapterIndex, 2);
      expect(t.player.currentChapter!.title, 'Chapter 3');
      expect(t.player.chapterPosition, _m * 3);
      expect(t.player.chapterDuration, _m * 10);
    });

    test('Next goes on one chapter and tells the notification', () async {
      final t = await playing();
      await t.player.nextChapter();
      expect(t.player.position, _m * 10);
      expect(t.engine.lastNotifiedChapterTitle, 'Chapter 2');
      expect(t.engine.lastNotifiedChapterStart, _m * 10);
      expect(t.engine.lastNotifiedChapterEnd, _m * 20);
    });

    test('Previous restarts a chapter, then goes back one', () async {
      final t = await playing(at: _m * 13);
      await t.player.previousChapter();
      expect(t.player.position, _m * 10);
      await t.player.previousChapter();
      expect(t.player.currentChapterIndex, 0);
    });

    test('playing on into the next chapter finishes the last one', () async {
      final t = await playing(at: _m * 9);
      await t.listen(_m * 2);
      expect(t.book().completedChapters, [0]);
    });

    test('stop at the end of the chapter: stops there, once', () async {
      final t = await playing(at: _m * 9);
      await t.player.setPauseAfterChapter(true);
      t.engine.emitPosition(_m * 10 + const Duration(seconds: 1));
      await settle();
      expect(t.player.isPlaying, isFalse);
      expect(t.player.position, _m * 10);
      expect(t.book().completedChapters, [0]);
    });

    test('the seek bar moves inside the chapter', () async {
      final t = await playing(at: _m * 20);
      await t.player.seekWithinChapter(_m * 3);
      expect(t.player.position, _m * 23);
    });

    test('a chapter picked from the list plays', () async {
      final t = await TestPrologue.start([bookOf('b', chapters: 10)]);
      await t.player.playChapter(t.book(), 1);
      expect(t.player.position, _m * 10);
      expect(t.player.isPlaying, isTrue);
    });

    test('a chapter left partway plays on from there', () async {
      final t = await playing(at: _m * 46);
      await t.player.playChapter(t.book(), 7);
      expect(t.player.position, _m * 70);
      await t.player.playChapter(t.book(), 4);
      expect(t.player.position, _m * 46);
    });

    test('marking another chapter finished keeps the place', () async {
      final t = await playing(at: _m * 35);
      await t.player.setChapterStatus(t.book(), 0, finished: true);
      expect(t.book().completedChapters, [0]);
      expect(t.player.position, _m * 35);
    });

    test('marking the chapter playing finished goes on to the next', () async {
      final t = await playing(at: _m * 35);
      await t.player.setChapterStatus(t.book(), 3, finished: true);
      expect(t.book().completedChapters, [3]);
      expect(t.player.position, _m * 40);
    });

    test('marking the chapter playing not started goes to its start', () async {
      final t = await playing(at: _m * 35, completed: [3]);
      await t.player.setChapterStatus(t.book(), 3, finished: false);
      expect(t.book().completedChapters, isEmpty);
      expect(t.player.position, _m * 30);
      expect(t.player.isPlaying, isFalse);
    });

    test('mark this and previous finished', () async {
      final t = await playing(at: _m * 35);
      await t.player.markChaptersFinishedUpTo(t.book(), 1);
      expect(t.book().completedChapters, [0, 1]);
      expect(t.player.position, _m * 35, reason: 'playing past them');
      await t.player.markChaptersFinishedUpTo(t.book(), 4);
      expect(t.book().completedChapters, [0, 1, 2, 3, 4]);
      expect(t.player.position, _m * 50, reason: 'it was among them');
    });

    test('swiping the bar changes chapter, without starting to play', () async {
      final t = await TestPrologue.start([
        bookOf('b', chapters: 3, position: _m * 15),
      ]);
      await t.player.swipeChapter(t.book(), next: true);
      expect(t.player.position, _m * 20);
      expect(t.player.isPlaying, isFalse);
      expect(t.book().completedChapters, isEmpty, reason: 'swiped past');
      await t.player.swipeChapter(t.book(), next: false);
      expect(t.player.currentChapterIndex, 1);
    });

    testWidgets('a chapter left partway shows how far it was heard', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ChapterTheme.light(),
          home: const Scaffold(
            body: ChapterPlaceProgress(
              heard: Duration(minutes: 4),
              length: Duration(minutes: 10),
            ),
          ),
        ),
      );
      expect(find.text('04:00 / 10:00 • 40%'), findsOneWidget);
    });
  });

  group('Wrong input', () {
    test('a chapter number that is not there is ignored', () async {
      final t = await playing(at: _m * 5);
      for (final i in [-1, 10, 99]) {
        await t.player.goToChapter(i);
        await t.player.playChapter(t.book(), i);
        await t.player.setChapterStatus(t.book(), i, finished: true);
        await t.player.markChaptersFinishedUpTo(t.book(), i);
      }
      expect(t.player.position, _m * 5);
      expect(t.book().completedChapters, isEmpty);
    });

    test('the seek bar cannot leave its chapter', () async {
      final t = await playing(at: _m * 20);
      await t.player.seekWithinChapter(_m * 50);
      expect(t.player.position, _m * 30);
    });
  });

  group('Nothing there', () {
    test('a book without chapters has no chapter controls', () async {
      final t = await playing(chapters: 0, at: _m * 5);
      expect(t.player.hasChapters, isFalse);
      expect(t.player.currentChapter, isNull);
      await t.player.nextChapter();
      await t.player.swipeChapter(t.book(), next: true);
      expect(t.player.position, _m * 5);
      await t.player.seekWithinChapter(_m * 7);
      expect(t.player.position, _m * 7, reason: 'the bar is the whole book');
    });
  });

  group('Edge case', () {
    test('Next in the last chapter and Previous in the first', () async {
      final t = await playing(at: _m * 95);
      await t.player.nextChapter();
      expect(t.player.position, _m * 95);
      await t.player.goToChapter(0);
      await t.player.previousChapter();
      expect(t.player.position, Duration.zero);
    });

    test('Next in the last seconds of a chapter finishes it', () async {
      final t = await playing(at: const Duration(minutes: 29, seconds: 50));
      await t.player.nextChapter();
      expect(t.book().completedChapters, [2]);
    });

    test('tapping the chapter that is playing changes nothing', () async {
      final t = await playing(at: _m * 46);
      await t.player.playChapter(t.book(), 4);
      expect(t.player.position, _m * 46);
    });

    test('the last chapter ticked finishes the book', () async {
      final t = await playing(at: _m * 35, chapters: 4, completed: [0, 1, 2]);
      await t.player.setChapterStatus(t.book(), 3, finished: true);
      expect(t.book().isCompleted, isTrue);
      expect(t.book().progress, 1);
    });

    test('unticking one chapter of a finished book reopens it', () async {
      final t = await TestPrologue.start([
        bookOf('b', chapters: 4, finished: true, completed: [0, 1, 2, 3]),
      ]);
      await t.player.setChapterStatus(t.book(), 1, finished: false);
      expect(t.book().isCompleted, isFalse);
      expect(t.book().completedChapters, [0, 2, 3]);
    });

    test('a place in a chapter goes once it is finished or put back', () async {
      final t = await playing(at: _m * 43);
      await t.player.playChapter(t.book(), 7);
      expect(t.book().chapterResumeAt(4), _m * 43);
      await t.player.setChapterStatus(t.book(), 4, finished: true);
      expect(t.book().chapterResumeAt(4), _m * 40);
      await t.player.seekTo(_m * 15);
      await t.player.playChapter(t.book(), 2);
      expect(t.book().chapterStops, isNotEmpty);
      await t.player.markBookNotStarted(t.book());
      expect(t.book().chapterStops, isEmpty);
    });

    test('a place in a chapter outlasts a scan of the file', () {
      final heard = bookOf(
        'b',
        chapters: 10,
        position: _m * 70,
      ).withChapterStop(_m * 46);
      final again = bookOf('b', chapters: 10).withListeningOf(heard);
      expect(again.chapterResumeAt(4), _m * 46);
    });
  });

  group('Past bug', () {
    test('jumping over chapters does not finish them', () async {
      final t = await playing(chapters: 4);
      await t.player.playChapter(t.book(), 2);
      expect(t.book().completedChapters, isEmpty);
      t.engine.emitPosition(const Duration(minutes: 30, seconds: 5));
      await settle();
      expect(t.book().completedChapters, [2]);
      // Chapter 3 and two minutes of chapter 4, out of 100.
      expect(t.book().progressAt(_m * 32), closeTo(0.12, 0.001));
    });

    test('chapters added while playing are followed from there on', () async {
      final t = await TestPrologue.start([bookOf('b', position: _m * 43)]);
      await t.play();
      t.scanner.found = [bookOf('b', chapters: 10)];
      await t.library.syncLibrary();
      expect(t.book().completedChapters, [0, 1, 2, 3]);
      expect(t.engine.currentPosition, _m * 43, reason: 'not disturbed');
      for (final m in [51, 61, 71]) {
        t.engine.emitPosition(_m * m);
        await settle();
      }
      expect(t.book().completedChapters, [0, 1, 2, 3, 4, 5, 6]);
      expect(t.book().progressAt(t.player.position), closeTo(0.71, 0.001));
    });
  });
}
