import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';

import '../support/fakes.dart';

void main() {
  Audiobook part(String id, String word, int n) => Audiobook(
    id: id,
    filePath: '/Audiobooks/b13-$n.m4b',
    fileName: 'Binding 13- Part $n (Boys of Tommen #1).m4b',
    fileSizeBytes: 1,
    title: 'Binding 13: Part $word: Boys of Tommen, Book 1',
    author: 'Chloe Walsh',
    duration: const Duration(hours: 10),
  );

  group('Works', () {
    test('plays from where the book was left', () async {
      final t = await TestPrologue.start([
        bookOf('b', position: const Duration(minutes: 5)),
      ]);
      await t.play();
      expect(t.player.isPlaying, isTrue);
      expect(t.engine.currentPosition, const Duration(minutes: 5));
    });

    test('pausing keeps the place on the phone', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      await t.play();
      await t.listen(const Duration(minutes: 1));
      await t.player.togglePlayPause();
      expect(t.player.isPlaying, isFalse);
      final saved = (await t.storage.loadAudiobooks()).single;
      expect(saved.position, const Duration(minutes: 1));
    });

    test('opening without playing only gets the book ready', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      await t.player.openBook(t.book());
      expect(t.engine.loaded, ['b']);
      expect(t.player.isPlaying, isFalse);
      expect(t.book().lastPlayedAt, isNull);
    });

    test('skips back and forward by the times in Settings', () async {
      final t = await TestPrologue.start([
        bookOf('b', position: const Duration(minutes: 5)),
      ]);
      await t.library.updateSettings(
        t.library.settings.copyWith(
          skipBackSeconds: 10,
          skipForwardSeconds: 45,
        ),
      );
      await t.play();
      await t.player.skipForward();
      expect(t.player.position, const Duration(minutes: 5, seconds: 45));
      await t.player.skipBackward();
      expect(t.player.position, const Duration(minutes: 5, seconds: 35));
    });

    test('the speed is kept for that book only', () async {
      final t = await TestPrologue.start([bookOf('b'), bookOf('c')]);
      await t.play();
      await t.player.setSpeed(1.5);
      expect(t.engine.currentSpeed, 1.5);
      expect(t.book().playbackSpeed, 1.5);
      expect(t.book('c').playbackSpeed, 1);
      await t.play('c');
      expect(t.player.speed, 1);
    });

    test('a bookmark is made where the book is playing', () async {
      final t = await TestPrologue.start([
        bookOf('b', position: const Duration(minutes: 5)),
      ]);
      await t.play();
      await t.player.addBookmarkAtCurrentPosition('Riddles in the dark');
      final mark = t.book().bookmarks.single;
      expect(mark.note, 'Riddles in the dark');
      expect(mark.position, const Duration(minutes: 5));
    });

    test('a book in two files plays on into the second', () async {
      final t = await TestPrologue.start([
        part('p2', 'Two', 2),
        part('p1', 'One', 1),
      ]);
      await t.play('p1');
      t.engine.emitCompletion();
      await settle();
      expect(t.book('p1').isCompleted, isTrue);
      expect(t.player.currentBookId, 'p2');
      expect(t.player.isPlaying, isTrue);
      expect(t.library.progressOf(t.book('p1')).fraction, 0.5);
    });

    test('the last file ends the whole book', () async {
      final t = await TestPrologue.start([
        part('p2', 'Two', 2),
        part('p1', 'One', 1).copyWith(isCompleted: true),
      ]);
      await t.play('p2');
      t.engine.emitCompletion();
      await settle();
      expect(t.player.currentBookId, 'p2');
      expect(t.player.isPlaying, isFalse);
      expect(t.library.progressOf(t.book('p1')).isCompleted, isTrue);
    });
  });

  group('Wrong input', () {
    test('a seek stays inside the book', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      await t.play();
      await t.player.seekTo(const Duration(minutes: -3));
      expect(t.player.position, Duration.zero);
      await t.player.seekTo(const Duration(hours: 9));
      expect(t.player.position, const Duration(minutes: 100));
    });

    test('the speed stays between 0.5x and 2.5x', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      await t.play();
      await t.player.setSpeed(9);
      expect(t.player.speed, 2.5);
      await t.player.setSpeed(0.1);
      expect(t.player.speed, 0.5);
    });
  });

  group('Nothing there', () {
    test('with no book open, the controls do nothing', () async {
      final t = await TestPrologue.start([]);
      await t.player.togglePlayPause();
      await t.player.nextChapter();
      await t.player.previousChapter();
      await t.player.goToChapter(3);
      await t.player.markCompleted();
      await t.player.addBookmarkAtCurrentPosition('x');
      expect(t.player.isPlaying, isFalse);
      expect(t.player.currentBook, isNull);
      expect(t.player.currentChapterIndex, -1);
    });
  });

  group('Offline and errors', () {
    test('a file that will not open says so, and can be tried again', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      t.engine.loadError = StateError('gone');
      await t.play();
      expect(t.player.errorMessage, isNotNull);
      expect((t.player.isPlaying, t.player.isLoading), (false, false));
      t.engine.loadError = null;
      await t.play();
      expect(t.player.errorMessage, isNull);
      expect(t.player.isPlaying, isTrue);
    });
  });

  group('Edge case', () {
    test('switching books saves the place in the first', () async {
      final t = await TestPrologue.start([bookOf('b'), bookOf('c')]);
      await t.play();
      await t.listen(const Duration(minutes: 2));
      await t.play('c');
      expect(t.book().position, const Duration(minutes: 2));
      expect(t.player.currentBookId, 'c');
      expect(t.player.position, Duration.zero);
    });

    test('two books tapped quickly: the last one wins', () async {
      final t = await TestPrologue.start([bookOf('b'), bookOf('c')]);
      unawaited(t.player.openAndPlay(t.book()));
      await t.player.openAndPlay(t.book('c'));
      await settle();
      expect(t.player.currentBookId, 'c');
      expect(t.player.isLoading, isFalse);
    });

    test('a finished book played again starts from the beginning', () async {
      final t = await TestPrologue.start([
        bookOf(
          'b',
          position: const Duration(minutes: 100),
          chapters: 10,
          completed: List.generate(10, (i) => i),
          finished: true,
        ),
      ]);
      await t.play();
      expect(t.engine.currentPosition, Duration.zero);
      expect(t.book().isCompleted, isFalse);
      expect(t.book().completedChapters, isEmpty);
      expect(t.book().progress, 0);
    });

    test('played to its end, Play starts it again', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      await t.play();
      await t.playToEnd();
      expect(t.book().isCompleted, isTrue);
      await t.player.togglePlayPause();
      await settle();
      expect(t.engine.currentPosition, Duration.zero);
      expect(t.book().isCompleted, isFalse);
    });
  });

  group('Past bug', () {
    test('a book that is playing is not shown as loading', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      unawaited(t.player.openAndPlay(t.book()));
      await settle();
      expect((t.player.isPlaying, t.player.isLoading), (true, false));
      await t.player.togglePlayPause();
      unawaited(t.player.togglePlayPause());
      await settle();
      expect((t.player.isPlaying, t.player.isLoading), (true, false));
    });
  });
}
