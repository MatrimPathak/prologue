import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audio_parts.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_extractor.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/state/library_controller.dart';

import '../support/audio_files.dart';
import '../support/fakes.dart';
import '../support/recordings.dart';

const _evans = 'evans';
const _cast = 'cast';

/// A book of the ACOTAR series as linked in the admin site: one file read by
/// Elizabeth Evans, and [parts] files of the full cast lasting [castMin].
ChapterBookDetails _linked(
  String key,
  String title, {
  required int parts,
  required int castMin,
  int evansMin = 844,
}) => ChapterBookDetails(
  workId: 'w_$key',
  title: title,
  authors: const ['Sarah J. Maas'],
  driveFileIds: ['${key}_e'],
  recordings: ChapterBookDetails.placed([
    BookRecording(
      id: '${key}_$_evans',
      narrators: const ['Elizabeth Evans'],
      durationSec: evansMin * 60,
      driveFileIds: ['${key}_e'],
      isMain: true,
    ),
    BookRecording(
      id: '${key}_$_cast',
      narrators: const ['Ann', 'Ben', 'Cat', 'Dev'],
      durationSec: castMin * 60,
      driveFileIds: [for (var i = 1; i <= parts; i++) '${key}_c$i'],
    ),
  ], const {}),
);

final _acotar = _linked(
  'acotar',
  'A Court of Thorns and Roses',
  parts: 2,
  castMin: 715,
);
final _acowar = _linked(
  'acowar',
  'A Court of Wings and Ruin',
  parts: 3,
  castMin: 1122,
);

List<Audiobook> _files(List<ChapterBookDetails> books) =>
    reconcileDriveBooks(chapterBooks: books, existing: const []).books;

void main() {
  Audiobook file(List<Audiobook> all, String id) =>
      all.firstWhere((b) => b.id == 'drive_$id');
  List<String> partsOf(List<Audiobook> all, String id) => [
    for (final (_, p) in audioPartsOf(file(all, id), all)) p.driveFileId!,
  ];

  group('Works', () {
    test('ACOTAR has its two files and ACOWAR its three', () {
      for (final books in [
        [_acotar, _acowar],
        [_acowar, _acotar],
      ]) {
        final all = _files(books);
        for (final id in ['acotar_c1', 'acotar_c2']) {
          expect(partsOf(all, id), ['acotar_c1', 'acotar_c2']);
        }
        for (final id in ['acowar_c1', 'acowar_c2', 'acowar_c3']) {
          expect(partsOf(all, id), ['acowar_c1', 'acowar_c2', 'acowar_c3']);
        }
        expect(partsOf(all, 'acotar_e'), ['acotar_e']);
        expect(partsOf(all, 'acowar_e'), ['acowar_e']);
      }
    });

    test('the length of a file is read from the file', () async {
      final (server, sent) = await rangeServer(
        m4bWithChapters([(0, 'One'), (30000, 'Two')]),
      );
      addTearDown(() => server.close(force: true));
      final service = DriveDownloadService(
        baseDirProvider: () async => Directory.systemTemp,
        clientFactory: realHttpClient,
        uriFor: (id) => Uri.http('127.0.0.1:${server.port}', '/$id'),
      );
      expect(await service.readLength('x'), const Duration(minutes: 1));
      expect(sent[0], greaterThan(0));
    });

    test('files opened before their lengths are read add up', () {
      final all = _files([_acotar, _acowar]);
      final p = progressAcrossParts(file(all, 'acotar_c1'), all);
      expect(p.total, const Duration(minutes: 715));
    });

    test('a jump past the end of a file goes on in the next', () async {
      final t = await TestPrologue.start(_timed());
      await t.play('drive_acotar_c1');
      expect(t.player.placeInBook, (
        start: Duration.zero,
        length: const Duration(minutes: 715),
      ));
      await t.player.seekAcross(const Duration(minutes: 400));
      expect(t.player.currentBookId, 'drive_acotar_c2');
      expect(t.engine.currentPosition, const Duration(minutes: 36));
      expect(t.player.isPlaying, isTrue);
      expect(t.player.placeInBook!.start, const Duration(minutes: 364));
      // And back into the first.
      await t.player.seekAcross(const Duration(minutes: -64));
      expect(t.player.currentBookId, 'drive_acotar_c1');
      expect(t.engine.currentPosition, const Duration(minutes: 300));
      expect(t.engine.lastNotifiedBookLength, const Duration(minutes: 715));
    });
  });

  group('Works', () {
    test('lengths missing from the library are read, and kept', () async {
      final (server, _) = await rangeServer(m4bWithChapters([(0, 'One')]));
      addTearDown(() => server.close(force: true));
      final (library, storage) = await _library(
        (id) => Uri.http('127.0.0.1:${server.port}', '/$id'),
      );
      await library.readPartLengths();
      for (final b in library.allBooks) {
        // Only files in parts: the whole one's length is Chapter's.
        expect(
          b.duration,
          b.driveFileId!.endsWith('_e') ? isNull : const Duration(minutes: 1),
          reason: b.id,
        );
      }
      final saved = await storage.loadAudiobooks();
      expect(saved.where((b) => b.duration != null), hasLength(5));
      // A later sync keeps them.
      final again = reconcileDriveBooks(
        chapterBooks: [_acotar, _acowar],
        existing: saved,
      ).books;
      expect(again.where((b) => b.duration != null), hasLength(5));
    });
  });

  group('Wrong input', () {
    test('a file that is not MP4 has no length to read', () async {
      final (server, _) = await rangeServer(
        mp3With(title: 'T', artist: 'A', album: 'B', year: '2020'),
      );
      addTearDown(() => server.close(force: true));
      final http = realHttpClient();
      addTearDown(() => http.close(force: true));
      expect(
        await ChapterExtractor.readMp4Duration(
          HttpRangeSource(http, Uri.http('127.0.0.1:${server.port}', '/f')),
        ),
        isNull,
      );
    });

    test('a jump past the end of the book stops at its end', () async {
      final t = await TestPrologue.start(_timed());
      await t.player.openBook(t.book('drive_acotar_c2'));
      await t.player.seekAcross(const Duration(hours: 90));
      expect(t.player.currentBookId, 'drive_acotar_c2');
      expect(t.player.position, const Duration(minutes: 351));
    });
  });

  group('Nothing there', () {
    test('without a length in Chapter, none is made up', () {
      const book = ChapterBookDetails(
        workId: 'w',
        title: 'Dune',
        authors: ['Frank Herbert'],
        driveFileIds: ['d1', 'd2'],
      );
      final all = _files([book]);
      expect(progressAcrossParts(all.first, all).total, isNull);
    });

    test('a book in one file has no place among files', () async {
      final t = await TestPrologue.start([bookOf('b')]);
      await t.play();
      expect(t.player.placeInBook, isNull);
      await t.player.seekAcross(const Duration(minutes: 9));
      expect(t.player.position, const Duration(minutes: 9));
    });
  });

  group('Offline and errors', () {
    test('lengths that can not be read stay an even share', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close(force: true);
      final (library, _) = await _library(
        (id) => Uri.http('127.0.0.1:$port', '/$id'),
      );
      await library.readPartLengths();
      final all = library.allBooks;
      expect(all.where((b) => b.duration != null), isEmpty);
      expect(
        progressAcrossParts(file(all, 'acowar_c2'), all).total,
        const Duration(minutes: 1122),
      );
    });

    test('a jump into a file that will not open stays paused there', () async {
      final t = await TestPrologue.start(_timed());
      await t.play('drive_acotar_c1');
      t.engine.loadError = const SocketException('offline');
      await t.player.seekAcross(const Duration(minutes: 400));
      expect(t.player.isPlaying, isFalse);
      expect(t.player.errorMessage, contains('internet'));
    });
  });

  group('Edge case', () {
    test('skipping over the join goes both ways', () async {
      final t = await TestPrologue.start(_timed());
      await t.play('drive_acotar_c1');
      await t.player.seekTo(const Duration(minutes: 364) - _s(10));
      await t.player.skipForward();
      expect(t.player.currentBookId, 'drive_acotar_c2');
      expect(t.player.position, _s(20));
      await t.player.skipBackward();
      await t.player.skipBackward();
      expect(t.player.currentBookId, 'drive_acotar_c1');
      expect(t.player.position, const Duration(minutes: 364) - _s(10));
    });

    test('going back into a finished file keeps its chapters', () async {
      final t = await TestPrologue.start([
        for (final f in _timed())
          f.id == 'drive_acotar_c1'
              ? f.copyWith(isCompleted: true, chapters: tenMinuteChapters(36))
              : f,
      ]);
      await t.play('drive_acotar_c2');
      await t.player.seekAcross(const Duration(minutes: -64));
      expect(t.player.currentBookId, 'drive_acotar_c1');
      expect(t.player.position, const Duration(minutes: 300));
      expect(t.book('drive_acotar_c1').completedChapterCount, 36);
    });

    test('the speed goes with the book into its other file', () async {
      final t = await TestPrologue.start(_timed());
      await t.play('drive_acotar_c1');
      await t.player.setSpeed(1.5);
      expect(t.book('drive_acotar_c2').playbackSpeed, 1.5);
      expect(t.book('drive_acowar_c3').playbackSpeed, 1);
      expect(t.book('drive_acotar_e').playbackSpeed, 1);
      t.engine.emitCompletion();
      await settle();
      expect(t.player.currentBookId, 'drive_acotar_c2');
      expect(t.engine.currentSpeed, 1.5);
    });

    test('dragging to the join and playing begins the second file', () async {
      final t = await TestPrologue.start(_timed());
      await t.player.openBook(t.book('drive_acotar_c1'));
      await t.player.seekAcross(const Duration(minutes: 364));
      expect(t.player.currentBookId, 'drive_acotar_c2');
      expect(t.player.isPlaying, isFalse);
      await t.player.togglePlayPause();
      expect(t.player.currentBookId, 'drive_acotar_c2');
      expect(t.engine.currentPosition, Duration.zero);
    });

    test('looking around a finished book leaves it finished', () async {
      final t = await TestPrologue.start([
        for (final f in _timed())
          f.driveFileId!.startsWith('acotar_c')
              ? f.copyWith(isCompleted: true)
              : f,
      ]);
      await t.player.openBook(t.book('drive_acotar_c2'));
      await t.player.seekAcross(const Duration(minutes: -64));
      expect(t.player.currentBookId, 'drive_acotar_c1');
      expect(t.book('drive_acotar_c1').isCompleted, isTrue);
      expect(t.book('drive_acotar_c2').isCompleted, isTrue);
    });

    test('two quick jumps end where the last one went', () async {
      final t = await TestPrologue.start(_timed());
      await t.play('drive_acowar_c1');
      final first = t.player.seekAcross(const Duration(minutes: 1000));
      final second = t.player.seekAcross(const Duration(minutes: 500));
      await Future.wait([first, second]);
      await settle();
      expect(t.player.currentBookId, 'drive_acowar_c2');
      expect(t.engine.currentPosition, const Duration(minutes: 128));
    });

    test('after a restart the book carries on in its second file', () async {
      final t = await TestPrologue.start(_timed());
      await t.play('drive_acotar_c1');
      await t.player.seekAcross(const Duration(minutes: 400));
      await t.player.togglePlayPause();
      await settle();
      final again = await TestPrologue.start(await t.storage.loadAudiobooks());
      final shown = again.library.listBooks.singleWhere(
        (b) => b.chapterMatch!.workId == 'w_acotar',
      );
      expect(shown.driveFileId, 'acotar_c2');
      expect(shown.position, const Duration(minutes: 36));
      expect(again.library.mostRecentInProgress?.driveFileId, 'acotar_c2');
    });

    test('sorted by length, a book counts all its files', () async {
      final t = await TestPrologue.start([
        ..._timed(),
        bookOf('short', duration: const Duration(minutes: 500)),
      ]);
      // The full casts in use: ACOWAR 1124 min, ACOTAR 715 min.
      await t.play('drive_acotar_c1');
      await t.play('drive_acowar_c1');
      await t.library.updateSettings(
        t.library.settings.copyWith(sortOrder: LibrarySortOrder.duration),
      );
      expect(t.library.visibleBooks.map((b) => b.id), [
        'drive_acowar_c1',
        'drive_acotar_c1',
        'short',
      ]);
    });

    test('lists carry on with the file last listened to', () {
      final all = [
        for (final f in _timed())
          f.id == 'drive_acotar_c1'
              ? f.copyWith(
                  position: const Duration(minutes: 5),
                  lastPlayedAt: DateTime(2026, 12, 1),
                )
              : f.id == 'drive_acotar_c2'
              ? f.copyWith(
                  position: const Duration(minutes: 36),
                  lastPlayedAt: DateTime(2026, 12, 2),
                )
              : f,
      ];
      final parts = audioPartsOf(file(all, 'acotar_c1'), all);
      expect(representativePart(parts).driveFileId, 'acotar_c2');
    });
  });

  group('Edge case', () {
    test('every book of a big shelf keeps to its own files', () {
      final books = [
        _acotar,
        ...restOfSeries(),
        for (final (id, title) in [
          ('b13', 'Binding 13'),
          ('k13', 'Keeping 13'),
        ])
          ChapterBookDetails(
            workId: id,
            title: title,
            authors: const ['Chloe Walsh'],
            driveFileIds: ['${id}_1', '${id}_2'],
          ),
      ];
      final all = _files(books);
      for (final b in all) {
        expect(
          [for (final (_, p) in audioPartsOf(b, all)) p.driveFileId],
          b.chapterMatch!.driveFileIds,
          reason: b.title,
        );
      }
      expect(collapseAudioParts(all), hasLength(books.length));
    });

    test('a book longer than Chapter says is as long as its files', () {
      // Binding 13: 15 h 11 min in Chapter, which is only its first part.
      const book = ChapterBookDetails(
        workId: 'b13',
        title: 'Binding 13',
        authors: ['Chloe Walsh'],
        audioDurationSec: 911 * 60,
        driveFileIds: ['b1', 'b2'],
      );
      final all = _files([book]);
      final read = [
        all.first.copyWith(duration: const Duration(minutes: 911)),
        all.last.copyWith(duration: const Duration(minutes: 640)),
      ];
      expect(
        progressAcrossParts(read.first, read).total,
        const Duration(minutes: 1551),
      );
    });
  });

  group('Past bug', () {
    test('Chapter is told the length and place of ACOTAR alone', () async {
      final t = await TestPrologue.start(_timed());
      await t.play('drive_acotar_c2');
      await t.listen(const Duration(minutes: 1));
      await t.player.togglePlayPause();
      await settle();
      final sent = t.library.listeningHistory.single;
      expect(sent.workId, 'w_acotar');
      expect(sent.editionId, 'acotar_cast');
      expect(sent.totalDurationSec, 715 * 60);
    });

    test("ACOTAR's time left does not count a file of ACOWAR", () {
      final all = _timed();
      final p = progressAcrossParts(file(all, 'acotar_c1'), all);
      expect(p.total, const Duration(minutes: 715)); // It said 36 h 39 min.
    });

    test('ACOTAR ends at its second file, not in ACOWAR', () async {
      final t = await TestPrologue.start(_timed());
      await t.play('drive_acotar_c2');
      t.engine.emitCompletion();
      await settle();
      expect(t.player.currentBookId, 'drive_acotar_c2');
      expect(t.player.isPlaying, isFalse);
    });

    test('finishing ACOTAR leaves every file of ACOWAR alone', () async {
      final t = await TestPrologue.start(_timed());
      await t.player.markWholeBookFinished(t.book('drive_acotar_c1'));
      expect(
        {
          for (final b in t.library.allBooks)
            if (b.isCompleted) b.driveFileId,
        },
        {'acotar_c1', 'acotar_c2'},
      );
    });

    test('an unopened file is not as long as the whole recording', () {
      final all = _files([_acotar]);
      expect(
        file(all, 'acotar_c2').effectiveDuration!.inMinutes,
        closeTo(357, 1),
      );
    });

    test(
      'listening is counted in the file switched to while playing',
      () async {
        final t = await TestPrologue.start(_timed());
        await t.play('drive_acotar_c1');
        await t.player.seekAcross(const Duration(minutes: 400));
        await t.listen(const Duration(minutes: 1));
        await t.player.togglePlayPause();
        await settle();
        expect(
          t.library.listeningHistory.map((s) => s.bookId),
          contains('drive_acotar_c2'),
        );
      },
    );
  });
}

/// A library with both books, reading files from [uriFor].
Future<(LibraryController, InMemoryStorageService)> _library(
  Uri Function(String id) uriFor,
) async {
  final storage = InMemoryStorageService(books: _files([_acotar, _acowar]));
  final library = LibraryController(
    storage: storage,
    scanner: FolderScanner(const []),
    chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
    driveDownloads: DriveDownloadService(
      baseDirProvider: () async => Directory.systemTemp,
      clientFactory: realHttpClient,
      uriFor: uriFor,
    ),
  );
  await library.init(autoScan: false, autoSyncChapter: false);
  return (library, storage);
}

Duration _s(int n) => Duration(seconds: n);

/// Both books with the real length of each file read.
List<Audiobook> _timed() {
  const minutes = {
    'acotar_e': 844,
    'acotar_c1': 364,
    'acotar_c2': 351,
    'acowar_e': 1249,
    'acowar_c1': 372,
    'acowar_c2': 392,
    'acowar_c3': 360,
  };
  return [
    for (final b in _files([_acotar, _acowar]))
      b.copyWith(duration: Duration(minutes: minutes[b.driveFileId]!)),
  ];
}
