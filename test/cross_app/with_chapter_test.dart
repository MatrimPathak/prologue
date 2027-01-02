import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_sync_service.dart';

import '../support/fakes.dart';
import 'handover.dart';
import 'shared_database.dart';

const _dcc = '01a2319f-dcc';
const _unravel = '01a2319f-unravel';
const _length = Duration(seconds: 48693);
const _m = Duration(minutes: 1);
final _morning = DateTime.utc(2027, 1, 1, 8);

void main() {
  late SharedDatabase db;

  Future<TestPrologue> prologue() async {
    db = SharedDatabase();
    await db.put(readHandover('1_chapter_shelf'));
    Audiobook file(String id, String workId, String title, String edition) =>
        bookOf(
          id,
          chapters: 0,
          match: ChapterBookDetails(
            workId: workId,
            title: title,
            audiobookEditionId: edition,
          ),
        ).copyWith(duration: _length);
    final t = await TestPrologue.start([
      file('dcc', _dcc, 'Dungeon Crawler Carl', 'dcc-audio'),
      file('unravel', _unravel, 'Unravel Me', 'unravel-audio'),
    ], chapter: db);
    t.now = _morning;
    db.clock = () => t.now;
    return t;
  }

  Future<Map<String, dynamic>> library(String workId) async =>
      (await db.reader.collection('library').doc(workId).get()).data()!;

  group('Works', () {
    test(
      'Chapter knows what is playing, and where, before it is paused',
      () async {
        final t = await prologue();
        final stages = <String, Documents>{};
        await t.play('dcc');
        await t.listen(const Duration(seconds: 15));
        await settle();
        stages['15 seconds in'] = await db.saved();
        expect((await library(_dcc))['status'], 'reading');

        await t.listen(_m * 60);
        await settle();
        stages['an hour in'] = await db.saved();

        await t.listen(const Duration(seconds: 285));
        await t.player.togglePlayPause();
        await settle();
        stages['paused'] = await db.saved();
        expectHandover('2_prologue_listened', stages, app: 'prologue');
      },
    );

    test('progress logged in Chapter moves the book on in Prologue', () async {
      final t = await prologue();
      await db.put(readHandover('3_chapter_read_on'));
      await t.library.pullToRefresh();
      expect(t.book('dcc').position, const Duration(hours: 4));
      expect(t.book('dcc').chapterMatch?.readingStatus, 'reading');
      expect(t.library.chapterUnreachable, isFalse);
    });

    test(
      'there and back: Chapter reads on, Prologue carries on from there',
      () async {
        final t = await prologue();
        await db.put(readHandover('3_chapter_read_on'));
        await t.library.pullToRefresh();
        t.now = _morning.add(const Duration(hours: 5));
        await t.play('dcc');
        await t.listen(const Duration(seconds: 15));
        await settle();
        final progress = await FirestoreChapterDataSource.progressOf(db.reader);
        expect(progress[_dcc]!.audioProgressSec, 4 * 3600 + 15);
        final reads = await db.reader.collection('readThroughs').get();
        expect(reads.docs, hasLength(2), reason: 'the same read goes on');
      },
    );

    test('leaving Prologue sends the place at once', () async {
      final t = await prologue();
      await t.play('dcc');
      await t.listen(_m * 2);
      await t.player.sendPlace();
      final progress = await FirestoreChapterDataSource.progressOf(db.reader);
      expect(progress[_dcc]!.audioProgressSec, 120);
    });
  });

  group('Nothing there', () {
    test('a tap on play that is paused straight away sends nothing', () async {
      final t = await prologue();
      await t.play('dcc');
      await t.listen(const Duration(seconds: 5));
      await t.player.sendPlace();
      await t.player.togglePlayPause();
      await settle();
      expect((await library(_dcc))['status'], 'wantToRead');
    });

    test('a book taken off the shelf in Chapter stays off', () async {
      final t = await prologue();
      await db.reader.collection('library').doc(_dcc).update({'removed': true});
      await t.play('dcc');
      await t.listen(_m);
      await settle();
      expect((await library(_dcc))['status'], 'wantToRead');
      expect(t.library.pendingChapterSessions, 0);
    });
  });

  group('Offline and errors', () {
    test('listening without a connection arrives once there is one', () async {
      final t = await prologue();
      db.offline = true;
      await t.play('dcc');
      await t.listen(_m * 30);
      await t.player.togglePlayPause();
      await settle();
      expect(t.library.chapterUnreachable, isTrue);
      expect(t.library.pendingChapterSessions, 1, reason: 'one session, whole');

      db.offline = false;
      await t.library.pullToRefresh();
      expect(t.library.chapterUnreachable, isFalse);
      expect(t.library.pendingChapterSessions, 0);
      final sessions = await db.reader.collection('sessions').get();
      expect(sessions.docs.single.data()['activeDurationSec'], 1800);
      expect((await library(_dcc))['status'], 'reading');
    });
  });

  group('Edge case', () {
    test('switching books: each keeps its own place in Chapter', () async {
      final t = await prologue();
      await t.play('dcc');
      await t.listen(_m * 7);
      await t.play('unravel');
      await t.listen(_m);
      await settle();
      final progress = await FirestoreChapterDataSource.progressOf(db.reader);
      expect(progress[_dcc]!.audioProgressSec, 420);
      expect(progress[_unravel]!.audioProgressSec, lessThan(120));
      final sessions = await db.reader.collection('sessions').get();
      expect(sessions.docs.map((d) => d.data()['workId']), [_dcc]);
    });
  });

  group('Past bug', () {
    test('five minutes of playing without a pause reaches Chapter', () async {
      final t = await prologue();
      await t.play('dcc');
      await t.listen(_m * 6);
      await settle();
      expect(t.player.isPlaying, isTrue);
      final progress = await FirestoreChapterDataSource.progressOf(db.reader);
      expect(progress[_dcc]!.audioProgressSec, greaterThanOrEqualTo(300));
      expect((await library(_dcc))['status'], 'reading');
    });
  });
}
