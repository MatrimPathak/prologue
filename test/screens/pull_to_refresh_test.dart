import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/goals_screen.dart';
import 'package:prologue/screens/insights_screen.dart';
import 'package:prologue/screens/player_screen.dart';
import 'package:prologue/screens/search_screen.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/state/library_controller.dart';

import '../support/app.dart';
import '../support/recordings.dart';

const _h = Duration(hours: 1);
const _phone = Size(412, 915);

/// The user's series: one book with two recordings, and the rest of it.
Future<AppOnScreen> _open(
  WidgetTester tester, {
  int tab = 0,
  bool grid = true,
  bool signedIn = true,
  bool offline = false,
  bool empty = false,
  double textScale = 1,
  Size size = _phone,
}) {
  final book = acotar();
  return AppOnScreen.open(
    tester,
    tab: tab,
    grid: grid,
    signedIn: signedIn,
    offline: offline,
    textScale: textScale,
    size: size,
    books: empty
        ? const []
        : [...acotarFiles(book, evansAt: _h * 5), ...restOfSeriesFiles()],
    chapterBooks: empty ? const [] : [book, ...restOfSeries()],
  );
}

/// Pulls the page down with a finger from [from], a share of its height.
Future<void> _pull(
  WidgetTester tester, {
  double from = 0.45,
  bool settle = true,
}) async {
  final size = tester.view.physicalSize;
  await tester.timedDragFrom(
    Offset(size.width / 2, size.height * from),
    Offset(0, size.height * 0.5),
    const Duration(milliseconds: 400),
  );
  if (settle) await tester.pumpAndSettle();
}

/// Expects a pull to ask Chapter for what changed, once.
Future<void> _refreshes(
  WidgetTester tester,
  AppOnScreen app, {
  double from = 0.45,
}) async {
  final before = app.chapter.progressFetches;
  await _pull(tester, from: from);
  expect(app.chapter.progressFetches, before + 1);
  expect(find.byType(RefreshProgressIndicator), findsNothing);
  expect(tester.takeException(), isNull);
}

void main() {
  group('Works', () {
    testWidgets('Home', (tester) async {
      await _refreshes(tester, await _open(tester));
    });

    for (final grid in [true, false]) {
      testWidgets('Library as a ${grid ? 'grid' : 'list'}', (tester) async {
        await _refreshes(tester, await _open(tester, tab: 1, grid: grid));
      });
    }

    testWidgets('Settings', (tester) async {
      await _refreshes(tester, await _open(tester, tab: 2));
    });

    testWidgets('Search, before and after typing', (tester) async {
      final app = await _open(tester);
      await app.show(const SearchScreen());
      await _refreshes(tester, app);
      await tester.enterText(find.byType(TextField), 'court');
      await tester.pumpAndSettle();
      await _refreshes(tester, app);
      // What was typed is kept.
      expect(find.text('court'), findsOneWidget);
    });

    for (final name in ['about', 'chapters', 'series']) {
      testWidgets("a book on its $name tab", (tester) async {
        final app = await _open(tester);
        await app.showBook('drive_e1');
        final tab = find.byKey(Key('book-detail-tab-$name'));
        await tester.dragUntilVisible(
          tab,
          find.byType(NestedScrollView),
          const Offset(0, -150),
        );
        await app.tap(tab);
        tester
            .widget<NestedScrollView>(find.byType(NestedScrollView))
            .controller!
            .jumpTo(0);
        await tester.pumpAndSettle();
        await _refreshes(tester, app, from: 0.2);
        await _refreshes(tester, app, from: 0.48);
      });
    }

    testWidgets('the player', (tester) async {
      final app = await _open(tester);
      await app.showPlayer('drive_e1');
      await _refreshes(tester, app, from: 0.3);
    });

    testWidgets('Insights and Goals fetch their numbers', (tester) async {
      final app = await _open(tester);
      for (final page in const [InsightsScreen(), GoalsScreen()]) {
        await app.show(page);
        final before = app.chapter.readingFetches;
        await _pull(tester);
        expect(app.chapter.readingFetches, before + 1);
      }
    });

    testWidgets('shows what changed in Chapter', (tester) async {
      final app = await _open(tester);
      await app.showBook('drive_e1');
      app.chapter.progress = {
        app.book('drive_e1').chapterMatch!.workId: const ChapterBookProgress(
          rating: 4.5,
        ),
      };
      await _pull(tester);
      expect(app.book('drive_e1').chapterMatch!.rating, 4.5);
    });
  });

  group('Wrong input', () {
    testWidgets('a short pull does nothing', (tester) async {
      final app = await _open(tester);
      final before = app.chapter.progressFetches;
      await tester.timedDragFrom(
        const Offset(200, 400),
        const Offset(0, 50),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(app.chapter.progressFetches, before);
    });

    testWidgets('a pull sideways does nothing', (tester) async {
      final app = await _open(tester);
      await app.showBook('drive_e1');
      final before = app.chapter.progressFetches;
      await tester.timedDragFrom(
        const Offset(380, 500),
        const Offset(-300, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(app.chapter.progressFetches, before);
    });
  });

  group('Nothing there', () {
    for (final (i, page) in ['Home', 'Library'].indexed) {
      testWidgets('an empty $page gets the books from Chapter', (tester) async {
        final app = await _open(tester, tab: i, empty: true);
        expect(app.library.allBooks, isEmpty);
        app.chapter.books = restOfSeries();
        await _pull(tester);
        expect(app.library.allBooks, isNotEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a shelf filter with no books', (tester) async {
      final app = await _open(tester, tab: 1);
      await app.tap(find.textContaining('Completed').first);
      expect(find.text('No finished books yet'), findsOneWidget);
      await _refreshes(tester, app);
    });

    testWidgets('a search with no matches', (tester) async {
      final app = await _open(tester);
      await app.show(const SearchScreen());
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No matching audiobooks'), findsOneWidget);
      await _refreshes(tester, app);
    });

    testWidgets('the player with nothing picked', (tester) async {
      final app = await _open(tester);
      await app.show(const PlayerScreen());
      await _refreshes(tester, app);
    });
  });

  group('Past bug', () {
    testWidgets('no answer from Chapter: the spinner ends and it says so', (
      tester,
    ) async {
      final app = await _open(tester);
      app.chapter.silent = true;
      await _pull(tester, settle: false);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      await tester.pump(LibraryController.pullLimit);
      await tester.pumpAndSettle();
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(find.textContaining("Couldn't reach Chapter"), findsOneWidget);
      expect(find.textContaining("Can't reach Chapter"), findsOneWidget);
      // The Library page's sync button stops turning too.
      expect(app.library.isSyncingChapter, isFalse);
    });

    testWidgets('the warning goes once Chapter answers', (tester) async {
      final app = await _open(tester);
      app.chapter.offline = true;
      await _pull(tester);
      expect(find.textContaining("Can't reach Chapter"), findsOneWidget);
      app.chapter.offline = false;
      await _pull(tester);
      expect(find.textContaining("Can't reach Chapter"), findsNothing);
    });

    testWidgets('listening that failed to send is sent again by itself', (
      tester,
    ) async {
      final app = await _open(tester);
      app.chapter.nextResult = ListeningWriteResult.failed;
      final book = app.library.allBooks.firstWhere(
        (b) => b.chapterMatch != null,
      );
      await app.library.recordDirectSessionToChapter(
        book: book,
        startedAt: DateTime(2027, 1, 1, 8),
        endedAt: DateTime(2027, 1, 1, 9),
        activeDurationSec: 3600,
        startPosition: Duration.zero,
        endPosition: _h,
        isCompleted: false,
      );
      expect(app.library.chapterUnreachable, isTrue);
      app.chapter.nextResult = ListeningWriteResult.written;
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(app.chapter.written, hasLength(1));
      expect(app.library.pendingChapterSessions, 0);
      expect(app.library.chapterUnreachable, isFalse);
    });

    testWidgets('leaving Prologue while a book plays sends its place', (
      tester,
    ) async {
      final app = await _open(tester);
      final book = app.library.allBooks.firstWhere(
        (b) => b.chapterMatch != null,
      );
      await app.player.openAndPlay(book);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(app.chapter.places, isEmpty, reason: 'only just pressed play');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    });
  });

  group('Offline and errors', () {
    testWidgets('offline, the books stay and the spinner goes', (tester) async {
      final app = await _open(tester, tab: 1);
      final books = app.library.allBooks.length;
      app.chapter.offline = true;
      await _refreshes(tester, app);
      expect(app.library.allBooks, hasLength(books));
      app.chapter.offline = false;
      await _refreshes(tester, app);
    });

    testWidgets('offline with no books, a later pull still works', (
      tester,
    ) async {
      final app = await _open(tester, tab: 1, empty: true, offline: true);
      await _pull(tester);
      expect(app.library.allBooks, isEmpty);
      expect(tester.takeException(), isNull);
      app.chapter
        ..offline = false
        ..books = restOfSeries();
      await _pull(tester);
      expect(app.library.allBooks, isNotEmpty);
    });

    testWidgets('signed out, nothing is asked for', (tester) async {
      final app = await _open(tester, signedIn: false);
      await _pull(tester);
      await app.showBook('drive_e1');
      await _pull(tester);
      expect(app.chapter.progressFetches, 0);
      expect(app.chapter.fullFetches, 0);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });
  });

  group('Edge case', () {
    testWidgets('scrolling a book page back to its top is not a pull', (
      tester,
    ) async {
      final app = await _open(tester, size: const Size(412, 600));
      await app.showBook('drive_e1');
      final before = app.chapter.progressFetches;
      await tester.dragFrom(const Offset(200, 450), const Offset(0, -250));
      await tester.pumpAndSettle();
      await tester.timedDragFrom(
        const Offset(200, 300),
        const Offset(0, 200),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(app.chapter.progressFetches, before);
    });

    testWidgets('a pull in the middle of a page only scrolls it', (
      tester,
    ) async {
      final app = await _open(tester, tab: 2);
      await tester.dragFrom(const Offset(200, 600), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).hitTestable().first)
            .position
            .pixels,
        greaterThan(200),
      );
      final before = app.chapter.progressFetches;
      await tester.timedDragFrom(
        const Offset(200, 300),
        const Offset(0, 200),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(app.chapter.progressFetches, before);
    });

    testWidgets('what is playing plays on, where it was', (tester) async {
      final app = await _open(tester);
      await app.showPlayer('drive_e1');
      await app.player.togglePlayPause();
      await tester.pump();
      final at = app.engine.currentPosition;
      await _pull(tester, from: 0.3, settle: false);
      await tester.pump(const Duration(seconds: 2));
      expect(app.chapter.progressFetches, 1);
      expect(app.player.isPlaying, isTrue);
      expect(app.engine.currentPosition, at);
      expect(app.player.currentBookId, 'drive_e1');
      await app.player.togglePlayPause();
      await tester.pumpAndSettle();
    });

    testWidgets('one book on the shelf can still be pulled', (tester) async {
      final app = await AppOnScreen.open(
        tester,
        tab: 1,
        books: restOfSeriesFiles().take(1).toList(),
        chapterBooks: restOfSeries().take(1).toList(),
      );
      await _refreshes(tester, app);
    });

    testWidgets('a scroll away from the top leaves no pull behind', (
      tester,
    ) async {
      final app = await _open(tester, size: const Size(412, 600));
      await app.showBook('drive_e1');
      await tester.dragFrom(const Offset(200, 450), const Offset(0, -250));
      await tester.pumpAndSettle();
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      await tester.dragFrom(const Offset(200, 200), const Offset(0, 350));
      await tester.pumpAndSettle();
      expect(app.chapter.progressFetches, 0);
      // At the top now, so the next one is a pull.
      await _refreshes(tester, app, from: 0.3);
    });

    testWidgets('a small screen with large text', (tester) async {
      final app = await _open(tester, textScale: 2, size: const Size(360, 560));
      await app.showPlayer('drive_e1');
      await _refreshes(tester, app, from: 0.3);
      await app.show(const SearchScreen());
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      await _refreshes(tester, app, from: 0.49);
    });
  });
}
