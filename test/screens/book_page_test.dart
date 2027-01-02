import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';

import '../support/app.dart';
import '../support/fakes.dart';

const _match = ChapterBookDetails(
  workId: 'w',
  title: 'Dune',
  authors: ['Frank Herbert'],
  seriesName: 'Dune Chronicles',
  seriesPosition: 1,
  narrator: 'Scott Brick',
  description: 'Paul moves to a desert planet.',
  genres: ['Science Fiction'],
  readingStatus: 'reading',
  rating: 4.5,
);

Future<AppOnScreen> _open(
  WidgetTester tester,
  Audiobook book, {
  List<ChapterBookDetails> chapterBooks = const [],
  FakeBridge? bridge,
  double textScale = 1,
}) async {
  final app = await AppOnScreen.open(
    tester,
    books: [book],
    chapterBooks: chapterBooks,
    bridge: bridge,
    textScale: textScale,
  );
  await app.showBook(book.id);
  return app;
}

final _dates = find.byKey(const Key('book-detail-dates'));

/// Opens Reading dates and picks [what] there.
Future<void> _change(AppOnScreen app, String what) async {
  await app.scrollTo(_dates);
  await app.tap(_dates);
  await app.tapKey('book-detail-$what');
}

/// A book's page: the top, its dates and the About tab.
void main() {
  group('Works', () {
    testWidgets('shows what Chapter knows about the book', (tester) async {
      final app = await _open(
        tester,
        bookOf('b', title: 'track 1', match: _match),
        chapterBooks: [_match],
      );
      expect(find.text('Dune'), findsWidgets);
      expect(find.textContaining('read by Scott Brick'), findsOneWidget);
      await app.scrollTo(find.text('Paul moves to a desert planet.'));
      expect(find.text('Science Fiction'), findsOneWidget);
      await app.scrollTo(find.text('Linked to "Dune"'));
      expect(find.text('Reading · 4.5★'), findsOneWidget);
    });

    test("a book's status is in Chapter's words", () {
      String? label(String? status) => ChapterBookDetails(
        workId: 'w',
        title: 'Dune',
        readingStatus: status,
      ).statusLabel;
      expect(label('wantToRead'), 'Want to Read');
      expect(label('reading'), 'Reading');
      expect(label('read'), 'Read');
      expect(label('dnf'), 'Did not finish');
      // Nothing is shown rather than a word made for the database.
      expect([label(null), label('none'), label('later')], [null, null, null]);
    });

    testWidgets('About lists what is known of the edition and the file', (
      tester,
    ) async {
      final app = await _open(
        tester,
        bookOf(
          'b',
          chapters: 10,
          match: const ChapterBookDetails(
            workId: 'w',
            title: 'Dune',
            subtitle: 'The desert planet',
            publisher: 'Macmillan Audio',
            partOfTitle: 'Dune Omnibus',
            partNumber: 1,
            collectedInTitles: ['The Great Dune Trilogy'],
          ),
        ).copyWith(bitrate: 64000, sampleRate: 44100, language: 'English'),
      );
      expect(find.text('The desert planet'), findsOneWidget);
      for (final fact in [
        'Dune Omnibus · Part 1',
        'The Great Dune Trilogy',
        'Macmillan Audio',
        'English',
        '10 chapters',
        '64 kbps',
        '44100 Hz',
      ]) {
        await app.scrollTo(find.text(fact));
        expect(find.text(fact), findsOneWidget);
      }
    });

    testWidgets('play plays in place and shows how far it is', (tester) async {
      final app = await _open(
        tester,
        bookOf('b', position: const Duration(minutes: 25)),
      );
      expect(find.text('25% completed · 1h 15m left'), findsOneWidget);
      await app.tapKey('book-detail-play-button');
      expect(app.engine.isPlaying, isTrue);
      expect(app.engine.currentPosition, const Duration(minutes: 25));
      await app.tapKey('book-detail-play-button');
      expect(app.engine.isPlaying, isFalse);
    });

    testWidgets('the menu finishes the book, then puts it back', (
      tester,
    ) async {
      final app = await _open(
        tester,
        bookOf(
          'b',
          position: const Duration(minutes: 25),
        ).copyWith(startedAt: DateTime(2026, 6, 3)),
      );
      await app.scrollTo(_dates);
      expect(find.text('Jun 3, 2026 → now'), findsOneWidget);
      await app.tapKey('book-detail-menu');
      await app.tapText('Mark as finished');
      expect(find.textContaining('Jun 3'), findsOneWidget);
      expect(find.textContaining('now'), findsNothing);
      await app.tapKey('book-detail-menu');
      await app.tapText('Mark as not started');
      await app.scrollTo(find.text('Chapter Link'));
      expect(find.byKey(const Key('book-detail-dates')), findsNothing);
      await tester.drag(find.byType(NestedScrollView), const Offset(0, 1500));
      await tester.pumpAndSettle();
      expect(find.text('Not started · 1h 40m'), findsOneWidget);
    });

    testWidgets('a date is changed, removed and set again', (tester) async {
      final app = await _open(
        tester,
        bookOf('b', finished: true).copyWith(
          startedAt: DateTime(2026, 6, 3),
          finishedAt: DateTime(2026, 6, 20),
        ),
      );
      await _change(app, 'started');
      await app.tapText('Choose a date');
      await app.tapText('5');
      await app.tapText('OK');
      expect(find.text('Jun 5 → Jun 20, 2026'), findsOneWidget);
      await _change(app, 'started');
      await app.tapText('Remove the date');
      expect(find.text('Finished Jun 20, 2026'), findsOneWidget);
      await _change(app, 'finished');
      await app.tapText('Remove the date');
      expect(find.text('Dates not set'), findsOneWidget);
      // Nothing to remove: straight to the calendar.
      await _change(app, 'finished');
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await app.tapText('Cancel');
      expect(find.text('Dates not set'), findsOneWidget);
    });

    testWidgets('a finish date finishes the book', (tester) async {
      final app = await _open(
        tester,
        bookOf('b', position: const Duration(minutes: 25)),
      );
      await _change(app, 'finished');
      await app.tapText('OK');
      expect(app.book().isCompleted, isTrue);
      expect(find.textContaining('now'), findsNothing);
      expect(_dates, findsOneWidget);
    });

    testWidgets('a read is deleted only after asking', (tester) async {
      final app = await _open(
        tester,
        bookOf('b', position: const Duration(minutes: 25)),
      );
      await _change(app, 'delete-read');
      await app.tapText('Cancel');
      expect(app.book().hasStarted, isTrue);
      await _change(app, 'delete-read');
      await app.tap(find.widgetWithText(FilledButton, 'Delete this read'));
      expect(app.book().hasStarted, isFalse);
      expect(find.text('Read deleted'), findsOneWidget);
      await app.scrollTo(find.text('Chapter Link'));
      expect(find.byKey(const Key('book-detail-dates')), findsNothing);
    });

    testWidgets('a book is linked by hand, changed and unlinked', (
      tester,
    ) async {
      const other = ChapterBookDetails(
        workId: 'x',
        title: 'Hyperion',
        authors: ['Dan Simmons'],
      );
      final app = await _open(
        tester,
        bookOf('b', title: 'zzz', author: 'Nobody'),
        chapterBooks: const [_match, other],
      );
      await app.scrollTo(find.text('Link with Chapter Book'));
      await app.tapText('Link with Chapter Book');
      await tester.enterText(find.byType(TextField), 'simmons');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Dune'), findsNothing);
      await app.tap(find.widgetWithText(ListTile, 'Hyperion'));
      expect(app.book().chapterMatch?.workId, 'x');
      expect(app.book().chapterMatchManual, isTrue);
      await app.scrollTo(find.text('Unlink'));
      await app.tapText('Unlink');
      expect(app.book().chapterMatch, isNull);
    });

    testWidgets('Open in Chapter opens this book there', (tester) async {
      final bridge = FakeBridge()..installed = 'com.chapterreads.chapter';
      final app = await _open(
        tester,
        bookOf('b', match: _match),
        bridge: bridge,
      );
      await app.tap(find.text('Open in Chapter').first);
      expect(bridge.opened, ['w']);
    });
  });

  group('Edge case', () {
    testWidgets("Chapter's dates win over the phone's", (tester) async {
      final app = await _open(
        tester,
        bookOf(
          'b',
          finished: true,
          match: ChapterBookDetails(
            workId: 'w',
            title: 'Dune',
            startedAt: DateTime(2026, 5, 1),
            finishedAt: DateTime(2026, 5, 9),
          ),
        ).copyWith(
          startedAt: DateTime(2026, 6, 3),
          finishedAt: DateTime(2026, 6, 4),
        ),
      );
      await app.scrollTo(_dates);
      expect(find.text('May 1 → May 9, 2026'), findsOneWidget);
    });

    testWidgets('a book put back since shows no old dates from Chapter', (
      tester,
    ) async {
      final app = await _open(
        tester,
        bookOf(
          'b',
          match: ChapterBookDetails(
            workId: 'w',
            title: 'Dune',
            startedAt: DateTime(2026, 5, 1),
            finishedAt: DateTime(2026, 5, 9),
          ),
        ).copyWith(resetAt: DateTime(2026, 6, 1)),
      );
      await app.scrollTo(find.text('Chapter Link'));
      expect(find.byKey(const Key('book-detail-dates')), findsNothing);
    });

    for (final text in [1.0, 1.3, 2.0]) {
      testWidgets('the dates and their sheet fit at ${text}x', (tester) async {
        final app = await _open(
          tester,
          bookOf('b', finished: true).copyWith(
            startedAt: DateTime(2025, 9, 28),
            finishedAt: DateTime(2026, 12, 30),
          ),
          textScale: text,
        );
        await app.scrollTo(_dates);
        expect(find.text('Sep 28, 2025 → Dec 30, 2026'), findsOneWidget);
        await app.tap(_dates);
        expect(find.text('Delete this read'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a long subtitle is one line until tapped', (tester) async {
      final app = await _open(
        tester,
        bookOf(
          'b',
          match: const ChapterBookDetails(
            workId: 'w',
            title: 'Dune',
            subtitle:
                'The gripping first book in the series that became the '
                'biggest science fiction epic ever told',
          ),
        ),
      );
      final line = find.byKey(const Key('book-detail-subtitle'));
      final short = tester.getSize(line).height;
      await app.tap(line);
      expect(tester.getSize(line).height, greaterThan(short * 1.9));
      await app.tap(line);
      expect(tester.getSize(line).height, short);
    });

    testWidgets('the cover opens full size, and a tap closes it', (
      tester,
    ) async {
      final app = await _open(tester, bookOf('b'));
      final cover = find.byKey(const Key('book-detail-cover'));
      final large = find.byKey(const Key('large-cover'));
      final before = tester.getSize(cover).width;
      await app.tap(cover);
      expect(tester.getSize(large).width, greaterThan(before * 1.3));
      await app.tap(large);
      expect(large, findsNothing);
      expect(cover, findsOneWidget);
    });

    testWidgets('the dates are under Details, not among the buttons', (
      tester,
    ) async {
      final app = await _open(
        tester,
        bookOf('b', finished: true).copyWith(
          startedAt: DateTime(2026, 6, 3, 9),
          finishedAt: DateTime(2026, 6, 3, 21),
        ),
      );
      await app.scrollTo(_dates);
      expect(
        tester.getTopLeft(find.text('Reading dates')).dy,
        greaterThan(tester.getTopLeft(find.text('Details')).dy),
      );
      // Started and finished on one day: said once.
      expect(find.text('Jun 3, 2026'), findsOneWidget);
    });

    testWidgets('a long description opens and closes', (tester) async {
      final long = 'Paul moves to a desert planet. ' * 20;
      final app = await _open(
        tester,
        bookOf(
          'b',
          match: ChapterBookDetails(
            workId: 'w',
            title: 'Dune',
            description: long,
          ),
        ),
      );
      await app.scrollTo(find.text('Read more'));
      await app.tapText('Read more');
      await app.scrollTo(find.text('Show less'));
      expect(find.text('Read more'), findsNothing);
    });
  });

  group('Nothing there', () {
    testWidgets('a book that is gone says so', (tester) async {
      final app = await AppOnScreen.open(tester);
      await app.showBook('none');
      expect(find.text('Audiobook not found.'), findsOneWidget);
    });

    testWidgets('an unlinked book with no Chapter books explains why', (
      tester,
    ) async {
      final app = await _open(tester, bookOf('b'));
      await app.scrollTo(find.text('Link to Chapter Book'));
      expect(
        find.textContaining('Connect Chapter in Settings'),
        findsOneWidget,
      );
      expect(find.text('Link with Chapter Book'), findsNothing);
      expect(find.text('Open in Chapter'), findsNothing);
    });

    testWidgets('no Chapter book matches the search: it says so', (
      tester,
    ) async {
      final app = await _open(
        tester,
        bookOf('b', title: 'zzz', author: 'Nobody'),
        chapterBooks: [_match],
      );
      await app.scrollTo(find.text('Link with Chapter Book'));
      await app.tapText('Link with Chapter Book');
      await tester.enterText(find.byType(TextField), 'nope');
      await tester.pumpAndSettle();
      expect(find.text('No matching books found.'), findsOneWidget);
      await app.tapText('Cancel');
      expect(app.book().chapterMatch, isNull);
    });
  });

  group('Download and Open in Chapter', () {
    final download = find.byKey(const Key('drive-download'));
    final openChapter = find.byKey(const Key('open-in-chapter'));
    final cancel = find.byKey(const Key('drive-cancel-download'));

    Future<(AppOnScreen, FakeDownloads)> streamed(
      WidgetTester tester, {
      Size size = const Size(412, 915),
      double textScale = 1,
      bool hasChapter = true,
      List<Audiobook> books = const [],
    }) async {
      final downloads = FakeDownloads();
      final app = await AppOnScreen.open(
        tester,
        books: books,
        size: size,
        textScale: textScale,
        driveDownloads: downloads,
        bridge: hasChapter
            ? (FakeBridge()..installed = 'com.chapterreads.chapter')
            : null,
        chapterBooks: const [
          ChapterBookDetails(
            workId: 'w',
            title: 'Dune',
            readingStatus: 'reading',
            driveFileIds: ['file'],
          ),
          ChapterBookDetails(
            workId: 'x',
            title: 'Hyperion',
            driveFileIds: ['other'],
          ),
        ],
      );
      await app.showBook('drive_file');
      expect(tester.takeException(), isNull);
      return (app, downloads);
    }

    group('Works', () {
      for (final width in [412.0, 340.0]) {
        testWidgets('side by side at the top, $width wide', (tester) async {
          await streamed(tester, size: Size(width, 915));
          final (a, b) = (
            tester.getRect(download),
            tester.getRect(openChapter),
          );
          expect((b.top, b.height), (a.top, a.height));
          expect(b.left, greaterThan(a.right));
          expect(b.width, moreOrLessEquals(a.width));
          // Once each: the two sections are gone from About.
          expect(find.text('Open in Chapter'), findsOneWidget);
          expect(find.text('Listening offline'), findsNothing);
          expect(find.textContaining('Linked to'), findsNothing);
        });
      }

      testWidgets('shows how far it is, and a tap stops it', (tester) async {
        final (app, downloads) = await streamed(tester);
        await tester.ensureVisible(download);
        await tester.tap(download);
        await tester.pump();
        expect(find.text('Cancel'), findsOneWidget);
        downloads.reach(0.42);
        await tester.pump();
        expect(find.text('Cancel · 42%'), findsOneWidget);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(download, findsOneWidget);
        expect(app.library.downloadError, isNull);
      });

      testWidgets('a saved book asks before its download is removed', (
        tester,
      ) async {
        final (app, downloads) = await streamed(tester);
        await app.library.updateBook(
          app
              .book('drive_file')
              .copyWith(filePath: '/saved.m4b', fileSizeBytes: 5000000),
        );
        await tester.pumpAndSettle();
        await app.tapText('Downloaded');
        await app.tapText('Cancel');
        expect(app.book('drive_file').isDownloaded, isTrue);
        await app.tapText('Downloaded');
        await app.tapKey('drive-remove-download');
        expect(app.book('drive_file').isDownloaded, isFalse);
        expect(downloads.deleted, ['/saved.m4b']);
        expect(download, findsOneWidget);
      });
    });

    group('Offline and errors', () {
      testWidgets('a failed download says why, on its own '
          'book only', (tester) async {
        final (app, downloads) = await streamed(tester);
        await tester.ensureVisible(download);
        await tester.tap(download);
        await tester.pump();
        downloads.fail('No connection');
        await tester.pumpAndSettle();
        expect(find.text('No connection'), findsOneWidget);
        expect(download, findsOneWidget);
        await app.showBook('drive_other');
        expect(find.text('No connection'), findsNothing);
      });
    });

    group('Nothing there', () {
      testWidgets('without Chapter, Download has the line', (tester) async {
        await streamed(tester, hasChapter: false);
        expect(openChapter, findsNothing);
        expect(tester.getSize(download).width, greaterThan(300));
      });
    });

    group('Edge case', () {
      testWidgets('one above the other with the largest letters', (
        tester,
      ) async {
        await streamed(tester, textScale: 2);
        expect(
          tester.getRect(openChapter).top,
          greaterThan(tester.getRect(download).bottom),
        );
      });

      testWidgets('a file of your own has no Download, and keeps its '
          'link section', (tester) async {
        final app = await _open(
          tester,
          bookOf('b', match: _match),
          bridge: FakeBridge()..installed = 'com.chapterreads.chapter',
        );
        expect(download, findsNothing);
        await app.scrollTo(find.text('Unlink'));
        expect(find.text('Change'), findsOneWidget);
      });
    });
  });

  group('Offline and errors', () {
    testWidgets('Chapter that cannot open the book says so', (tester) async {
      final bridge = FakeBridge()
        ..installed = 'com.chapterreads.chapter'
        ..opens = false;
      final app = await _open(
        tester,
        bookOf('b', match: _match),
        bridge: bridge,
      );
      await app.tap(find.text('Open in Chapter').first);
      expect(
        find.textContaining("Couldn't open this book in Chapter"),
        findsOneWidget,
      );
    });

    testWidgets(
      'a streamed book offers a download, and never says from where',
      (tester) async {
        final app = await AppOnScreen.open(
          tester,
          chapterBooks: const [
            ChapterBookDetails(
              workId: 'w',
              title: 'Dune',
              driveFileIds: ['file'],
            ),
          ],
        );
        await app.showBook('drive_file');
        await app.scrollTo(find.byKey(const Key('drive-download')));
        expect(find.text('Streamed'), findsWidgets);
        expect(find.textContaining('Google'), findsNothing);
        expect(find.textContaining('Drive'), findsNothing);
        expect(find.text('Folder Path'), findsNothing);
        expect(find.text('Unlink'), findsNothing);
      },
    );
  });
}
