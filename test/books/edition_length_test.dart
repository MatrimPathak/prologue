import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_sync_service.dart';

import '../support/fakes.dart';

const _old = 46980; // 13h 03m, as first entered in the catalogue
const _right = 44110; // 12h 15m, the file's

Map<String, dynamic> _catalog(
  String id, {
  Object? sec = _right,
  String format = 'audible',
  String? isbn,
  List<String> files = const [],
}) => {
  'id': id,
  'format': format,
  'audioDurationSec': ?sec,
  'isbn13': ?isbn,
  'driveFileIds': files,
};

Map<String, dynamic> _mine(
  String id, {
  Object? sec = _old,
  Object? own,
  String format = 'audible',
  String? isbn,
}) => {
  '_docId': id,
  'workId': 'w',
  'format': format,
  'audioDurationSec': ?sec,
  'audioDurationOverride': ?own,
  'isbn13': ?isbn,
};

ChapterBookDetails _details({
  List<Map<String, dynamic>>? catalog,
  List<Map<String, dynamic>> mine = const [],
  String? active,
}) => ChapterBookRecordBuilder.buildBookDetails(
  workId: 'w',
  libraryData: {'title': 'Throne of Glass', 'activeEditionId': ?active},
  chapterWorkData: catalog == null
      ? null
      : {'title': 'Throne of Glass', 'editions': catalog},
  userEditionsById: {for (final e in mine) e['_docId'] as String: e},
)!;

/// How long Prologue takes an audiobook edition to be.
void main() {
  group('Past bug', () {
    test("a length corrected in Chapter's catalogue replaces the reader's "
        'copy of the old one', () {
      final d = _details(catalog: [_catalog('a')], mine: [_mine('a')]);
      expect(d.audioDurationSec, _right);
    });

    test('also when the print edition is the one being read', () {
      final d = _details(
        catalog: [
          _catalog('p', format: 'paperback', sec: null),
          _catalog('a'),
        ],
        mine: [
          _mine('p', format: 'paperback', sec: null),
          _mine('a'),
        ],
        active: 'p',
      );
      expect(d.audioDurationSec, _right);
    });

    test('and for each recording of a book with several', () {
      final d = _details(
        catalog: [
          _catalog('a', files: ['f1']),
          _catalog('b', sec: 30000, files: ['f2']),
        ],
        mine: [_mine('a'), _mine('b', sec: 1000)],
      );
      expect(
        {for (final r in d.recordings) r.id: r.durationSec},
        {'a': _right, 'b': 30000},
      );
    });
  });

  group('Works', () {
    test('a length the reader set themselves always wins', () {
      final d = _details(
        catalog: [_catalog('a')],
        mine: [_mine('a', own: 50000)],
      );
      expect(d.audioDurationSec, 50000);
    });

    test('and wins for its own recording only', () {
      final d = _details(
        catalog: [
          _catalog('a', files: ['f1']),
          _catalog('b', sec: 30000, files: ['f2']),
        ],
        mine: [_mine('a', own: 50000), _mine('b')],
      );
      expect(
        {for (final r in d.recordings) r.id: r.durationSec},
        {'a': 50000, 'b': 30000},
      );
    });

    test('the same edition saved under another id is known by its ISBN', () {
      final d = _details(
        catalog: [
          _catalog('x', sec: 999),
          _catalog('a', isbn: '9781526635211'),
        ],
        mine: [_mine('isbn:9781526635211', isbn: '9781526635211')],
      );
      expect(d.audioDurationSec, _right);
    });
  });

  group('Wrong input', () {
    for (final bad in <Object?>[null, 0, -5, 'long']) {
      test('a catalogue length of $bad leaves the reader\'s copy', () {
        final d = _details(
          catalog: [_catalog('a', sec: bad)],
          mine: [_mine('a')],
        );
        expect(d.audioDurationSec, _old);
      });
    }

    test('an override of 0 is no override', () {
      final d = _details(catalog: [_catalog('a')], mine: [_mine('a', own: 0)]);
      expect(d.audioDurationSec, _right);
    });
  });

  group('Nothing there', () {
    test("no catalogue: the reader's copy is kept", () {
      expect(_details(mine: [_mine('a')]).audioDurationSec, _old);
    });

    test("no copy of the reader's: the catalogue's", () {
      expect(_details(catalog: [_catalog('a')]).audioDurationSec, _right);
    });

    test('no length anywhere is no length', () {
      final d = _details(
        catalog: [_catalog('a', sec: null)],
        mine: [_mine('a', sec: null)],
      );
      expect(d.audioDurationSec, isNull);
    });
  });

  group('Edge case', () {
    test("another edition's length is not taken for the reader's", () {
      final d = _details(
        catalog: [_catalog('other', sec: 20000)],
        mine: [_mine('a')],
      );
      expect(d.audioDurationSec, _old);
    });

    test('a book finished at the old, longer end stays finished', () async {
      ChapterBookDetails match(int sec) => ChapterBookDetails(
        workId: 'w',
        title: 'Throne of Glass',
        readingStatus: 'read',
        audioDurationSec: sec,
        audioProgressSec: _old,
        audioProgressRecordedAt: DateTime.utc(2026, 12, 20),
      );
      final t = await TestPrologue.start([
        bookOf(
          'b',
          title: 'Throne of Glass',
          match: match(_old),
        ).copyWith(position: const Duration(seconds: _old), isCompleted: true),
      ]);
      t.chapter.books = [match(_right)];
      await t.library.syncWithChapter();
      expect(t.book().isCompleted, isTrue);
      expect(t.book().position, const Duration(seconds: _old));
      expect(t.book().progress, 1);
    });
  });
}
