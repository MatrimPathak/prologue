import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audio_parts.dart';
import 'package:prologue/models/audiobook.dart';

Audiobook _book(String id, String title, String file, {String? workId}) =>
    Audiobook(
      id: id,
      filePath: '/Audiobooks/$file',
      fileName: file,
      title: title,
      author: 'Chloe Walsh',
      fileSizeBytes: 1,
      chapterMatch: workId == null
          ? null
          : ChapterBookDetails(
              workId: workId,
              title: 'Binding 13',
              authors: const ['Chloe Walsh'],
            ),
    );

void main() {
  test('reads the part from real audiobook titles and file names', () {
    expect(splitAudioPart('Binding 13: Part One: Boys of Tommen, Book 1'), (
      'Binding 13',
      1,
    ));
    expect(splitAudioPart('Binding 13- Part 2 (Boys of Tommen #1)'), (
      'Binding 13',
      2,
    ));
    expect(splitAudioPart('Binding 13 (Part 2 of 2)'), ('Binding 13', 2));
    expect(splitAudioPart('The Stand, Part III'), ('The Stand', 3));
    expect(splitAudioPart('Part of Your World').$2, isNull);
    expect(splitAudioPart('A Court of Mist and Fury').$2, isNull);
  });

  test('the two Binding 13 files are one book, shown once in lists', () {
    final p1 = _book(
      'p1',
      'Binding 13: Part One: Boys of Tommen, Book 1',
      'Binding 13- Part 1 (Boys of Tommen #1) (Unabridged).m4b',
      workId: 'b13',
    );
    final p2 = _book(
      'p2',
      'Binding 13: Part Two: Boys of Tommen, Book 1',
      'Binding 13- Part 2 (Boys of Tommen #1) (Unabridged).m4b',
      workId: 'b13',
    );
    final other = _book('o', 'Twisted 3', 'twisted.m4b');
    final all = [p2, other, p1];

    expect(
      [for (final (n, b) in audioPartsOf(p2, all)) '$n:${b.id}'],
      ['1:p1', '2:p2'],
    );
    expect(audioPartsOf(other, all).length, 1);
    expect([for (final b in collapseAudioParts(all)) b.id], ['o', 'p1']);
  });

  test('whole-book progress weights each part and uses the live part', () {
    Audiobook part(String id, int n, Duration len, Duration pos) => Audiobook(
      id: id,
      filePath: '/Audiobooks/b$n.m4b',
      fileName: 'Binding 13- Part $n.m4b',
      title: 'Binding 13: Part ${n == 1 ? 'One' : 'Two'}',
      author: 'Chloe Walsh',
      fileSizeBytes: 1,
      duration: len,
      position: pos,
    );
    final p1 = part(
      'p1',
      1,
      const Duration(hours: 15),
      Duration.zero,
    ).copyWith(isCompleted: true);
    final p2 = part(
      'p2',
      2,
      const Duration(hours: 5),
      const Duration(hours: 1),
    );
    final all = [p1, p2];

    final saved = progressAcrossParts(p2, all);
    expect(saved.fraction, closeTo(16 / 20, 1e-9));
    expect(saved.remaining, const Duration(hours: 4));

    final live = progressAcrossParts(p2, all, liveFraction: 0.5);
    expect(live.fraction, closeTo(17.5 / 20, 1e-9));
    expect(live.isCompleted, isFalse);
  });
}
