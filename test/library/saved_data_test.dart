import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/services/listening_stats.dart';
import 'package:prologue/services/storage_service.dart';

import '../support/fakes.dart';

/// The files Prologue keeps on the phone.
void main() {
  late Directory dir;
  late LocalStorageService storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('prologue_saved_');
    storage = LocalStorageService(baseDirProvider: () async => dir);
  });
  tearDown(() => dir.delete(recursive: true));

  const files = [
    'audiobooks.json',
    'settings.json',
    'chapter_books.json',
    'chapter_outbox.json',
    'listening_history.json',
    'chapter_reading.json',
  ];

  ListeningSession session(String id) => ListeningSession(
    id: id,
    eventId: 'e$id',
    bookId: 'b',
    workId: 'w',
    startedAt: DateTime.utc(2026, 12, 30),
    endedAt: DateTime.utc(2026, 12, 30, 1),
    activeDurationSec: 3600,
    startPositionSec: 0,
    endPositionSec: 3600,
  );

  Future<void> expectEmpty() async {
    expect(await storage.loadAudiobooks(), isEmpty);
    expect(
      (await storage.loadSettings()).toJson(),
      const AppSettings().toJson(),
    );
    expect(await storage.loadChapterBooks(), isEmpty);
    expect(await storage.loadListeningOutbox(), isEmpty);
    expect(await storage.loadListeningHistory(), isEmpty);
    expect(await storage.loadReadingData(), isNull);
  }

  group('Works', () {
    test('everything comes back after a restart', () async {
      final book =
          bookOf(
            'b',
            chapters: 3,
            completed: [0],
            position: const Duration(minutes: 12),
            match: const ChapterBookDetails(workId: 'w', title: 'Heir'),
          ).copyWith(
            bookmarks: [
              AudiobookBookmark(
                id: '1',
                position: const Duration(minutes: 3),
                note: 'Here',
                createdAt: DateTime.utc(2026),
              ),
            ],
          );
      await storage.saveAudiobooks([book]);
      await storage.saveSettings(const AppSettings(skipBackSeconds: 10));
      await storage.saveChapterBooks([book.chapterMatch!]);
      await storage.saveListeningOutbox([session('1')]);
      await storage.saveListeningHistory([session('1'), session('2')]);
      await storage.saveReadingData(const ChapterReadingData(uid: 'u1'));

      final again = LocalStorageService(baseDirProvider: () async => dir);
      expect((await again.loadAudiobooks()).single.toJson(), book.toJson());
      expect((await again.loadSettings()).skipBackSeconds, 10);
      expect((await again.loadChapterBooks()).single.workId, 'w');
      expect((await again.loadListeningOutbox()).single.id, '1');
      expect(await again.loadListeningHistory(), hasLength(2));
      expect((await again.loadReadingData())!.uid, 'u1');
    });
  });

  group('Wrong input', () {
    test('a damaged file is started again, not a crash', () async {
      for (final name in files) {
        await File('${dir.path}/$name').writeAsString('{"half');
      }
      await expectEmpty();
    });

    test('an empty file is the same as none', () async {
      for (final name in files) {
        await File('${dir.path}/$name').writeAsString('  ');
      }
      await expectEmpty();
    });
  });

  group('Nothing there', () {
    test('a new phone starts empty', expectEmpty);
  });

  group('Edge case', () {
    test('many saves at once leave the last one, whole', () async {
      await Future.wait([
        for (var i = 0; i < 20; i++) storage.saveAudiobooks([bookOf('$i')]),
      ]);
      expect((await storage.loadAudiobooks()).single.id, '19');
      expect(
        dir.listSync().map((f) => f.path),
        everyElement(isNot(endsWith('.tmp'))),
      );
    });
  });
}
