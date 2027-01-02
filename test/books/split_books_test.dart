import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audio_parts.dart';
import 'package:prologue/models/audiobook.dart';

import '../support/fakes.dart';

const _m = Duration(minutes: 1);
const _match = ChapterBookDetails(
  workId: 'b13',
  title: 'Binding 13',
  authors: ['Chloe Walsh'],
);

/// One of the two files of Binding 13: 150 and 50 minutes.
Audiobook _part(
  int n, {
  Duration position = Duration.zero,
  bool finished = false,
  ChapterBookDetails? match = _match,
  int chapters = 0,
}) => bookOf(
  'p$n',
  title: 'Binding 13: Part ${n == 1 ? 'One' : 'Two'}: Boys of Tommen, Book 1',
  author: 'Chloe Walsh',
  duration: _m * (n == 1 ? 150 : 50),
  position: position,
  finished: finished,
  match: match,
  chapters: chapters,
);

/// A book in several audiobook files.
void main() {
  ChapterBookProgress at(int minutes) => ChapterBookProgress(
    readingStatus: 'reading',
    audioProgressSec: minutes * 60,
    audioProgressRecordedAt: DateTime.now().add(_m),
  );

  group('Works', () {
    test('the part is read from real titles', () {
      for (final (title, base, n) in [
        ('Binding 13: Part One: Boys of Tommen, Book 1', 'Binding 13', 1),
        ('Binding 13- Part 2 (Boys of Tommen #1)', 'Binding 13', 2),
        ('Binding 13 (Part 2 of 2)', 'Binding 13', 2),
        ('The Stand, Part III', 'The Stand', 3),
      ]) {
        expect(splitAudioPart(title), (base, n));
      }
    });

    test('the files are one book, shown once in lists', () {
      final other = bookOf('o', title: 'Twisted 3');
      final all = [_part(2), other, _part(1)];
      expect(
        [for (final (n, b) in audioPartsOf(all.first, all)) '$n:${b.id}'],
        ['1:p1', '2:p2'],
      );
      expect(audioPartsOf(other, all), hasLength(1));
      expect([for (final b in collapseAudioParts(all)) b.id], ['o', 'p1']);
    });

    test('progress counts each file by its length', () {
      final parts = [_part(1, finished: true), _part(2, position: _m * 10)];
      final saved = progressAcrossParts(parts.last, parts);
      expect(saved.fraction, closeTo(0.8, 1e-9));
      expect(saved.remaining, _m * 40);
      expect(saved.isCompleted, isFalse);
      final live = progressAcrossParts(parts.last, parts, liveFraction: 0.5);
      expect(live.fraction, closeTo(0.875, 1e-9));
    });

    test('a place reached elsewhere lands in the right file', () async {
      final t = await TestPrologue.start([_part(1, chapters: 15), _part(2)]);
      t.chapter.progress = {'b13': at(170)};
      await t.library.refreshProgress();
      expect(t.book('p1').isCompleted, isTrue);
      expect(t.book('p1').completedChapters, hasLength(15));
      expect(t.book('p2').position, _m * 20);
      expect(t.library.progressOf(t.book('p2')).fraction, closeTo(0.85, 1e-9));
    });
  });

  group('Wrong input', () {
    test('"part" in an ordinary title is not a part', () {
      expect(splitAudioPart('Part of Your World').$2, isNull);
      expect(splitAudioPart('A Court of Mist and Fury').$2, isNull);
    });
  });

  group('Nothing there', () {
    test('with one of its files missing, a part is still a book', () {
      final only = _part(2);
      expect(audioPartsOf(only, [only]), hasLength(1));
      expect(collapseAudioParts([only]), [only]);
    });
  });

  group('Edge case', () {
    test('parts that are their own books in Chapter keep their own time', () {
      Audiobook part(int n) => _part(
        n,
        match: ChapterBookDetails(
          workId: 'w$n',
          title: 'Steel and Snow',
          partOfId: 'storm',
          partNumber: n,
        ),
      );
      final place = PlaceInWholeBook(part(2), [part(1), part(2)]);
      expect(place.before, Duration.zero);
      expect(place.total, _m * 50);
    });

    test('a place in the first file leaves the second alone', () async {
      final t = await TestPrologue.start([_part(1), _part(2)]);
      t.chapter.progress = {'b13': at(100)};
      await t.library.refreshProgress();
      expect(t.book('p1').position, _m * 100);
      expect(t.book('p2').hasStarted, isFalse);
    });
  });

  group('Past bug', () {
    test('the end of the first file is not the end of the book', () async {
      final t = await TestPrologue.start([_part(1), _part(2)]);
      await t.play('p1');
      await t.playToEnd();
      final first = t.chapter.written.single;
      expect(first.isCompleted, isFalse);
      expect((first.endPositionSec, first.totalDurationSec), (9000, 12000));
      expect(t.player.currentBook!.id, 'p2', reason: 'plays on');

      // The second file goes on from there, and ends the book.
      await settle();
      await t.playToEnd();
      final last = t.chapter.written.last;
      expect(last.isCompleted, isTrue);
      expect((last.startPositionSec, last.endPositionSec), (9000, 12000));
      expect(t.library.allBooks.every((b) => b.isCompleted), isTrue);
    });

    test("Prologue's own report, read back, moves nothing", () async {
      final t = await TestPrologue.start([
        _part(1, finished: true),
        _part(2, position: _m * 10),
      ]);
      t.chapter.progress = {'b13': at(160)};
      await t.library.refreshProgress();
      expect(t.book('p2').position, _m * 10);
    });

    test('Mark as finished on the open file finishes them all', () async {
      final t = await TestPrologue.start([_part(1), _part(2)]);
      await t.play('p1');
      await t.player.markWholeBookFinished(t.book('p1'));
      await settle();
      expect(t.library.allBooks.every((b) => b.isCompleted), isTrue);
      expect(t.chapter.written.where((s) => s.isCompleted), hasLength(1));
    });
  });
}
