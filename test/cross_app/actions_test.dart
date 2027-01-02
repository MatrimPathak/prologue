import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/models/goal.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/services/listening_stats.dart';
import 'package:prologue/state/stats_controller.dart';

import '../support/fakes.dart';
import 'handover.dart';
import 'shared_database.dart';

const _dcc = '01a2319f-dcc';
const _length = Duration(seconds: 48693);
const _m = Duration(minutes: 1);
const _h = Duration(hours: 1);
final _morning = DateTime.utc(2027, 1, 1, 8);

/// Everything else a reader does to a book in one app, seen from the other.
void main() {
  late SharedDatabase db;

  Future<TestPrologue> open(
    List<Audiobook> books, {
    List<Documents> documents = const [],
  }) async {
    db = SharedDatabase();
    await db.put(readHandover('1_chapter_shelf'));
    for (final d in documents) {
      await db.put(d);
    }
    final t = await TestPrologue.start(books, chapter: db);
    t.now = _morning;
    db.clock = () => t.now;
    return t;
  }

  Audiobook dcc({
    Duration position = Duration.zero,
    bool finished = false,
    String? status,
  }) => bookOf(
    'dcc',
    position: position,
    finished: finished,
    lastPlayedAt: position > Duration.zero ? _morning : null,
    match: ChapterBookDetails(
      workId: _dcc,
      title: 'Dungeon Crawler Carl',
      readingStatus: status,
      audiobookEditionId: 'dcc-audio',
    ),
  ).copyWith(duration: _length);

  /// The same book as Soundbooth Theater's one file, and a full cast's two.
  List<Audiobook> twoRecordings() => [
    for (final b in reconcileDriveBooks(
      chapterBooks: [
        ChapterBookDetails(
          workId: _dcc,
          title: 'Dungeon Crawler Carl',
          driveFileIds: const ['one'],
          recordings: ChapterBookDetails.placed(const [
            BookRecording(
              id: 'dcc-audio',
              publisher: 'Soundbooth Theater',
              durationSec: 48693,
              driveFileIds: ['one'],
              isMain: true,
            ),
            BookRecording(
              id: 'dcc-cast',
              publisher: 'Full Cast',
              durationSec: 36000,
              driveFileIds: ['cast1', 'cast2'],
            ),
          ], const {}),
        ),
      ],
      existing: const [],
    ).books)
      b.copyWith(duration: b.id == 'drive_one' ? _length : _h * 5),
  ];

  Future<Map<String, dynamic>> library() async =>
      (await db.reader.collection('library').doc(_dcc).get()).data()!;

  Future<List<Map<String, dynamic>>> reads() async => [
    for (final d in (await db.reader.collection('readThroughs').get()).docs)
      if (d.data()['workId'] == _dcc) d.data(),
  ];

  Future<void> pause(TestPrologue t) async {
    await t.player.togglePlayPause();
    await settle();
  }

  group('Works', () {
    test(
      'what is done in Prologue is saved as Chapter is tested with',
      () async {
        final stages = <String, Documents>{};

        var t = await open([dcc()]);
        await t.play('dcc');
        await t.listen(_m);
        await t.playToEnd();
        await settle();
        expect(t.book('dcc').isCompleted, isTrue);
        expect((await library())['status'], 'read');
        stages['finished'] = await db.saved();

        await t.play('dcc');
        await t.listen(_m * 2);
        await pause(t);
        expect((await library())['status'], 'reading');
        expect(
          (await reads()).map((r) => r['ordinal']),
          unorderedEquals([1, 2]),
        );
        stages['listened again'] = await db.saved();

        t = await open([dcc()]);
        await t.play('dcc');
        await t.listen(_m);
        await t.playToEnd();
        await settle();
        await t.player.deleteRead(t.book('dcc'));
        await settle();
        expect((await library())['status'], 'wantToRead');
        stages['read deleted'] = await db.saved();

        t = await open([dcc()]);
        await t.play('dcc');
        await t.listen(_m * 3);
        await pause(t);
        await t.player.markWholeBookNotStarted(t.book('dcc'));
        await settle();
        expect((await library())['status'], 'wantToRead');
        stages['not started'] = await db.saved();

        t = await open(twoRecordings());
        await t.play('drive_one');
        await t.listen(_m * 10);
        await t.play('drive_cast1');
        await t.playToEnd();
        await settle();
        await t.play('drive_cast2');
        await t.listen(_m * 20);
        await pause(t);
        stages['two recordings'] = await db.saved();

        t = await open([dcc()]);
        final stats = StatsController(
          library: t.library,
          chapterSync: ChapterSyncService(dataSource: db),
          storage: t.storage,
        );
        addTearDown(stats.dispose);
        await stats.refresh();
        const goal = Goal(
          id: 'goal-1',
          metric: GoalMetric.minutes,
          period: GoalPeriod.daily,
          start: '2027-01-01',
          end: Goal.dailyEnd,
          target: 30,
        );
        expect(await stats.saveGoal(goal), isTrue);
        expect(await stats.saveGoal(goal.withTarget(45)), isTrue);
        stages['goal'] = await db.saved();

        expectHandover(
          '4_prologue_did',
          stages,
          app: 'prologue',
          timesVary: true,
        );
      },
    );

    test('a book finished in Chapter is finished here', () async {
      final t = await open([dcc(position: _m * 65)]);
      await db.put(readStages('5_chapter_did')['finished']!);
      await t.library.pullToRefresh();
      expect(t.book('dcc').isCompleted, isTrue);
      expect(t.book('dcc').chapterMatch!.finishedAt, isNotNull);
    });

    test('finished here, then started again in Chapter', () async {
      final t = await open([dcc()]);
      await t.play('dcc');
      await t.listen(_m);
      await t.playToEnd();
      await settle();
      await t.library.pullToRefresh();
      expect(t.book('dcc').isCompleted, isTrue);
      // The phone dates a listen by the real clock; starting again came after.
      final again = readStages('5_chapter_did')['started again']!;
      again['library/$_dcc']!['statusChangedAt'] = DateTime.now()
          .toUtc()
          .add(_m)
          .toIso8601String();
      await db.put(again);
      await t.library.pullToRefresh();
      expect(t.book('dcc').isCompleted, isFalse);
      expect(t.book('dcc').position, Duration.zero);
    });

    test('a book started again in Chapter starts again here', () async {
      final t = await open([
        dcc(position: _length, finished: true, status: 'read'),
      ]);
      await db.put(readStages('5_chapter_did')['started again']!);
      await t.library.pullToRefresh();
      expect(t.book('dcc').isCompleted, isFalse);
      await t.play('dcc');
      await t.listen(_m);
      await pause(t);
      expect(await reads(), hasLength(2), reason: 'the second read goes on');
      expect((await library())['status'], 'reading');
    });

    test('a goal made in Chapter is here, and a deleted one is not', () async {
      await open([dcc()]);
      await db.put(readStages('5_chapter_did')['goals']!);
      final ChapterReadingData data =
          await FirestoreChapterDataSource.readingDataOf(db.reader);
      expect(data.goals.map((g) => (g.metric, g.period, g.target)), [
        (GoalMetric.books, GoalPeriod.year, 24),
      ]);
    });
  });

  group('Edge case', () {
    test(
      'each recording keeps its own place, the second file after the first',
      () async {
        final t = await open(twoRecordings());
        await db.put(readStages('4_prologue_did')['two recordings']!);
        await t.library.pullToRefresh();
        final p = (await FirestoreChapterDataSource.progressOf(
          db.reader,
        ))[_dcc]!;
        expect(p.audioPlaces['dcc-audio']!.sec, 600);
        expect(p.audioPlaces['dcc-cast']!.sec, 5 * 3600 + 1200);
      },
    );

    test(
      'a book taken off the shelf in Chapter keeps its place here',
      () async {
        final t = await open([dcc(position: _m * 65)]);
        await db.put(readStages('5_chapter_did')['removed']!);
        await t.library.pullToRefresh();
        expect(t.book('dcc').position, _m * 65);
        expect(t.library.chapterUnreachable, isFalse);
      },
    );
  });

  group('Past bug', () {
    test(
      'one recording finished, the other listened to: it stays finished',
      () async {
        final t = await open(twoRecordings());
        await t.play('drive_one');
        await t.playToEnd();
        await settle();
        await t.library.pullToRefresh();
        t.now = t.now.add(_h);
        await t.play('drive_cast1');
        await t.listen(_m);
        await pause(t);
        await t.library.pullToRefresh();
        expect(t.book('drive_one').isCompleted, isTrue);
        expect(t.book('drive_cast1').position, _m);
      },
    );

    test('a listen after the book was finished in Chapter goes on', () async {
      final t = await open([dcc(status: 'reading')]);
      await db.put(readStages('5_chapter_did')['finished']!);
      t.now = DateTime.utc(2027, 1, 1, 13);
      await t.play('dcc');
      await t.listen(_m);
      await pause(t);
      await t.library.pullToRefresh();
      expect(t.book('dcc').isCompleted, isFalse);
      expect(t.book('dcc').position, _m);
      expect((await library())['status'], 'reading');
    });

    test(
      'finished here, then opened up again, it is not finished by itself',
      () async {
        final t = await open([dcc()]);
        // Chapter hears of it some seconds after the listen ended.
        db.clock = () => t.now.add(const Duration(seconds: 5));
        await t.play('dcc');
        await t.listen(_m);
        await t.playToEnd();
        await settle();
        await t.library.updateBook(
          t
              .book('dcc')
              .copyWith(
                isCompleted: false,
                position: _m * 65,
                lastPlayedAt: t.now.add(const Duration(seconds: 1)),
              ),
        );
        await t.library.pullToRefresh();
        expect(t.book('dcc').isCompleted, isFalse);
        expect(t.book('dcc').position, _m * 65);
      },
    );

    test('what is queued just as the last is sent is sent too', () async {
      final t = await open([dcc()]);
      Future<void> send(int minute) => t.library.recordDirectSessionToChapter(
        book: t.book('dcc'),
        startedAt: _morning.add(_m * (minute - 1)),
        endedAt: _morning.add(_m * minute),
        activeDurationSec: 60,
        startPosition: _m * (minute - 1),
        endPosition: _m * minute,
        isCompleted: false,
      );
      t.storage.onAllSent = () async {
        t.storage.onAllSent = null;
        send(2).ignore();
        await settle();
      };
      await send(1);
      await settle();
      expect(t.library.pendingChapterSessions, 0);
      final sessions = await db.reader.collection('sessions').get();
      expect(
        sessions.docs.where((d) => d.data()['workId'] == _dcc),
        hasLength(2),
      );
    });

    test('a read deleted in Chapter is not finished here any more', () async {
      final t = await open([dcc()]);
      await db.put(readStages('5_chapter_did')['finished']!);
      await t.library.pullToRefresh();
      expect(t.book('dcc').isCompleted, isTrue);
      await db.put(readStages('5_chapter_did')['read deleted']!);
      await t.library.pullToRefresh();
      expect(t.book('dcc').isCompleted, isFalse);
      expect(t.book('dcc').position, Duration.zero);
    });
  });
}
