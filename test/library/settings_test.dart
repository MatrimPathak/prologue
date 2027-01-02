import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/services/telemetry_service.dart';

import '../support/fakes.dart';

void main() {
  group('Works', () {
    test('every setting comes back as it was saved', () {
      const all = AppSettings(
        audiobooksFolderPath: '/Books',
        includeSubfolders: true,
        skipBackSeconds: 10,
        skipForwardSeconds: 45,
        defaultPlaybackSpeed: 1.25,
        gridView: true,
        sortOrder: LibrarySortOrder.author,
        themePreference: ThemePreference.dark,
        chapterViewEnabled: false,
        pauseAfterChapter: true,
        chapterMode: ChapterConnectionMode.production,
        chapterUserId: 'u1',
        chapterUserEmail: 'reader@chapter.test',
        chapterUserName: 'Reader',
        chapterPhotoUrl: 'https://example.com/p.jpg',
        missedChaptersRepaired: true,
        analyticsConsent: true,
        crashConsent: true,
      );
      expect(AppSettings.fromJson(all.toJson()).toJson(), all.toJson());
    });

    test('the grid or list choice is kept', () async {
      final t = await TestPrologue.start([]);
      final before = t.library.settings.gridView;
      await t.library.toggleGridView();
      expect((await t.storage.loadSettings()).gridView, !before);
    });

    test('statistics and crash reports follow their switches', () async {
      final telemetry = FakeTelemetry();
      final t = await TestPrologue.start([], telemetry: telemetry);
      expect(telemetry.applied, [(false, false)]);
      await t.library.updateSettings(
        t.library.settings.copyWith(analyticsConsent: true),
      );
      await t.library.updateSettings(
        t.library.settings.copyWith(crashConsent: true),
      );
      // Another setting does not touch them.
      await t.library.updateSettings(
        t.library.settings.copyWith(skipBackSeconds: 10),
      );
      expect(telemetry.applied, [(false, false), (true, false), (true, true)]);
    });

    test('statistics name what happened, never the book', () async {
      final telemetry = FakeTelemetry();
      final t = await TestPrologue.start([bookOf('b')], telemetry: telemetry);
      await t.play();
      await t.playToEnd();
      expect(telemetry.events, ['audiobook_finished', 'listening_session']);
    });

    test('a crash report carries the kind of error, not its words', () {
      final error = ScrubbedError(StateError('Heir of Fire.m4b'));
      expect('$error', 'StateError');
    });
  });

  group('Wrong input', () {
    test('settings from another version fall back to the defaults', () {
      final s = AppSettings.fromJson(const {'sortOrder': 'zzz', 'other': 1});
      expect(s.sortOrder, const AppSettings().sortOrder);
    });
  });

  group('Nothing there', () {
    test('a new phone starts with statistics and reports off', () {
      final s = AppSettings.fromJson(const {});
      expect((s.analyticsConsent, s.crashConsent), (false, false));
      expect((s.skipBackSeconds, s.skipForwardSeconds), (15, 30));
    });
  });
}
