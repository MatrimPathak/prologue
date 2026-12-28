import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/library_scanner_service.dart';
import 'package:prologue/services/storage_service.dart';
import 'package:prologue/state/library_controller.dart';

import 'player_and_storage_test.dart';

// Field allow-lists copied from Chapter's firebase/firestore.rules
// (validSession, validProgressEvent, libraryFields, validReadThrough,
// validUserEdition). If Chapter's rules change, change these too.
const _sessionKeys = {
  'workId', 'readThroughId', 'editionId', 'startedAt', 'endedAt', //
  'plannedDurationSec', 'activeDurationSec', 'pauses', 'startPosition',
  'endPosition', 'startFraction', 'endFraction', 'pagesRead', 'localDate',
  'tzOffsetMin', 'completion', 'clockAdjusted', 'updatedAt',
};
const _sessionRequired = {
  'workId', 'readThroughId', 'startedAt', 'endedAt', 'plannedDurationSec', //
  'activeDurationSec', 'localDate', 'completion',
};
const _eventKeys = {
  'workId', 'readThroughId', 'editionId', 'position', 'fraction', //
  'isApproximate', 'source', 'sessionId', 'recordedAt', 'updatedAt',
};
const _eventRequired = {
  'workId', 'readThroughId', 'position', 'fraction', 'isApproximate', //
  'source', 'recordedAt',
};

ListeningSession _session({
  int? total = 3600,
  String? editionId = 'ed-audio',
  List<ListeningPause> pauses = const [],
}) => ListeningSession(
  id: 'sess-1',
  eventId: 'evt-1',
  bookId: 'local-1',
  workId: 'work-1',
  editionId: editionId,
  editionFormat: 'audiobook',
  startedAt: DateTime.utc(2026, 12, 18, 9),
  endedAt: DateTime.utc(2026, 12, 18, 9, 40),
  activeDurationSec: 2100,
  startPositionSec: 600,
  endPositionSec: 2700,
  totalDurationSec: total,
  pauses: pauses,
);

void main() {
  group('ChapterHlc', () {
    test('packs like Chapter (15-digit wall, 5-digit counter, node)', () {
      expect(
        const ChapterHlc(1766000000000, 3, 'prologue').pack(),
        '001766000000000:00003:prologue',
      );
    });

    test('next() is later than every saved clock, even one ahead of now', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1000);
      final ahead = const ChapterHlc(5000, 7, 'phone').pack();
      final next = ChapterHlc.next(now, [ahead, 'garbage', null]);
      expect(next.pack().compareTo(ahead), greaterThan(0));
      expect(next.wallMs, 5000);
      expect(next.counter, 8);

      final plain = ChapterHlc.next(now, const []);
      expect(plain.wallMs, 1000);
      expect(plain.counter, 0);
    });
  });

  test('newUuidV7 is a version-7 UUID ordered by time', () {
    final rnd = math.Random(1);
    final a = newUuidV7(now: DateTime.utc(2026, 1, 1), random: rnd);
    final b = newUuidV7(now: DateTime.utc(2026, 1, 2), random: rnd);
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(a),
      isTrue,
    );
    expect(a.compareTo(b), lessThan(0));
  });

  group('ChapterProgressDocs', () {
    test('session document passes Chapter\'s session allow-list', () {
      final s = _session(
        pauses: [
          ListeningPause(
            DateTime.utc(2026, 12, 18, 9, 10),
            DateTime.utc(2026, 12, 18, 9, 15),
          ),
        ],
      );
      final doc = ChapterProgressDocs.session(s, readThroughId: 'rt-1');
      expect(_sessionKeys.containsAll(doc.keys), isTrue, reason: '$doc');
      expect(doc.keys.toSet().containsAll(_sessionRequired), isTrue);
      expect(doc['plannedDurationSec'], 0);
      expect(doc['activeDurationSec'], 2100);
      expect(doc['completion'], 'completed');
      expect(doc['startPosition'], {'type': 'audio', 'seconds': 600});
      expect(doc['endPosition'], {'type': 'audio', 'seconds': 2700});
      expect(doc['endFraction'], 0.75);
      expect(
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(doc['localDate'] as String),
        isTrue,
      );
      expect((doc['pauses'] as List).single, {
        'start': '2026-12-18T09:10:00.000Z',
        'end': '2026-12-18T09:15:00.000Z',
      });
    });

    test('progress event passes Chapter\'s event allow-list', () {
      final doc = ChapterProgressDocs.progressEvent(
        _session(),
        readThroughId: 'rt-1',
      )!;
      expect(_eventKeys.containsAll(doc.keys), isTrue, reason: '$doc');
      expect(doc.keys.toSet().containsAll(_eventRequired), isTrue);
      expect(doc['position'], {'type': 'audio', 'seconds': 2700});
      expect(doc['fraction'], 0.75);
      expect(doc['source'], 'session');
      expect(doc['sessionId'], 'sess-1');
      expect(doc['editionId'], 'ed-audio');
      expect(doc['recordedAt'], '2026-12-18T09:40:00.000Z');
    });

    test('no event without the audiobook length; no edition when unknown', () {
      expect(
        ChapterProgressDocs.progressEvent(
          _session(total: null),
          readThroughId: 'rt-1',
        ),
        isNull,
      );
      final doc = ChapterProgressDocs.session(
        _session(editionId: null, total: null),
        readThroughId: 'rt-1',
      );
      expect(doc.containsKey('editionId'), isFalse);
      expect(doc.containsKey('endFraction'), isFalse);
    });

    test('a finished book is Chapter\'s finished position at 100%', () {
      final s = ListeningSession(
        id: 's',
        eventId: 'e',
        bookId: 'b',
        workId: 'w',
        startedAt: DateTime.utc(2026),
        endedAt: DateTime.utc(2026, 1, 1, 1),
        activeDurationSec: 3600,
        startPositionSec: 0,
        endPositionSec: 3600,
        totalDurationSec: 3600,
        isCompleted: true,
      );
      final event = ChapterProgressDocs.progressEvent(
        s,
        readThroughId: 'rt',
        editionId: 'audio_w',
      )!;
      expect(_eventKeys.containsAll(event.keys), isTrue);
      expect(event['position'], {'type': 'finished'});
      expect(event['fraction'], 1.0);
      expect(event['editionId'], 'audio_w');
      final session = ChapterProgressDocs.session(s, readThroughId: 'rt');
      expect(session['endFraction'], 1.0);
      expect(ListeningSession.fromJson(s.toJson()).isCompleted, isTrue);
    });

    test(
      'a finished listen marks the book read and closes its read-through',
      () {
        const clock = ChapterHlc(1, 0, 'prologue');
        final read = ChapterProgressDocs.markRead(
          now: DateTime.utc(2026, 12, 22, 16, 37),
          clock: clock,
        );
        expect(read['status'], 'read');
        expect(read['statusChangedAt'], '2026-12-22T16:37:00.000Z');
        expect(read.containsKey('activeReadThroughId'), isFalse);
        expect((read['fieldClock'] as Map).keys.toSet(), {
          'status',
          'statusChangedAt',
        });
        final fresh = ChapterProgressDocs.markRead(
          now: DateTime.utc(2026),
          clock: clock,
          newReadThroughId: 'rt-3',
        );
        expect(fresh['activeReadThroughId'], 'rt-3');

        final closed = ChapterProgressDocs.finishReadThrough(
          finishedAt: DateTime.utc(2026, 12, 22, 16, 37),
          clock: clock,
        );
        expect(closed['outcome'], 'finished');
        expect(closed['finishedAt'], '2026-12-22T16:37:00.000Z');
        expect((closed['fieldClock'] as Map).keys.toSet(), {
          'finishedAt',
          'outcome',
        });
      },
    );

    test('LWW documents carry a field clock for each field they set', () {
      const clock = ChapterHlc(1, 0, 'prologue');
      final reading = ChapterProgressDocs.markReading(
        now: DateTime.utc(2026),
        clock: clock,
        newReadThroughId: 'rt-9',
      );
      expect(reading['status'], 'reading');
      expect(reading['activeReadThroughId'], 'rt-9');
      expect((reading['fieldClock'] as Map).keys.toSet(), {
        'status',
        'statusChangedAt',
        'activeReadThroughId',
      });
      final resume = ChapterProgressDocs.markReading(
        now: DateTime.utc(2026),
        clock: clock,
      );
      expect(resume.containsKey('activeReadThroughId'), isFalse);
      expect((resume['fieldClock'] as Map).keys.toSet(), {
        'status',
        'statusChangedAt',
      });

      final rt = ChapterProgressDocs.newReadThrough(
        workId: 'w',
        ordinal: 2,
        now: DateTime.utc(2026),
        clock: clock,
      );
      expect(rt['outcome'], 'inProgress');
      expect(rt['ordinal'], 2);
      expect((rt['fieldClock'] as Map).keys.toSet(), {
        'workId',
        'ordinal',
        'startedAt',
        'outcome',
      });
    });
  });

  test('ListeningSession survives the outbox file', () {
    final s = _session(
      pauses: [ListeningPause(DateTime.utc(2026), DateTime.utc(2026, 1, 2))],
    ).withAttempt();
    final back = ListeningSession.fromJson(s.toJson());
    expect(back.toJson(), s.toJson());
    expect(back.attempts, 1);
  });

  group('LibraryController listening outbox', () {
    Future<(LibraryController, FakeChapterDataSource, LocalStorageService)>
    setUpLibrary({required ChapterBookDetails? match}) async {
      final dir = await Directory.systemTemp.createTemp('prologue_outbox_');
      addTearDown(() => dir.delete(recursive: true));
      final storage = LocalStorageService(baseDirProvider: () async => dir);
      final fake = FakeChapterDataSource();
      await storage.saveSettings(
        const AppSettings(chapterMode: ChapterConnectionMode.devEmulator),
      );
      await storage.saveAudiobooks([
        Audiobook(
          id: 'local-1',
          filePath: '/Audiobooks/dune.m4b',
          fileName: 'dune.m4b',
          title: 'Dune',
          fileSizeBytes: 1,
          duration: const Duration(hours: 1),
          chapterMatch: match,
          chapterMatchManual: match != null,
        ),
      ]);
      final library = LibraryController(
        storage: storage,
        scanner: LibraryScannerService(
          isAndroidOverride: () => false,
          defaultFolderResolver: () async => '/Audiobooks',
        ),
        chapterSync: ChapterSyncService(dataSource: fake),
      );
      // These tests drive the outbox themselves; no start-up sync.
      await library.init(autoScan: false, autoSyncChapter: false);
      return (library, fake, storage);
    }

    Future<void> listen(LibraryController library) {
      final t0 = DateTime(2026, 12, 18, 9);
      return library.recordDirectSessionToChapter(
        book: library.findById('local-1')!,
        startedAt: t0,
        endedAt: t0.add(const Duration(minutes: 5)),
        activeDurationSec: 300,
        startPosition: Duration.zero,
        endPosition: const Duration(seconds: 900),
        isCompleted: false,
      );
    }

    const shelved = ChapterBookDetails(
      workId: 'work-1',
      title: 'Dune',
      audiobookEditionId: 'ed-a',
    );

    test('writes a linked, shelved book with its edition and length', () async {
      final (library, fake, _) = await setUpLibrary(match: shelved);
      await listen(library);
      final s = fake.written.single;
      expect(s.workId, 'work-1');
      expect(s.editionId, 'ed-a');
      expect(s.totalDurationSec, 3600);
      expect(s.endPositionSec, 900);
      expect(library.pendingChapterSessions, 0);
    });

    test('writes nothing for unlinked books', () async {
      final (library, fake, _) = await setUpLibrary(match: null);
      await listen(library);
      expect(fake.written, isEmpty);
      expect(library.pendingChapterSessions, 0);
    });

    test('keeps failed writes on disk and retries them', () async {
      final (library, fake, storage) = await setUpLibrary(match: shelved);
      fake.nextResult = ListeningWriteResult.failed;
      await listen(library);
      expect(library.pendingChapterSessions, 1);
      final saved = await storage.loadListeningOutbox();
      expect(saved.single.attempts, 1);

      fake.nextResult = ListeningWriteResult.written;
      await library.flushListeningOutbox();
      expect(fake.written.single.id, saved.single.id);
      expect(library.pendingChapterSessions, 0);
      expect(await storage.loadListeningOutbox(), isEmpty);
    });

    test('signed out keeps the session; off the shelf drops it', () async {
      final (library, fake, _) = await setUpLibrary(match: shelved);
      fake.nextResult = ListeningWriteResult.signedOut;
      await listen(library);
      expect(library.pendingChapterSessions, 1);
      fake.nextResult = ListeningWriteResult.notOnShelf;
      await library.flushListeningOutbox();
      expect(library.pendingChapterSessions, 0);
    });
  });
}
