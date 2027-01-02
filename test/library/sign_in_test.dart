import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/prologue_bridge_service.dart';

import '../support/fakes.dart';

/// Signing in to Chapter, with Google or through the Chapter app.
void main() {
  Future<TestPrologue> signedOut({
    FakeBridge? bridge,
    ChapterConnectionMode mode = ChapterConnectionMode.disabled,
  }) => TestPrologue.start(
    [],
    settings: AppSettings(
      audiobooksFolderPath: '/Audiobooks',
      chapterMode: mode,
    ),
    bridge: bridge,
    chapter: FakeChapterDataSource()..session = null,
  );

  group('Works', () {
    test('Google sign-in turns Chapter on and fetches the books', () async {
      final t = await signedOut();
      t.chapter.books = const [ChapterBookDetails(workId: 'w', title: 'Heir')];
      await t.library.signInChapterGoogle();
      expect(t.library.chapterSession!.uid, 'u1');
      expect(t.library.settings.chapterMode, ChapterConnectionMode.production);
      expect(t.library.settings.chapterUserEmail, 'reader@chapter.test');
      expect(t.library.chapterBooks.single.workId, 'w');
      expect(t.library.isSyncingChapter, isFalse);
    });

    test('signing out forgets the reader', () async {
      final t = await signedOut();
      await t.library.signInChapterGoogle();
      await t.library.signOutChapter();
      expect(t.library.chapterSession, isNull);
      expect(t.library.settings.chapterUserEmail, isNull);
      expect((await t.storage.loadSettings()).chapterUserId, isNull);
    });

    test('approved in the Chapter app, the same account is used', () async {
      final t = await TestPrologue.start(
        [],
        bridge: FakeBridge(
          handoff: const ChapterAuthHandoffResult(
            installed: true,
            approved: true,
            uid: 'u1',
          ),
        ),
      );
      await t.library.connectWithChapter();
      expect(t.library.chapterSession!.uid, 'u1');
      expect(t.library.chapterWarning, isNull);
      expect(t.chapter.fullFetches, 1);
    });

    test("the reader's name and photo are kept for offline", () async {
      final t = await TestPrologue.start(
        [],
        chapter: FakeChapterDataSource()
          ..session = const ChapterSessionInfo(
            uid: 'u1',
            displayName: 'Reader',
            photoUrl: 'https://example.com/p.jpg',
          ),
      );
      final saved = await t.storage.loadSettings();
      expect(saved.chapterUserName, 'Reader');
      expect(saved.chapterPhotoUrl, 'https://example.com/p.jpg');
    });
  });

  group('Wrong input', () {
    test('another account than the Chapter app has is pointed out', () async {
      final t = await signedOut(
        bridge: FakeBridge(
          handoff: const ChapterAuthHandoffResult(
            installed: true,
            approved: true,
            uid: 'someone-else',
            email: 'else@chapter.test',
          ),
        ),
      );
      await t.library.connectWithChapter();
      expect(t.library.chapterWarning, contains('else@chapter.test'));
    });
  });

  group('Nothing there', () {
    test('without the Chapter app, says it is not installed', () async {
      final t = await signedOut(bridge: FakeBridge());
      await t.library.connectWithChapter();
      expect(t.library.chapterError, contains('not installed'));
      expect(t.library.chapterSession, isNull);
      expect(t.library.isSyncingChapter, isFalse);
    });
  });

  group('Offline and errors', () {
    test('a sign-in that fails says so and can be tried again', () async {
      final t = await signedOut();
      t.chapter.signInError = StateError('cancelled');
      await t.library.signInChapterGoogle();
      expect(t.library.chapterError, contains('cancelled'));
      expect(t.library.chapterSession, isNull);
      expect(t.library.isSyncingChapter, isFalse);
      t.chapter.signInError = null;
      await t.library.signInChapterGoogle();
      expect(t.library.chapterError, isNull);
      expect(t.library.chapterSession, isNotNull);
    });
  });

  group('Edge case', () {
    test('not approved in the Chapter app: nothing changes', () async {
      final t = await signedOut(
        bridge: FakeBridge(
          handoff: const ChapterAuthHandoffResult(
            installed: true,
            approved: false,
          ),
        ),
      );
      await t.library.connectWithChapter();
      expect(t.library.chapterSession, isNull);
      expect(t.library.chapterError, isNull);
      expect(t.library.settings.chapterMode, ChapterConnectionMode.disabled);
    });

    test('a Chapter app that cannot approve: Google is used', () async {
      final t = await signedOut(
        bridge: FakeBridge(
          handoff: const ChapterAuthHandoffResult(
            installed: true,
            approved: false,
            error: 'no activity',
          ),
        ),
      );
      await t.library.connectWithChapter();
      expect(t.library.chapterSession, isNotNull);
    });

    test('a phone left on the test server moves to the real one', () async {
      final t = await signedOut(mode: ChapterConnectionMode.devEmulator);
      expect(t.library.settings.chapterMode, ChapterConnectionMode.production);
    });
  });
}
