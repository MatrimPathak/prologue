import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/search_screen.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/widgets/book_cover.dart';

import '../support/app.dart';
import '../support/recordings.dart';

const _h = Duration(hours: 1);
final _card = find.byKey(const Key('book-detail-recordings'));
final _choice = find.byKey(const Key('recording-choice'));
const _play = 'book-detail-play-button';

/// [text] under the cover of [recording] on the page.
Finder _under(String recording, String text) => find.descendant(
  of: find.byKey(Key('recording-$recording')),
  matching: find.text(text),
);

Future<AppOnScreen> _open(
  WidgetTester tester, {
  ChapterBookDetails? details,
  Duration evansAt = Duration.zero,
  bool evansFinished = false,
  double textScale = 1,
  Size size = const Size(412, 915),
}) async {
  final book = details ?? acotar();
  final app = await AppOnScreen.open(
    tester,
    // Always among the rest of its series, which nothing done to it may touch.
    books: [
      ...restOfSeriesFiles(),
      ...acotarFiles(book, evansAt: evansAt, evansFinished: evansFinished),
    ],
    chapterBooks: [...restOfSeries(), book],
    textScale: textScale,
    size: size,
  );
  final library = app.library;
  addTearDown(() => expect(touchedInSeries(library.allBooks), isEmpty));
  await app.showBook('drive_e1');
  return app;
}

/// The Library tab with the whole series.
Future<AppOnScreen> _inLibrary(
  WidgetTester tester, {
  int tab = 1,
  Duration evansAt = Duration.zero,
  bool evansFinished = false,
}) {
  final book = acotar();
  return AppOnScreen.open(
    tester,
    tab: tab,
    grid: false,
    books: [
      ...acotarFiles(book, evansAt: evansAt, evansFinished: evansFinished),
      ...restOfSeriesFiles(),
    ],
    chapterBooks: [book, ...restOfSeries()],
  );
}

/// The recordings on a book's page.
void main() {
  group('Works', () {
    testWidgets('shows a cover for each, with who reads it and how far', (
      tester,
    ) async {
      await _open(tester, evansAt: _h * 4);
      expect(
        find.descendant(of: _card, matching: find.byType(BookCover)),
        findsNWidgets(2),
      );
      for (final text in [
        'Elizabeth Evans',
        'Recorded Books',
        '10h',
        '40% completed',
      ]) {
        expect(_under('evans', text), findsOneWidget, reason: text);
      }
      for (final text in [
        'Full cast',
        'Graphic Audio LLC',
        '8h',
        'Not started',
      ]) {
        expect(_under('cast', text), findsOneWidget, reason: text);
      }
    });

    testWidgets('a tap shows its details and plays nothing', (tester) async {
      final app = await _open(tester, evansAt: _h * 4);
      await app.tapKey('recording-cast');
      expect(app.engine.loaded, isEmpty);
      expect(app.engine.isPlaying, isFalse);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.textContaining('read by Full cast'), findsOneWidget);
      expect(find.textContaining('Graphic Audio LLC · 8h'), findsOneWidget);
      expect(find.text('Not started · 8h'), findsOneWidget);
      await app.tapKey('recording-evans');
      expect(find.textContaining('read by Elizabeth Evans'), findsOneWidget);
      expect(find.textContaining('40% completed · 6h left'), findsOneWidget);
      expect(app.engine.loaded, isEmpty);
    });

    testWidgets('Play plays the one picked, without asking which', (
      tester,
    ) async {
      final app = await _open(tester, evansAt: _h * 4);
      await app.tapKey('recording-evans');
      await app.tapKey(_play);
      expect(_choice, findsNothing);
      expect(app.player.currentBookId, 'drive_e1');
      expect(app.engine.isPlaying, isTrue);
      expect(app.engine.currentPosition, _h * 4);
    });

    testWidgets('Play with none picked asks which, each time the page opens', (
      tester,
    ) async {
      final app = await _open(tester, evansAt: _h * 4);
      await app.tapKey(_play);
      expect(_choice, findsOneWidget);
      expect(app.engine.loaded, isEmpty);
      expect(
        find.descendant(of: _choice, matching: find.byType(BookCover)),
        findsNWidgets(2),
      );
      await app.tapKey('play-recording-evans');
      expect(app.engine.isPlaying, isTrue);
      expect(app.engine.currentPosition, _h * 4);
      // Pausing never asks, nor does going on with it.
      await app.tapKey(_play);
      expect(_choice, findsNothing);
      expect(app.engine.isPlaying, isFalse);
      await app.tapKey(_play);
      expect(_choice, findsNothing);
      expect(app.engine.isPlaying, isTrue);
      await app.tapKey(_play);
      // Opened again, it asks again.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await app.showBook('drive_e1');
      await app.tapKey(_play);
      expect(_choice, findsOneWidget);
    });

    testWidgets('asks where to start, and carries on from the same share', (
      tester,
    ) async {
      final app = await _open(tester, evansAt: _h * 4);
      await app.tapKey('recording-cast');
      await app.tapKey(_play);
      expect(app.engine.isPlaying, isFalse);
      expect(find.text('Continue from about 40%'), findsOneWidget);
      await app.tapKey('recording-continue');
      expect(app.player.currentBookId, 'drive_c1');
      // 40% of 8 h.
      expect(app.engine.currentPosition, const Duration(minutes: 192));
      expect(find.textContaining('read by Full cast'), findsOneWidget);
    });

    testWidgets('from the beginning, the book keeps its progress', (
      tester,
    ) async {
      final app = await _open(tester, evansAt: _h * 4);
      await app.tapKey('recording-cast');
      await app.tapKey(_play);
      await app.tapKey('recording-beginning');
      expect(app.engine.isPlaying, isTrue);
      expect(app.engine.currentPosition, Duration.zero);
      app.engine.emitPosition(const Duration(minutes: 10));
      await tester.pumpAndSettle();
      expect(_under('evans', '40% completed'), findsOneWidget);
      expect(_under('cast', '2% completed'), findsOneWidget);
      expect(
        app.library.progressOf(app.book('drive_e1')).fraction,
        closeTo(0.4, 0.001),
      );
    });

    testWidgets('once both are under way it switches without asking where', (
      tester,
    ) async {
      final app = await _open(tester, evansAt: _h * 4);
      await app.tapKey('recording-cast');
      await app.tapKey(_play);
      await app.tapKey('recording-beginning');
      await app.tapKey('recording-evans');
      expect(app.player.currentBookId, 'drive_c1'); // Still playing.
      expect(app.engine.isPlaying, isTrue);
      await app.tapKey(_play);
      expect(find.text('Where should this recording start?'), findsNothing);
      expect(app.player.currentBookId, 'drive_e1');
      expect(app.engine.currentPosition, _h * 4);
    });

    testWidgets('a finished book starts a new read without asking where', (
      tester,
    ) async {
      final app = await _open(
        tester,
        details: acotar(status: 'read', statusChangedAt: DateTime(2026, 11)),
        evansFinished: true,
      );
      await app.tapKey(_play);
      await app.tapKey('play-recording-cast');
      expect(find.text('Where should this recording start?'), findsNothing);
      expect(app.engine.isPlaying, isTrue);
      expect(app.engine.currentPosition, Duration.zero);
      expect(_under('evans', 'Finished'), findsOneWidget);
    });

    testWidgets('in the Library, Play carries on with the one under way', (
      tester,
    ) async {
      final app = await _inLibrary(tester, evansAt: _h * 4);
      await app.tap(find.byTooltip('Play A Court of Thorns and Roses'));
      expect(_choice, findsNothing);
      expect(app.player.currentBookId, 'drive_e1');
      expect(app.engine.currentPosition, _h * 4);
    });

    testWidgets('in the Library, Play asks when none is under way', (
      tester,
    ) async {
      for (final finished in [false, true]) {
        final app = await _inLibrary(tester, evansFinished: finished);
        await app.tap(find.byTooltip('Play A Court of Thorns and Roses'));
        expect(_choice, findsOneWidget);
        expect(app.engine.loaded, isEmpty);
        await app.tapKey('play-recording-cast');
        expect(app.player.currentBookId, 'drive_c1');
        expect(app.engine.isPlaying, isTrue);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('on Home, Listen carries on with the one under way', (
      tester,
    ) async {
      final app = await _inLibrary(tester, tab: 0, evansAt: _h * 4);
      await app.tapText('Listen');
      expect(_choice, findsNothing);
      expect(app.player.currentBookId, 'drive_e1');
      expect(app.engine.currentPosition, _h * 4);
    });

    testWidgets('in Search, Play asks when none is under way', (tester) async {
      final app = await _inLibrary(tester);
      await app.show(const SearchScreen());
      await tester.enterText(find.byType(TextField).last, 'thorns and roses');
      await tester.pumpAndSettle();
      await app.tap(find.byTooltip('Play').first);
      expect(_choice, findsOneWidget);
      await app.tapKey('play-recording-evans');
      expect(app.player.currentBookId, 'drive_e1');
    });
  });

  group('Wrong input', () {
    testWidgets('closing either question plays nothing', (tester) async {
      final app = await _open(tester, evansAt: _h * 4);
      await app.tapKey(_play);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(_choice, findsNothing);
      expect(app.engine.loaded, isEmpty);
      expect(find.textContaining('read by Elizabeth Evans'), findsOneWidget);
      await app.tapKey(_play);
      await app.tapKey('play-recording-cast');
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(app.engine.loaded, isEmpty);
      expect(find.textContaining('read by Elizabeth Evans'), findsOneWidget);
    });
  });

  group('Nothing there', () {
    testWidgets('a recording without audio says so and is never asked about', (
      tester,
    ) async {
      final app = await _open(tester, details: acotar(cast: const []));
      expect(_under('cast', 'Not available yet'), findsOneWidget);
      await app.tapKey('recording-cast');
      expect(find.textContaining('read by Elizabeth Evans'), findsOneWidget);
      await app.tapKey(_play);
      expect(_choice, findsNothing);
      expect(app.player.currentBookId, 'drive_e1');
    });

    testWidgets('a book with one recording has no such list', (tester) async {
      const one = ChapterBookDetails(
        workId: 'w',
        title: 'Dune',
        driveFileIds: ['e1'],
      );
      final app = await AppOnScreen.open(
        tester,
        books: reconcileDriveBooks(
          chapterBooks: [one],
          existing: const [],
        ).books,
        chapterBooks: [one],
      );
      await app.showBook('drive_e1');
      expect(_card, findsNothing);
    });
  });

  group('Past bug', () {
    testWidgets('looking at a finished recording leaves it finished', (
      tester,
    ) async {
      final app = await _open(
        tester,
        details: acotar(status: 'read', statusChangedAt: DateTime(2026, 11)),
        evansFinished: true,
      );
      await app.tapKey('recording-cast');
      await app.tapKey('recording-evans');
      // A tap played it from the start, and it was no longer finished.
      expect(app.book('drive_e1').isCompleted, isTrue);
      expect(app.engine.loaded, isEmpty);
      expect(find.text('Finished'), findsWidgets);
    });

    testWidgets('looking at the other one does not stop what plays', (
      tester,
    ) async {
      final app = await _open(tester, evansAt: _h * 4);
      await app.tapKey('recording-evans');
      await app.tapKey(_play);
      await app.tapKey('recording-cast');
      expect(app.engine.isPlaying, isTrue);
      expect(app.player.currentBookId, 'drive_e1');
      expect(find.textContaining('read by Full cast'), findsOneWidget);
      expect(find.byTooltip('Play'), findsWidgets);
    });

    testWidgets('the page counts only the files of this recording', (
      tester,
    ) async {
      final app = await _open(tester);
      await app.tapKey('recording-cast');
      await app.tapKey(_play);
      app.engine.emitPosition(const Duration(hours: 1));
      await tester.pumpAndSettle();
      // 8 h in two files; it counted the third of A Court of Wings and Ruin.
      expect(find.textContaining('7h left'), findsWidgets);
      expect(find.textContaining('Graphic Audio LLC · 8h'), findsOneWidget);
      await tester.drag(find.byType(NestedScrollView), const Offset(0, -700));
      await tester.pumpAndSettle();
      await app.tapKey('book-detail-tab-chapters');
      expect(find.text('2 audiobook parts'), findsOneWidget);
      expect(find.textContaining('4h ·'), findsNothing);
      expect(find.text('4h'), findsNWidgets(2));
    });
  });

  group('Offline and errors', () {
    testWidgets('the recordings show without a connection', (tester) async {
      final app = await _open(tester, evansAt: _h * 4);
      app.chapter.offline = true;
      await app.library.syncWithChapter();
      await tester.pumpAndSettle();
      expect(find.text('Full cast'), findsOneWidget);
    });
  });

  group('Edge case', () {
    testWidgets('fits a small screen with large text', (tester) async {
      final app = await _open(
        tester,
        evansAt: _h * 4,
        textScale: 2,
        size: const Size(320, 640),
      );
      await app.tapKey('recording-cast');
      expect(tester.takeException(), isNull);
      await app.tapKey(_play);
      expect(tester.takeException(), isNull);
      await app.tapKey('recording-beginning');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the choice fits a small screen with large text', (
      tester,
    ) async {
      final app = await _open(tester, textScale: 2, size: const Size(320, 640));
      await app.tapKey(_play);
      expect(tester.takeException(), isNull);
      await app.tapKey('play-recording-cast');
      expect(tester.takeException(), isNull);
      expect(app.player.currentBookId, 'drive_c1');
    });

    testWidgets('the page follows a recording into its next file', (
      tester,
    ) async {
      final app = await _open(tester);
      await app.tapKey('recording-cast');
      await app.tapKey(_play);
      app.engine.emitCompletion();
      await tester.pumpAndSettle();
      expect(app.player.currentBookId, 'drive_c2');
      expect(find.byTooltip('Pause'), findsWidgets);
      await app.tapKey(_play);
      expect(app.engine.isPlaying, isFalse);
    });

    testWidgets('the library and series show the book once', (tester) async {
      final app = await _open(tester, evansAt: _h * 4);
      expect(app.library.listBooks.map((b) => b.displayTitle), {
        'A Court of Thorns and Roses',
        for (final b in restOfSeries()) b.title,
      });
      expect(app.library.listBooks, hasLength(5));
      await tester.drag(find.byType(NestedScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
      await app.tapKey('book-detail-tab-series');
      expect(tester.takeException(), isNull);
      expect(find.textContaining('5 books'), findsWidgets);
    });
  });
}
