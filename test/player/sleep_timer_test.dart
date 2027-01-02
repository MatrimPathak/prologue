import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  Future<TestPrologue> playing() async {
    final t = await TestPrologue.start([
      bookOf('b', chapters: 10, position: const Duration(minutes: 9)),
    ]);
    await t.play();
    return t;
  }

  group('Works', () {
    test('pauses when the time is up, and turns itself off', () async {
      final t = await playing();
      t.player.setSleepTimer(const Duration(milliseconds: 200));
      expect(t.player.hasSleepTimer, isTrue);
      expect(t.player.isPlaying, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(t.player.isPlaying, isFalse);
      expect(t.player.hasSleepTimer, isFalse);
    });

    test('shows the time left', () async {
      final t = await playing();
      t.player.setSleepTimer(const Duration(minutes: 30));
      expect(t.player.sleepRemaining!.inMinutes, inInclusiveRange(29, 30));
    });

    test('end of chapter: stops there, and only this once', () async {
      final t = await playing();
      t.player.setSleepAtEndOfChapter(true);
      await t.listen(const Duration(minutes: 2));
      expect(t.player.isPlaying, isFalse);
      expect(t.player.sleepAtEndOfChapter, isFalse);
      expect(t.book().completedChapters, [0]);
    });

    test('end of book: turns itself off when the book ends', () async {
      final t = await playing();
      t.player.setSleepAtEndOfBook(true);
      await t.playToEnd();
      expect(t.player.sleepAtEndOfBook, isFalse);
      expect(t.player.isPlaying, isFalse);
    });
  });

  group('Edge case', () {
    test('Off cancels it', () async {
      final t = await playing();
      t.player.setSleepTimer(const Duration(milliseconds: 200));
      t.player.setSleepTimer(null);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(t.player.isPlaying, isTrue);
      expect(t.player.sleepRemaining, isNull);
    });

    test('choosing one kind replaces the other', () async {
      final t = await playing();
      t.player.setSleepTimer(const Duration(minutes: 5));
      t.player.setSleepAtEndOfBook(true);
      expect(t.player.sleepRemaining, isNull);
      t.player.setSleepAtEndOfChapter(true);
      expect(t.player.sleepAtEndOfBook, isFalse);
      t.player.setSleepTimer(const Duration(minutes: 5));
      expect(t.player.sleepAtEndOfChapter, isFalse);
    });
  });
}
