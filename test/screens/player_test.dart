import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/book_detail_screen.dart';
import 'package:prologue/screens/player_screen.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/widgets/book_cover.dart';

import '../support/app.dart';
import '../support/fakes.dart';
import '../support/recordings.dart';

Future<AppOnScreen> _open(
  WidgetTester tester, {
  int chapters = 10,
  Size size = const Size(412, 915),
  double textScale = 1,
}) async {
  final app = await AppOnScreen.open(
    tester,
    size: size,
    textScale: textScale,
    books: [
      bookOf(
        'b',
        title: 'Dune',
        position: const Duration(minutes: 35),
        chapters: chapters,
        lastPlayedAt: DateTime(2026, 12, 20),
      ),
    ],
  );
  await app.showPlayer();
  return app;
}

Future<void> _menu(AppOnScreen app, String item) async {
  await app.tap(find.byTooltip('More options').last);
  await app.tapText(item);
}

/// The full player.
void main() {
  group('Works', () {
    testWidgets('plays, pauses, skips and changes chapter', (tester) async {
      final app = await _open(tester);
      await app.tap(find.byIcon(Icons.play_arrow_rounded).last);
      expect(app.engine.isPlaying, isTrue);
      await app.tap(find.byTooltip('Forward 30s').last);
      expect(app.engine.currentPosition.inSeconds, 35 * 60 + 30);
      await app.tap(find.byTooltip('Rewind 15s').last);
      expect(app.engine.currentPosition.inSeconds, 35 * 60 + 15);
      await app.tap(find.byTooltip('Next chapter'));
      expect(app.engine.currentPosition, const Duration(minutes: 40));
      await app.tap(find.byTooltip('Previous chapter'));
      expect(app.engine.currentPosition, lessThan(const Duration(minutes: 40)));
      await app.tap(find.byIcon(Icons.pause_rounded).last);
      expect(app.engine.isPlaying, isFalse);
    });

    testWidgets('the chapters sheet shows what is heard and jumps', (
      tester,
    ) async {
      final app = await AppOnScreen.open(
        tester,
        books: [
          bookOf(
            'b',
            position: const Duration(minutes: 13),
            chapters: 3,
            completed: [0],
          ),
        ],
      );
      await app.showPlayer();
      await _menu(app, 'Chapters (3)');
      expect(find.text('1/3 completed'), findsOneWidget);
      expect(find.textContaining('Completed •'), findsOneWidget);
      expect(find.text('03:00 / 10:00 • 30%'), findsOneWidget);
      await app.tapText('Chapter 3');
      expect(app.engine.currentPosition, const Duration(minutes: 20));
      expect(find.text('1/3 completed'), findsNothing);
    });

    testWidgets('the speed chosen is used and shown', (tester) async {
      final app = await _open(tester);
      await _menu(app, 'Speed (1x)');
      await app.tapText('1.5x');
      expect(app.engine.currentSpeed, 1.5);
      await app.tap(find.byTooltip('More options').last);
      expect(find.text('Speed (1.5x)'), findsOneWidget);
    });

    testWidgets('the sleep timer is set and turned off', (tester) async {
      final app = await _open(tester);
      await _menu(app, 'Sleep timer');
      await app.tapText('End of chapter');
      expect(app.player.sleepAtEndOfChapter, isTrue);
      await _menu(app, 'Sleep (End of ch.)');
      await app.tapText('Off');
      expect(app.player.hasSleepTimer, isFalse);
    });

    testWidgets('a bookmark is added, opened and removed', (tester) async {
      final app = await _open(tester);
      await _menu(app, 'Bookmarks (0)');
      expect(
        find.text('No bookmarks saved for this book yet.'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'The spice');
      await app.tapText('Add');
      expect(app.book().bookmarks.single.note, 'The spice');

      await app.player.seekTo(const Duration(minutes: 80));
      await _menu(app, 'Bookmarks (1)');
      await app.tapText('The spice');
      expect(app.engine.currentPosition, const Duration(minutes: 35));

      await _menu(app, 'Bookmarks (1)');
      await app.tap(find.byIcon(Icons.delete_outline_rounded));
      expect(app.book().bookmarks, isEmpty);
    });

    testWidgets('time is shown by chapter or for the whole book', (
      tester,
    ) async {
      final app = await _open(tester);
      final byChapter = app.player.chapterViewEnabled;
      expect(find.text(byChapter ? '05:00' : '35:00'), findsOneWidget);
      await _menu(app, byChapter ? 'Full book' : 'By chapter');
      expect(find.text(byChapter ? '35:00' : '05:00'), findsOneWidget);
    });

    testWidgets('stop at the end of a chapter is turned on and off', (
      tester,
    ) async {
      final app = await _open(tester);
      await _menu(app, 'Auto-next ch.');
      expect(app.player.pauseAfterChapter, isTrue);
      await _menu(app, 'Stop at ch. end');
      expect(app.player.pauseAfterChapter, isFalse);
    });

    testWidgets('Mark Done finishes the book and stops it', (tester) async {
      final app = await _open(tester);
      await app.player.togglePlayPause();
      await tester.pumpAndSettle();
      await _menu(app, 'Mark Done');
      expect(app.book().isCompleted, isTrue);
      expect(app.engine.isPlaying, isFalse);
    });

    testWidgets('Book info opens the book, with no second player bar', (
      tester,
    ) async {
      final app = await _open(tester);
      await _menu(app, 'Book info');
      expect(find.byType(BookDetailScreen), findsOneWidget);
      expect(find.byKey(const Key('bottom-player-play-pause')), findsNothing);
    });

    testWidgets('dragging the slider moves within the chapter or book', (
      tester,
    ) async {
      final app = await _open(tester);
      final slider = find.byType(Slider);
      await tester.tapAt(tester.getCenter(slider));
      await tester.pumpAndSettle();
      final middle = app.player.chapterViewEnabled ? 35 : 50;
      expect(app.engine.currentPosition.inMinutes, closeTo(middle, 1));
    });
  });

  group('Edge case', () {
    testWidgets('the cover fills the width there is', (tester) async {
      await _open(tester, size: const Size(400, 800));
      expect(tester.getSize(find.byType(BookCover)), const Size(352, 352));
    });

    for (final (size, text) in const [
      (Size(320, 568), 1.0),
      (Size(340, 620), 1.3),
      (Size(360, 740), 1.6),
      (Size(412, 915), 2.0),
      (Size(740, 360), 1.0),
    ]) {
      testWidgets('fits ${size.width.round()}x${size.height.round()} '
          'at ${text}x text', (tester) async {
        await _open(tester, size: size, textScale: text);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a book without chapters has no chapter controls', (
      tester,
    ) async {
      final app = await _open(tester, chapters: 0);
      expect(find.byTooltip('Next chapter'), findsNothing);
      await app.tap(find.byTooltip('More options').last);
      expect(find.textContaining('Chapters ('), findsNothing);
      expect(find.text('Auto-next ch.'), findsNothing);
      expect(find.text('Book info'), findsOneWidget);
    });

    testWidgets('a bookmark without a note still has a name', (tester) async {
      final app = await _open(tester);
      await _menu(app, 'Bookmarks (0)');
      await app.tapText('Add');
      expect(app.book().bookmarks.single.note, isNotEmpty);
    });
  });

  group('Past bug', () {
    testWidgets('full book shows every file of the recording', (tester) async {
      final details = acotar();
      final app = await AppOnScreen.open(
        tester,
        books: acotarFiles(details),
        chapterBooks: [details],
      );
      await app.library.updateBook(
        app.book('drive_c1').copyWith(chapters: tenMinuteChapters(24)),
      );
      await app.showPlayer('drive_c1');
      if (app.player.chapterViewEnabled) await _menu(app, 'Full book');
      // Two files of 4 h: the slider is 8 h long, not 4.
      expect(find.text('-8:00:00'), findsOneWidget);
      expect(find.textContaining('0% completed'), findsWidgets);
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.max, 8 * 3600);
      slider.onChangeEnd!(5 * 3600);
      await tester.pumpAndSettle();
      expect(app.player.currentBookId, 'drive_c2');
      expect(app.engine.currentPosition, const Duration(hours: 1));
      expect(find.text('5:00:00'), findsOneWidget);
      expect(find.text('-3:00:00'), findsOneWidget);
    });
  });

  group('Nothing there', () {
    testWidgets('no book open says how to start', (tester) async {
      final app = await AppOnScreen.open(tester);
      await app.show(const PlayerScreen());
      expect(
        find.text('Select an audiobook from your library to play.'),
        findsOneWidget,
      );
    });
  });

  group('Offline and errors', () {
    testWidgets('a book that cannot be played says why', (tester) async {
      final app = await AppOnScreen.open(
        tester,
        chapterBooks: const [
          ChapterBookDetails(
            workId: 'd',
            title: 'Dune',
            driveFileIds: ['file'],
          ),
        ],
      );
      app.engine.loadError = const DriveFileUnavailable('Blocked.');
      await app.showPlayer(driveBookId('file'));
      expect(find.text('Blocked.'), findsOneWidget);
      expect(find.byKey(const Key('player-loading')), findsNothing);
    });
  });
}
