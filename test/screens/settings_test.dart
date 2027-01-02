import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/goals_screen.dart';
import 'package:prologue/screens/insights_screen.dart';
import 'package:prologue/screens/settings_screen.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/services/prologue_bridge_service.dart';

import '../support/app.dart';
import '../support/fakes.dart';

const _linked = ChapterBookDetails(workId: 'w', title: 'Dune');

Future<AppOnScreen> _open(
  WidgetTester tester, {
  bool signedIn = true,
  FakeBridge? bridge,
  FakeTelemetry? telemetry,
}) async {
  final app = await AppOnScreen.open(
    tester,
    books: [bookOf('b', position: const Duration(minutes: 5))],
    signedIn: signedIn,
    bridge: bridge,
    telemetry: telemetry ?? FakeTelemetry(),
  );
  await app.show(const SettingsScreen());
  return app;
}

/// The Settings tab.
void main() {
  group('Works', () {
    testWidgets('Goals and Insights open from here', (tester) async {
      final app = await _open(tester);
      await app.tapKey('open-goals');
      expect(find.byType(GoalsScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await app.tapKey('open-insights');
      expect(find.byType(InsightsScreen), findsOneWidget);
    });

    testWidgets('light, dark and system change the whole app', (tester) async {
      final app = await _open(tester);
      ThemeMode mode() =>
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode!;
      expect(mode(), ThemeMode.system);
      await app.scrollTo(find.text('Dark'));
      await app.tapText('Dark');
      expect(mode(), ThemeMode.dark);
      await app.tapText('Light');
      expect(mode(), ThemeMode.light);
      expect(
        (await app.storage.loadSettings()).themePreference,
        ThemePreference.light,
      );
    });

    testWidgets('skip lengths and speed are chosen and saved', (tester) async {
      final app = await _open(tester);
      Future<void> choose(String row, String value) async {
        final tile = find.widgetWithText(ListTile, row);
        await app.scrollTo(tile);
        await app.tap(
          find.descendant(
            of: tile,
            matching: find.byWidgetPredicate((w) => w is DropdownButton),
          ),
        );
        await app.tapText(value);
      }

      await choose('Skip Backward', '10s');
      await choose('Skip Forward', '45s');
      await choose('Default Speed', '1.25x');
      final saved = await app.storage.loadSettings();
      expect((saved.skipBackSeconds, saved.skipForwardSeconds), (10, 45));
      expect(saved.defaultPlaybackSpeed, 1.25);
    });

    testWidgets('statistics and crash reports follow their switches', (
      tester,
    ) async {
      final telemetry = FakeTelemetry();
      final app = await _open(tester, telemetry: telemetry);
      expect(telemetry.applied.last, (false, false));
      await app.scrollTo(find.byKey(const Key('settings-crash')));
      await app.tapKey('settings-crash');
      expect(telemetry.applied.last, (false, true));
      await app.tapKey('settings-analytics');
      expect(telemetry.applied.last, (true, true));
      await app.tapKey('settings-crash');
      expect(telemetry.applied.last, (true, false));
    });

    testWidgets('signing out asks for nothing when all is sent', (
      tester,
    ) async {
      final app = await _open(tester);
      await app.scrollTo(find.byKey(const Key('settings-sign-out')));
      await app.tapKey('settings-sign-out');
      expect(app.library.chapterSession, isNull);
      expect(find.byKey(const Key('settings-sign-out')), findsNothing);
    });

    testWidgets('Sync Books says what it found', (tester) async {
      final app = await _open(tester);
      await app.scrollTo(find.text('Sync Books'));
      await app.tapText('Sync Books');
      expect(find.textContaining('Synced 0 Chapter books'), findsOneWidget);
    });

    for (final (what, uid, warned) in [
      ('signs in with the Chapter app', 'u1', false),
      ('points out another account in the Chapter app', 'other', true),
    ]) {
      testWidgets('Connect with Chapter $what', (tester) async {
        final app = await _open(
          tester,
          signedIn: false,
          bridge: FakeBridge(
            handoff: ChapterAuthHandoffResult(
              installed: true,
              approved: true,
              uid: uid,
              email: 'else@chapter.test',
            ),
          )..installed = 'com.chapterreads.chapter',
        );
        await app.scrollTo(find.text('Connect with Chapter'));
        await app.tapText('Connect with Chapter');
        expect(app.library.chapterSession, isNotNull);
        if (warned) {
          await app.scrollTo(find.textContaining('else@chapter.test'));
        }
        expect(
          find.textContaining('else@chapter.test'),
          warned ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('the account is deleted in Chapter, which it opens', (
      tester,
    ) async {
      final bridge = FakeBridge()..installed = 'com.chapterreads.chapter';
      final app = await _open(tester, bridge: bridge);
      await app.scrollTo(find.byKey(const Key('settings-delete-account')));
      await app.tapKey('settings-delete-account');
      expect(find.text('Delete your account in Chapter'), findsOneWidget);
      await app.tapText('Open Chapter');
      expect(bridge.opened, ['']);
      expect(app.library.chapterSession, isNotNull);
    });
  });

  group('Edge case', () {
    testWidgets('signing out with listening unsent asks first', (tester) async {
      final app = await _open(tester);
      app.chapter.nextResult = ListeningWriteResult.failed;
      final at = DateTime(2026, 12, 18, 9);
      await app.library.linkBookToChapter('b', _linked);
      await app.library.recordDirectSessionToChapter(
        book: app.book(),
        startedAt: at,
        endedAt: at.add(const Duration(minutes: 5)),
        activeDurationSec: 300,
        startPosition: Duration.zero,
        endPosition: const Duration(minutes: 5),
        isCompleted: false,
      );
      await tester.pumpAndSettle();
      await app.scrollTo(find.byKey(const Key('settings-sign-out')));
      await app.tapKey('settings-sign-out');
      expect(find.textContaining("1 listening session hasn't"), findsOneWidget);
      await app.tapText('Cancel');
      expect(app.library.chapterSession, isNotNull);
      await app.tapKey('settings-sign-out');
      await app.tap(find.widgetWithText(FilledButton, 'Sign out'));
      expect(app.library.chapterSession, isNull);
      expect(app.library.pendingChapterSessions, 1);
    });

    test('the version in About is the one in pubspec.yaml', () {
      final version = RegExp(
        r'^version: ([\d.]+)',
        multiLine: true,
      ).firstMatch(File('pubspec.yaml').readAsStringSync())![1];
      expect(prologueVersion, version);
    });
  });

  group('Nothing there', () {
    testWidgets('signed out: sign in, and no account buttons', (tester) async {
      final app = await _open(tester, signedIn: false);
      expect(find.text('Not signed in to Chapter'), findsOneWidget);
      await app.scrollTo(find.byKey(const Key('settings-chapter-google')));
      expect(find.text('Connect with Chapter'), findsNothing);
      await app.scrollTo(find.byKey(const Key('settings-about')));
      expect(find.byKey(const Key('settings-sign-out')), findsNothing);
      expect(find.byKey(const Key('settings-delete-account')), findsNothing);
    });

    testWidgets('what was taken out stays out', (tester) async {
      final app = await _open(tester);
      await app.scrollTo(find.text('PLAYBACK CONTROLS'));
      for (final gone in [
        'Browse',
        'Chapter Reader',
        'Emulator',
        'Audiobooks Folder',
        'Scan Now',
      ]) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
    });
  });

  group('Offline and errors', () {
    testWidgets('a sync that fails shows why', (tester) async {
      final app = await _open(tester);
      app.chapter.offline = true;
      await app.scrollTo(find.text('Sync Books'));
      await app.tapText('Sync Books');
      expect(app.library.chapterError, isNotNull);
      await app.scrollTo(find.text(app.library.chapterError!));
      expect(find.textContaining('Synced'), findsNothing);
    });
  });
}
