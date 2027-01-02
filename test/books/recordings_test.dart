import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audio_parts.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/drive_audio_service.dart';

import '../support/fakes.dart';
import '../support/recordings.dart';

const _h = Duration(hours: 1);

/// What Chapter's catalogue holds, with [editions] as given.
ChapterBookDetails _build(
  List<Map<String, dynamic>> editions, {
  String? active,
  Map<String, Map<String, dynamic>> mine = const {},
  PlacesByEdition places = const {},
}) => ChapterBookRecordBuilder.buildBookDetails(
  workId: 'w',
  libraryData: {'status': 'reading', 'activeEditionId': active},
  chapterWorkData: {'title': 'ACOTAR', 'editions': editions},
  userEditionsById: mine,
  audioPlaces: places,
)!;

Map<String, dynamic> _edition(
  String id, {
  List<Object?> files = const [],
  List<String> narrators = const [],
  String? publisher,
  int? seconds,
}) => {
  'id': id,
  'format': 'audible',
  'publisher': publisher,
  'audioDurationSec': seconds,
  'driveFileIds': files,
  'contributors': [
    for (final n in narrators) {'role': 'narrator', 'name': n},
  ],
};

Future<TestPrologue> _start(
  ChapterBookDetails book, {
  Duration evansAt = Duration.zero,
  bool evansFinished = false,
}) async {
  // Always among the rest of its series, which nothing done to it may touch.
  final t = await TestPrologue.start([
    ...restOfSeriesFiles(),
    ...acotarFiles(book, evansAt: evansAt, evansFinished: evansFinished),
  ]);
  t.chapter.books = [...restOfSeries(), book];
  await t.library.syncWithChapter();
  addTearDown(() => expect(touchedInSeries(t.library.allBooks), isEmpty));
  return t;
}

/// The one entry lists have for A Court of Thorns and Roses.
Audiobook _acotarIn(TestPrologue t) =>
    t.library.listBooks.singleWhere((b) => b.chapterMatch?.workId == 'w');

List<Audiobook> _cast(TestPrologue t) => [
  for (final b in t.library.allBooks)
    if (b.chapterMatch?.recordingId == 'cast') b,
];

/// Books with more than one audiobook edition.
void main() {
  group('Works', () {
    test(
      'every audiobook edition is read from Chapter, the reader\'s first',
      () {
        final book = _build([
          {'id': 'p', 'format': 'paperback'},
          _edition(
            'e',
            files: ['f1'],
            narrators: ['Elizabeth Evans'],
            publisher: 'Recorded Books',
            seconds: 50640,
          ),
          _edition(
            'g',
            files: ['f2', 'f3'],
            narrators: ['A', 'B', 'C', 'D'],
            publisher: 'Graphic Audio LLC',
            seconds: 42900,
          ),
        ], active: 'g');
        expect(book.recordings.map((r) => r.id), ['g', 'e']);
        expect(book.recordings.map((r) => r.label), [
          'Full cast',
          'Elizabeth Evans',
        ]);
        expect(book.recordings.map((r) => r.isMain), [true, false]);
        final evans = book.forRecording('e');
        expect(evans.narrator, 'Elizabeth Evans');
        expect(evans.publisher, 'Recorded Books');
        expect(evans.audioDurationSec, 50640);
        expect(evans.driveFileIds, ['f1']);
        expect(evans.audiobookEditionId, 'e');
        // Kept across a restart.
        final again = ChapterBookDetails.fromJson(book.toJson());
        expect(again.forRecording('g').driveFileIds, ['f2', 'f3']);
      },
    );

    for (final files in [1, 2, 3]) {
      test('a recording in $files files stays apart from the other', () {
        final books = reconcileDriveBooks(
          chapterBooks: [
            acotar(
              evans: ['e1', 'e2'],
              cast: [for (var i = 1; i <= files; i++) 'c$i'],
            ),
          ],
          existing: const [],
        ).books;
        expect(books, hasLength(2 + files));
        final cast = books.last;
        expect(audioPartsOf(cast, books), hasLength(files));
        expect(
          audioPartsOf(cast, books).map((p) => p.$2.chapterMatch!.recordingId),
          everyElement('cast'),
        );
        expect(audioPartsOf(books.first, books), hasLength(2));
        // One book in every list.
        expect(collapseAudioParts(books), [books.first]);
        expect(
          progressAcrossParts(cast, books).total,
          const Duration(hours: 8),
        );
      });
    }

    test('playing the other one leaves the first where it was', () async {
      final t = await _start(acotar(), evansAt: _h * 4);
      await t.player.playRecording(_cast(t));
      await settle();
      expect(t.engine.loaded.last, driveBookId('c1'));
      expect(t.engine.currentPosition, Duration.zero);
      expect(t.book('drive_e1').position, _h * 4);
      // Back again: each has its own place.
      await t.listen(const Duration(minutes: 1));
      await t.player.playRecording([t.book('drive_e1')]);
      await settle();
      expect(t.engine.currentPosition, _h * 4);
      expect(t.book('drive_c1').position, const Duration(minutes: 1));
    });

    test('carrying on goes to the same share of the other recording', () async {
      // 60% of 8 h is 4 h 48 min: 48 minutes into its second file.
      final t = await _start(acotar(), evansAt: _h * 6);
      await t.player.playRecording(_cast(t), from: 0.6);
      await settle();
      expect(t.player.currentBookId, driveBookId('c2'));
      expect(t.engine.currentPosition, const Duration(minutes: 48));
      expect(t.book('drive_c1').isCompleted, isTrue);
    });

    test('the book is as far as its furthest recording', () async {
      final t = await _start(acotar(), evansAt: _h * 4);
      await t.player.playRecording(_cast(t));
      await t.listen(const Duration(minutes: 1));
      final shown = _acotarIn(t);
      expect(shown.id, 'drive_c1');
      expect(t.library.progressOf(shown).fraction, closeTo(0.4, 0.001));
      // Its time left would be the other recording's.
      expect(t.library.progressOf(shown).remaining, isNull);
    });

    test('finishing one recording finishes the book', () async {
      final t = await _start(acotar(cast: ['c1']), evansAt: _h * 4);
      await t.player.playRecording(_cast(t));
      await t.playToEnd();
      expect(_acotarIn(t).isCompleted, isTrue);
      expect(t.library.progressOf(t.book('drive_e1')).isCompleted, isTrue);
      expect(t.library.countForFilter(LibraryFilter.listening), 0);
      expect(t.chapter.written.last.isCompleted, isTrue);
      expect(t.chapter.written.last.editionId, 'cast');
      expect(t.book('drive_e1').position, _h * 4);
    });

    test('listening is logged on the recording that played', () async {
      final t = await _start(acotar());
      await t.player.playRecording(_cast(t));
      await t.listen(const Duration(minutes: 2));
      await t.player.togglePlayPause();
      await settle();
      final sent = t.chapter.written.single;
      expect((sent.workId, sent.editionId), ('w', 'cast'));
      expect(sent.editionPublisher, 'Graphic Audio LLC');
      expect(sent.totalDurationSec, 28800);
      final again = ListeningSession.fromJson(sent.toJson());
      expect(again.editionPublisher, 'Graphic Audio LLC');
    });

    test(
      'a finished book played on the other recording is a new read',
      () async {
        final oct = DateTime(2026, 10, 10), nov = DateTime(2026, 11, 1);
        final t = await _start(
          acotar(
            status: 'read',
            statusChangedAt: nov,
            startedAt: oct,
            finishedAt: nov,
          ),
          evansFinished: true,
        );
        expect(_acotarIn(t).isCompleted, isTrue);
        await t.player.playRecording(_cast(t));
        await t.listen(const Duration(minutes: 1));
        final shown = _acotarIn(t);
        expect(shown.id, 'drive_c1');
        expect(t.library.progressOf(shown).isCompleted, isFalse);
        expect(t.library.progressOf(shown).fraction, lessThan(0.01));
        final dates = t.library.datesOf(shown);
        expect(dates.started!.isAfter(nov), isTrue);
        expect(dates.finished, isNull);
        expect(t.book('drive_e1').isCompleted, isTrue);
      },
    );

    test('a place logged in Chapter moves only its own recording', () async {
      final t = await _start(acotar());
      t.chapter.books = [
        acotar(
          places: {
            'cast': (sec: 3600, recordedAt: DateTime(2026, 12, 20)),
            'evans': (sec: 7200, recordedAt: DateTime(2026, 12, 19)),
          },
        ),
      ];
      await t.library.syncWithChapter();
      expect(t.book('drive_c1').position, _h);
      expect(t.book('drive_e1').position, _h * 2);
    });

    test('a pull to refresh does the same', () async {
      final t = await _start(acotar());
      t.chapter.progress = {
        'w': ChapterBookProgress(
          readingStatus: 'reading',
          audioProgressSec: 3600,
          audioProgressRecordedAt: DateTime(2026, 12, 20),
          audioPlaces: {
            'cast': (sec: 3600, recordedAt: DateTime(2026, 12, 20)),
          },
        ),
      };
      await t.library.refreshProgress();
      expect(t.book('drive_c1').position, _h);
      expect(t.book('drive_e1').position, Duration.zero);
      expect(t.book('drive_c1').displayNarrator, 'Full cast');
    });
  });

  group('Wrong input', () {
    test('editions without an id, or twice the same, are not recordings', () {
      final book = _build([
        {'format': 'audiobook'},
        _edition('e', files: ['f1']),
        _edition('e', files: ['f2']),
        {'id': 7, 'format': 'audiobook'},
      ]);
      expect(book.recordings, isEmpty);
      expect(book.driveFileIds, ['f1']);
    });

    test('one file linked to both recordings is listed once', () {
      final books = reconcileDriveBooks(
        chapterBooks: [
          acotar(cast: ['e1']),
        ],
        existing: const [],
      ).books;
      expect(books.single.chapterMatch!.recordingId, 'evans');
    });

    test('an unknown recording is the book itself', () {
      final book = acotar();
      expect(book.forRecording('nope'), same(book));
      expect(book.forRecording(null), same(book));
    });

    test('playing a recording without files does nothing', () async {
      final t = await _start(acotar(cast: const []));
      await t.player.playRecording(_cast(t));
      expect(t.engine.loaded, isEmpty);
    });
  });

  group('Nothing there', () {
    test('a book with one audiobook edition has no recordings', () {
      final book = _build([
        _edition('e', files: ['f1'], narrators: ['Elizabeth Evans']),
      ]);
      expect(book.recordings, isEmpty);
      expect(book.narrator, 'Elizabeth Evans');
    });

    test(
      'a recording without linked audio is known but has no files',
      () async {
        final t = await _start(acotar(cast: const []));
        final rows = t.library.recordingsFor(t.book('drive_e1'));
        expect(rows.map((r) => (r.$1.id, r.$2.length)), [
          ('evans', 1),
          ('cast', 0),
        ]);
      },
    );

    test('a recording with no length is played from its start', () async {
      final book = ChapterBookDetails(
        workId: 'w',
        title: 'X',
        recordings: const [
          BookRecording(id: 'a', driveFileIds: ['a1'], isMain: true),
          BookRecording(id: 'b', driveFileIds: ['b1']),
        ],
      );
      final files = reconcileDriveBooks(
        chapterBooks: [book],
        existing: const [],
      ).books;
      expect(placeAtFraction([files.last], 0.5), isNull);
      expect(book.recordings.first.label, 'Audiobook');
    });
  });

  group('Offline and errors', () {
    test(
      'the other recording can not be opened: the first keeps its place',
      () async {
        final t = await _start(acotar(), evansAt: _h * 4);
        t.engine.loadError = const DriveFileUnavailable('Not shared');
        await t.player.playRecording(_cast(t), from: 0.4);
        await settle();
        expect(t.player.errorMessage, 'Not shared');
        expect(t.book('drive_e1').position, _h * 4);
      },
    );

    test(
      'parts never opened are opened for their length before carrying on',
      () async {
        final book = acotar();
        final t = await TestPrologue.start([
          for (final b in acotarFiles(book, evansAt: _h * 5))
            b.chapterMatch!.recordingId == 'cast'
                ? Audiobook.fromJson({...b.toJson(), 'durationMs': null})
                : b,
        ]);
        await t.player.playRecording(_cast(t), from: 0.75);
        await settle();
        // The test player's files are an hour each: half way into the second.
        expect(t.player.currentBookId, 'drive_c2');
        expect(t.engine.currentPosition, const Duration(minutes: 30));
      },
    );

    test('a sync without the catalogue keeps both recordings', () {
      final files = acotarFiles(acotar());
      final kept = reconcileDriveBooks(
        chapterBooks: const [],
        existing: files,
        complete: false,
      ).books;
      expect(kept, hasLength(3));
      expect(collapseAudioParts(kept), hasLength(1));
    });
  });

  group('Edge case', () {
    test('read in Chapter: only the reader\'s recording is finished', () async {
      final t = await _start(
        acotar(status: 'read', statusChangedAt: DateTime(2026, 12, 2)),
      );
      expect(t.book('drive_e1').isCompleted, isTrue);
      expect(_cast(t).any((b) => b.hasStarted), isFalse);
      expect(_acotarIn(t).isCompleted, isTrue);
    });

    test(
      'finished on the other recording: the reader\'s stays unheard',
      () async {
        final t = await _start(acotar(cast: ['c1']));
        await t.player.playRecording(_cast(t));
        await t.playToEnd();
        t.chapter.books = [
          acotar(cast: ['c1'], status: 'read', statusChangedAt: DateTime.now()),
        ];
        await t.library.syncWithChapter();
        expect(t.book('drive_c1').isCompleted, isTrue);
        expect(t.book('drive_e1').hasStarted, isFalse);
      },
    );

    test('places from the read that finished the book are left there', () {
      final book = acotar(
        status: 'read',
        statusChangedAt: DateTime(2026, 11, 1),
        places: {'cast': (sec: 28000, recordedAt: DateTime(2026, 10, 20))},
      );
      expect(book.forRecording('cast').audioProgressSec, isNull);
    });

    test(
      'listening on an edition Chapter\'s catalogue lacks is the main one\'s',
      () {
        final at = DateTime(2026, 12, 3);
        final book = _build(
          [
            _edition('e', files: ['f1']),
            _edition('g', files: ['f2']),
          ],
          mine: {
            'audio_w': {
              '_docId': 'audio_w',
              'workId': 'w',
              'format': 'audiobook',
            },
          },
          places: {'audio_w': (sec: 60, recordedAt: at)},
        );
        expect(book.forRecording('e').audiobookEditionId, 'audio_w');
        expect(book.forRecording('e').audioProgressSec, 60);
        expect(book.forRecording('g').audiobookEditionId, 'g');
        expect(book.forRecording('g').audioProgressSec, isNull);
      },
    );

    test(
      'the chosen edition has no audio: the first with audio is the main one',
      () {
        final book = _build([
          _edition('g', narrators: ['Ann']),
          _edition('e', files: ['f1'], narrators: ['Elizabeth Evans']),
        ], active: 'g');
        expect(book.recordings.first.id, 'e');
        expect(book.recordings.last.isAvailable, isFalse);
      },
    );

    test('a part never opened takes what the known ones leave', () {
      final files = [
        for (final b in acotarFiles(acotar(cast: ['c1', 'c2', 'c3'])))
          if (b.chapterMatch!.recordingId == 'cast')
            Audiobook.fromJson({
              ...b.toJson(),
              'durationMs': b.driveFileId == 'c1' ? 2 * 3600000 : null,
            }),
      ];
      expect(partLengths(files), [_h * 2, _h * 3, _h * 3]);
    });

    test('a finished recording in parts starts over from its first', () async {
      final book = acotar(evans: ['e1', 'e2']);
      final t = await _start(book, evansFinished: true);
      final files = [t.book('drive_e1'), t.book('drive_e2')];
      await t.player.playRecording(files);
      await settle();
      expect(t.player.currentBookId, 'drive_e1');
      expect(t.engine.currentPosition, Duration.zero);
      expect(t.book('drive_e2').hasStarted, isFalse);
    });

    test('deleting the new read keeps the first one finished', () async {
      final t = await _start(acotar(), evansFinished: true);
      await t.player.playRecording(_cast(t));
      await t.listen(const Duration(minutes: 1));
      await t.player.deleteRead(t.book('drive_c1'));
      expect(t.book('drive_c1').hasStarted, isFalse);
      expect(t.book('drive_e1').isCompleted, isTrue);
      expect(_acotarIn(t).id, 'drive_e1');
    });

    test('marking the book not started puts every recording back', () async {
      final t = await _start(acotar(), evansAt: _h * 4);
      await t.player.playRecording(_cast(t));
      await t.listen(const Duration(minutes: 1));
      await t.player.markWholeBookNotStarted(t.book('drive_c1'));
      expect(t.library.allBooks.any((b) => b.hasStarted), isFalse);
    });

    test('Chapter opens the recording being listened to', () async {
      final t = await _start(acotar(), evansAt: _h * 4);
      expect(t.library.findByWorkId('w')!.id, 'drive_e1');
      await t.player.playRecording(_cast(t));
      await t.listen(const Duration(minutes: 1));
      expect(t.library.findByWorkId('w')!.id, 'drive_c1');
      expect(t.library.mostRecentInProgress!.id, 'drive_c1');
    });
  });

  group('Past bug', () {
    test('two recordings in parts were taken for parts of each other', () {
      final books = reconcileDriveBooks(
        chapterBooks: [
          acotar(evans: ['e1', 'e2'], cast: ['c1', 'c2', 'c3']),
        ],
        existing: const [],
      ).books;
      for (final b in books) {
        final parts = audioPartsOf(b, books).map((p) => p.$2);
        expect(parts.map((p) => p.chapterMatch!.recordingId).toSet(), {
          b.chapterMatch!.recordingId,
        });
      }
    });

    test('a streamed book in two files counted its length twice', () {
      final books = reconcileDriveBooks(
        chapterBooks: const [
          ChapterBookDetails(
            workId: 'w',
            title: 'Dune',
            audioDurationSec: 36000,
            driveFileIds: ['a', 'b'],
          ),
        ],
        existing: const [],
      ).books;
      expect(progressAcrossParts(books.first, books).total, _h * 10);
      expect(PlaceInWholeBook(books.last, books).total, _h * 10);
    });
  });
}
