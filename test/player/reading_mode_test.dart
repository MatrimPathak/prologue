import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';

import '../support/fakes.dart';

const _m = Duration(minutes: 1);

/// Chapter's reading mode, playing an audiobook through Prologue.
void main() {
  Future<(TestPrologue, Future<Map> Function(String, [Map<String, dynamic>]))>
  start() async {
    final t = await TestPrologue.start([
      bookOf(
        'b',
        chapters: 10,
        match: const ChapterBookDetails(workId: 'w', title: 'Heir of Fire'),
      ),
    ]);
    Future<Map> ask(String name, [Map<String, dynamic>? with_]) async {
      final answer = await t.engine.bridgeCommandHandler!(name, with_) as Map;
      await settle();
      return answer;
    }

    return (t, ask);
  }

  group('Works', () {
    test('starts a book by its Chapter id, at a place', () async {
      final (t, ask) = await start();
      await ask('start_book', {'workId': 'w', 'positionMs': 720000});
      final now = await ask('get_snapshot');
      expect(t.player.isPlaying, isTrue);
      expect(now['bookId'], 'b');
      expect(now['positionMs'], 720000);
      expect((now['chapterIndex'], now['chapterTitle']), (1, 'Chapter 2'));
      expect((now['chapterCount'], now['durationMs']), (10, 6000000));
    });

    test('moves, changes speed and changes chapter', () async {
      final (t, ask) = await start();
      await ask('start_book', {'bookId': 'b'});
      await ask('seek_book', {'positionMs': 60000});
      expect(t.player.position, _m);
      await ask('set_speed', {'speed': 1.5});
      expect(t.player.speed, 1.5);
      await ask('skip_chapter');
      expect(t.player.position, _m * 10);
      await ask('skip_chapter', {'next': false});
      expect(t.player.position, _m, reason: 'where chapter 1 was left');
    });

    test('the time is logged by Chapter, not twice', () async {
      final (t, ask) = await start();
      await ask('start_book', {'bookId': 'b', 'fromReadingMode': true});
      await t.listen(_m * 5);
      final end = await ask('pause_and_snapshot');
      expect(end['positionMs'], 300000);
      expect(t.player.isPlaying, isFalse);
      expect(t.book().position, _m * 5);
      expect(t.chapter.written, isEmpty);

      // Listening here afterwards is Prologue's again.
      await t.player.togglePlayPause();
      await settle();
      await t.listen(_m);
      await t.player.togglePlayPause();
      await settle();
      expect(t.chapter.written.single.activeDurationSec, 60);
    });

    test('a book can be got ready without playing', () async {
      final (t, ask) = await start();
      final now = await ask('start_book', {'bookId': 'b', 'autoPlay': false});
      expect((now['hasBook'], now['isPlaying']), (true, false));
      expect(t.player.isPlaying, isFalse);
    });
  });

  group('Wrong input', () {
    test('a book that is not here is not found', () async {
      final (t, ask) = await start();
      expect(await ask('start_book', {'workId': 'other'}), {'found': false});
      expect(t.player.currentBook, isNull);
    });

    test('commands without their numbers change nothing', () async {
      final (t, ask) = await start();
      await ask('start_book', {'bookId': 'b', 'positionMs': 60000});
      await ask('seek_book', {});
      await ask('set_speed', {});
      expect((t.player.position, t.player.speed), (_m, 1.0));
    });

    test('an unknown command answers nothing', () async {
      final (t, _) = await start();
      expect(await t.engine.bridgeCommandHandler!('dance', null), isNull);
    });
  });

  group('Nothing there', () {
    test('with no book open, says so', () async {
      final (_, ask) = await start();
      expect(await ask('get_snapshot'), {'hasBook': false});
    });
  });
}
