import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:prologue/models/audio_parts.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/audio_player_service.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/drive_audio_service.dart';

const _a = '1AbCdEfGhIjKlMnOpQrStUvWxYz012345';
const _b = '1ZyXwVuTsRqPoNmLkJiHgFeDcBa543210';

ChapterBookDetails _dune({List<String> files = const [_a]}) =>
    ChapterBookDetails(
      workId: 'w_dune',
      title: 'Dune',
      authors: const ['Frank Herbert'],
      narrator: 'Scott Brick',
      driveFileIds: files,
    );

/// Which books have audio to stream, and how they are listed.
void main() {
  group('Works', () {
    test('stream from drive.usercontent past the virus-scan page', () {
      final uri = driveStreamUri(_a);
      expect(uri.host, 'drive.usercontent.google.com');
      expect(uri.path, '/download');
      expect(uri.queryParameters, {
        'id': _a,
        'export': 'download',
        'confirm': 't',
      });
      expect(driveBookId(_a), 'drive_$_a');
    });

    test('a Drive book streams until downloaded, then plays its file', () {
      final streamed = reconcileDriveBooks(
        chapterBooks: [_dune()],
        existing: const [],
      ).books.single;
      final source = audioSourceFor(streamed);
      expect(source, isA<UriAudioSource>());
      expect((source as UriAudioSource).uri, driveStreamUri(_a));

      final saved = streamed.copyWith(filePath: '/data/drive_audio/x.audio');
      expect(saved.isDownloaded, isTrue);
      expect(
        (audioSourceFor(saved) as UriAudioSource).uri.toFilePath(),
        '/data/drive_audio/x.audio',
      );
    });

    test('reads the audiobook edition\'s Drive files', () {
      final details = ChapterBookRecordBuilder.buildBookDetails(
        workId: 'w_dune',
        libraryData: null,
        chapterWorkData: {
          'title': 'Dune',
          'editions': [
            {'id': 'e1', 'format': 'paperback'},
            // An audio edition without files doesn't hide one that has them.
            {'id': 'e2', 'format': 'audiobook'},
            {
              'id': 'e3',
              'format': 'audible',
              'driveFileIds': [_a, ' ', _b, _a],
            },
          ],
        },
        userEditionsById: const {},
      );
      expect(details!.driveFileIds, [_a, _b]);
      final again = ChapterBookDetails.fromJson(details.toJson());
      expect(again.driveFileIds, [_a, _b]);
    });

    test('lists one book per file, as parts of one book', () {
      final books = reconcileDriveBooks(
        chapterBooks: [
          _dune(files: [_a, _b]),
          const ChapterBookDetails(workId: 'w_none', title: 'No audio'),
        ],
        existing: const [],
      ).books;
      expect(books.map((b) => b.id), [driveBookId(_a), driveBookId(_b)]);
      expect(books.map((b) => b.title), ['Dune, Part 1', 'Dune, Part 2']);
      expect(books.every((b) => b.chapterMatchManual), isTrue);
      expect(books.first.displayAuthor, 'Frank Herbert');
      expect(collapseAudioParts(books), hasLength(1));
      expect(audioPartNumber(books[1]), 2);
    });

    test('keeps progress and downloads, and drops unlisted files', () {
      final first = reconcileDriveBooks(
        chapterBooks: [
          _dune(files: [_a, _b]),
        ],
        existing: const [],
      ).books;
      final listened = [
        first[0].copyWith(
          position: const Duration(minutes: 7),
          filePath: '/saved/a.audio',
        ),
        first[1],
        const Audiobook(
          id: 'local',
          filePath: '/Audiobooks/x.mp3',
          fileName: 'x.mp3',
          fileSizeBytes: 1,
          title: 'Local',
        ),
      ];
      final next = reconcileDriveBooks(
        chapterBooks: [_dune()],
        existing: listened,
      );
      expect(next.books.single.id, driveBookId(_a));
      expect(next.books.single.title, 'Dune');
      expect(next.books.single.position, const Duration(minutes: 7));
      expect(next.books.single.isDownloaded, isTrue);
      expect(next.removed.single.id, driveBookId(_b));

      // The catalogue unread: nothing is dropped.
      final unread = reconcileDriveBooks(
        chapterBooks: const [],
        existing: listened,
        complete: false,
      );
      expect(unread.books, hasLength(2));
      expect(unread.removed, isEmpty);
    });

    test('names the parts, the books held and the collections', () {
      final catalog = <String, Map<String, dynamic>>{
        'storm': {'id': 'storm', 'title': 'A Storm of Swords'},
        'blood': {
          'id': 'blood',
          'title': 'Blood and Gold',
          'partOf': {'bookId': 'storm', 'number': 2},
        },
        'steel': {
          'id': 'steel',
          'title': 'Steel and Snow',
          'partOf': {'bookId': 'storm', 'number': 1},
        },
        'both': {
          'id': 'both',
          'title': 'Bound and Unbound',
          'contains': ['bound', 'unbound', 'gone'],
        },
        'bound': {'id': 'bound', 'title': 'Bound'},
        'unbound': {'id': 'unbound', 'title': 'Unbound'},
      };
      ChapterBookDetails details(String id) =>
          ChapterBookRecordBuilder.buildBookDetails(
            workId: id,
            libraryData: null,
            chapterWorkData: catalog[id],
            userEditionsById: const {},
            catalog: catalog,
          )!;
      expect(details('storm').partTitles, ['Steel and Snow', 'Blood and Gold']);
      expect(details('both').containedTitles, ['Bound', 'Unbound']);
      expect(details('unbound').collectedInTitles, ['Bound and Unbound']);
      final alone = details('bound');
      expect(alone.partTitles, isEmpty);
      expect(alone.containedTitles, isEmpty);
      final again = ChapterBookDetails.fromJson(details('both').toJson());
      expect(again.containedTitles, ['Bound', 'Unbound']);
    });

    test('a shelf part owns its whole book; a collection, what it holds', () {
      final owned = ChapterBookRecordBuilder.ownedThroughLinks(
        shelfWorkIds: {'steel', 'bound_unbound', 'shadow'},
        chapterWorksById: {
          'steel': {
            'title': 'A Storm of Swords: Steel and Snow',
            'partOfIds': ['storm'],
          },
          'bound_unbound': {
            'title': 'Bound and Unbound',
            'contains': ['bound', 'unbound', ''],
          },
          'find_me': {
            'title': 'Find Me',
            'contains': ['shadow', 'reveal'],
          },
          'shadow': {'title': 'Shadow Me'},
          'storm': {'title': 'A Storm of Swords'},
        },
      );
      expect(owned, {'storm', 'bound', 'unbound'});
    });
  });

  group('Nothing there', () {
    test('a book without Drive files has none', () {
      final details = ChapterBookRecordBuilder.buildBookDetails(
        workId: 'w',
        libraryData: null,
        chapterWorkData: {
          'title': 'Paper only',
          'editions': [
            {'id': 'e1', 'format': 'paperback'},
          ],
        },
        userEditionsById: const {},
      );
      expect(details!.driveFileIds, isEmpty);
    });

    test('a catalogue book off the reader\'s shelf is not streamed', () {
      final details = ChapterBookRecordBuilder.buildBookDetails(
        workId: 'w_dune',
        libraryData: null,
        chapterWorkData: {
          'title': 'Dune',
          'editions': [
            {
              'id': 'e3',
              'format': 'audiobook',
              'driveFileIds': [_a],
            },
          ],
        },
        userEditionsById: const {},
        streamable: false,
      );
      expect(details!.driveFileIds, isEmpty);
      expect(
        reconcileDriveBooks(chapterBooks: [details], existing: const []).books,
        isEmpty,
      );
    });

    test('no Chapter books: nothing to list, nothing removed', () {
      final none = reconcileDriveBooks(
        chapterBooks: const [],
        existing: const [],
      );
      expect(none.books, isEmpty);
      expect(none.removed, isEmpty);
    });
  });

  group('Edge case', () {
    test('a shelf copy titled "Part 1: …" finds Chapter\'s part', () {
      final works = <String, Map<String, dynamic>>{
        'dance': {'title': 'A Dance with Dragons'},
        'dreams': {'title': 'A Dance with Dragons: Dreams and Dust'},
        'feast': {'title': 'A Dance with Dragons: After the Feast'},
        'x1': {'title': 'Volumes, Part 1'},
        'x2': {'title': 'Volumes'},
      };
      String? match(String title) =>
          ChapterBookRecordBuilder.findMatchingChapterWorkId(
            title: title,
            authors: const [],
            chapterWorksById: works,
          );
      expect(match('A Dance with Dragons, Part 1: Dreams and Dust'), 'dreams');
      expect(match('A Dance With Dragons: Part 2 After The Feast'), 'feast');
      expect(match('A Dance with Dragons'), 'dance');
      // Two books fit once the number is dropped: neither is picked.
      expect(match('Volumes, Part 2'), isNull);
    });

    test('a book on the phone is never taken for a streamed one', () {
      const local = Audiobook(
        id: 'local',
        filePath: '/Audiobooks/x.mp3',
        fileName: 'x.mp3',
        fileSizeBytes: 1,
        title: 'Dune',
      );
      final result = reconcileDriveBooks(
        chapterBooks: [_dune()],
        existing: const [local],
      );
      expect(result.books.map((b) => b.id), [driveBookId(_a)]);
      expect(result.removed, isEmpty);
      expect(local.isDrive, isFalse);
    });
  });
}
