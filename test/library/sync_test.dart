import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/drive_audio_service.dart';

import '../support/fakes.dart';

const _m = Duration(minutes: 1);
const _match = ChapterBookDetails(workId: 'w', title: 'Heir of Fire');

/// Reading from Chapter: pull to refresh, and the full sync.
void main() {
  ChapterBookProgress at(int minutes, {String status = 'reading'}) =>
      ChapterBookProgress(
        readingStatus: status,
        statusChangedAt: DateTime.now().add(_m),
        audioProgressSec: minutes * 60,
        audioProgressRecordedAt: DateTime.now().add(_m),
      );

  group('Works', () {
    test('pull to refresh reads progress, not the whole catalogue', () async {
      final t = await TestPrologue.start([bookOf('b', match: _match)]);
      t.chapter.progress = {'w': at(30)};
      await t.library.refreshProgress();
      expect(t.book().position, _m * 30);
      expect(t.book().displayTitle, 'Heir of Fire');
      expect(t.chapter.fullFetches, 0);
      await t.library.syncLibrary();
      expect(t.chapter.fullFetches, 1);
    });

    test('a place reached elsewhere finishes the chapters before it', () async {
      final t = await TestPrologue.start([
        bookOf('b', chapters: 10, match: _match),
      ]);
      t.chapter.progress = {'w': at(35)};
      await t.library.refreshProgress();
      expect(t.book().completedChapters, [0, 1, 2]);
      expect(t.book().progress, closeTo(0.35, 0.001));
    });

    test('a book read in Chapter is finished here', () async {
      final t = await TestPrologue.start([bookOf('b', match: _match)]);
      t.chapter.progress = {
        'w': const ChapterBookProgress(readingStatus: 'read'),
      };
      await t.library.refreshProgress();
      expect(t.book().isCompleted, isTrue);
    });

    test('coming back to the app syncs, at most once a minute', () async {
      final t = await TestPrologue.start([bookOf('b', match: _match)]);
      final now = DateTime(2026, 12, 31, 9);
      await t.library.syncOnResume(now: now);
      await t.library.syncOnResume(now: now.add(const Duration(seconds: 30)));
      expect(t.chapter.fullFetches, 1);
      await t.library.syncOnResume(now: now.add(_m * 2));
      expect(t.chapter.fullFetches, 2);
    });
  });

  group('Nothing there', () {
    test('signed out, nothing is read', () async {
      final t = await TestPrologue.start([
        bookOf('b', match: _match),
      ], chapter: FakeChapterDataSource()..session = null);
      t.chapter.progress = {'w': at(30)};
      await t.library.refreshProgress();
      await t.library.syncOnResume();
      expect(t.book().position, Duration.zero);
      expect(t.chapter.fullFetches, 0);
    });

    test('with Chapter off, a sync says to turn it on', () async {
      final t = await TestPrologue.start(
        [],
        settings: const AppSettings(audiobooksFolderPath: '/Audiobooks'),
      );
      await t.library.syncWithChapter();
      expect(t.library.chapterError, 'Enable Chapter integration first.');
    });
  });

  group('Offline and errors', () {
    test('a failed refresh says so and keeps the place', () async {
      final t = await TestPrologue.start([
        bookOf('b', position: _m * 12, match: _match),
      ]);
      t.chapter.offline = true;
      await t.library.refreshProgress();
      expect(t.library.chapterError, isNotNull);
      expect(t.library.isSyncingChapter, isFalse);
      expect(t.book().position, _m * 12);

      t.chapter.offline = false;
      await t.library.refreshProgress();
      expect(t.library.chapterError, isNull);
    });
  });

  group('Edge case', () {
    test('an older or earlier place in Chapter does not move back', () async {
      final t = await TestPrologue.start([
        bookOf(
          'b',
          position: _m * 50,
          match: _match,
          lastPlayedAt: DateTime.now(),
        ),
      ]);
      t.chapter.progress = {'w': at(30)};
      await t.library.refreshProgress();
      expect(t.book().position, _m * 50, reason: 'behind this phone');
      t.chapter.progress = {
        'w': ChapterBookProgress(
          readingStatus: 'reading',
          audioProgressSec: 80 * 60,
          audioProgressRecordedAt: DateTime(2020),
        ),
      };
      await t.library.refreshProgress();
      expect(t.book().position, _m * 50, reason: 'older than this phone');
    });

    test('a place past the end is the end', () async {
      final t = await TestPrologue.start([bookOf('b', match: _match)]);
      t.chapter.progress = {'w': at(500)};
      await t.library.refreshProgress();
      expect(t.book().isCompleted, isTrue);
      expect(t.book().position, _m * 100);
    });

    test('a book being listened to again is not finished by Chapter', () async {
      final t = await TestPrologue.start([
        bookOf('b', position: _m * 10, match: _match),
      ]);
      t.chapter.progress = {
        'w': const ChapterBookProgress(readingStatus: 'read'),
      };
      await t.library.refreshProgress();
      expect(t.book().isCompleted, isFalse);
    });
  });

  group('Past bug', () {
    test('a sync without a connection keeps the streamed books', () async {
      final streamed = reconcileDriveBooks(
        chapterBooks: const [
          ChapterBookDetails(
            workId: 'w',
            title: 'Unite Me',
            readingStatus: 'reading',
            driveFileIds: ['1AbCdEfGhIjKlMnOpQrStUvWxYz012345'],
          ),
        ],
        existing: const [],
      ).books.single.copyWith(position: _m * 131);
      final t = await TestPrologue.start([streamed]);
      t.chapter.offline = true;
      await t.library.syncWithChapter();
      expect(t.library.chapterError, isNotNull);
      expect(t.book(streamed.id).position, _m * 131);
    });

    test('Chapter is read from the server, never an empty cache', () {
      final source = File('lib/services/chapter_sync_service.dart')
          .readAsStringSync();
      expect(source, isNot(contains('.get()')));
      expect(source, contains('GetOptions(source: Source.server)'));
    });
  });
}
