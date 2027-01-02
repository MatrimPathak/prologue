import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';

import '../support/app.dart';
import '../support/recordings.dart';

const _h = Duration(hours: 1);
const _title = 'A Court of Thorns and Roses';
final _list = find.byKey(const Key('continue-listening-editions'));
final _choice = find.byKey(const Key('recording-choice'));

Finder _row(String text) =>
    find.descendant(of: _list, matching: find.text(text));

/// Home, with the rest of the series in the library too.
Future<AppOnScreen> _home(
  WidgetTester tester, {
  ChapterBookDetails? details,
  Duration evansAt = Duration.zero,
  Duration castAt = Duration.zero,
  bool evansFinished = false,
  double textScale = 1,
  Size size = const Size(412, 915),
}) async {
  final book = details ?? acotar();
  final app = await AppOnScreen.open(
    tester,
    books: [
      ...acotarFiles(
        book,
        evansAt: evansAt,
        castAt: castAt,
        evansFinished: evansFinished,
      ),
      ...restOfSeriesFiles(),
    ],
    chapterBooks: [book, ...restOfSeries()],
    textScale: textScale,
    size: size,
  );
  final library = app.library;
  addTearDown(() => expect(touchedInSeries(library.allBooks), isEmpty));
  return app;
}

/// Home's Continue listening card for a book with several recordings.
void main() {
  group('Works', () {
    testWidgets('shows the furthest, then each recording as Chapter does', (
      tester,
    ) async {
      await _home(tester, evansAt: _h * 5, castAt: _h * 2);
      expect(_row('Editions'), findsOneWidget);
      expect(_row('Elizabeth Evans (5h/10h)'), findsOneWidget);
      expect(_row('50%'), findsOneWidget);
      expect(_row('Full cast (2h/8h)'), findsOneWidget);
      expect(_row('25%'), findsOneWidget);
      // The overall one, over the list.
      expect(find.text('50%'), findsNWidgets(2));
    });

    testWidgets('Listen plays the one last listened to, not the furthest', (
      tester,
    ) async {
      final app = await _home(tester, evansAt: _h * 5, castAt: _h * 2);
      await app.tapText('Listen');
      expect(_choice, findsNothing);
      expect(app.player.currentBookId, 'drive_c1');
      expect(app.engine.currentPosition, _h * 2);
    });

    testWidgets('Details and the card open it with that one picked', (
      tester,
    ) async {
      final app = await _home(tester, evansAt: _h * 5, castAt: _h * 2);
      for (final open in ['Details', _title]) {
        await app.tap(find.text(open).first);
        expect(find.textContaining('read by Full cast'), findsOneWidget);
        expect(find.textContaining('25% completed · 6h left'), findsOneWidget);
        expect(app.engine.loaded, isEmpty);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await app.tapText('Details');
      await app.tapKey('book-detail-play-button');
      expect(_choice, findsNothing);
      expect(app.player.currentBookId, 'drive_c1');
    });

    testWidgets('the row moves while its recording plays', (tester) async {
      final app = await _home(tester, evansAt: _h * 5, castAt: _h * 2);
      await app.tapText('Listen');
      app.engine.emitPosition(_h * 3);
      await tester.pumpAndSettle();
      expect(_row('Full cast (3h/8h)'), findsOneWidget);
      expect(_row('38%'), findsOneWidget);
      expect(_row('Elizabeth Evans (5h/10h)'), findsOneWidget);
    });
  });

  group('Nothing there', () {
    testWidgets('one recording under way needs no list', (tester) async {
      await _home(tester, evansAt: _h * 4);
      expect(_list, findsNothing);
      expect(find.text('40% · 6h left'), findsOneWidget);
    });

    testWidgets('with none under way the page opens with none picked', (
      tester,
    ) async {
      final app = await _home(tester);
      expect(_list, findsNothing);
      await app.tapText('Details');
      await app.tapKey('book-detail-play-button');
      expect(_choice, findsOneWidget);
      expect(app.engine.loaded, isEmpty);
    });
  });

  group('Offline and errors', () {
    testWidgets('both stay without a connection', (tester) async {
      final app = await _home(tester, evansAt: _h * 5, castAt: _h * 2);
      app.chapter.offline = true;
      await app.library.syncWithChapter();
      await tester.pumpAndSettle();
      expect(_row('Full cast (2h/8h)'), findsOneWidget);
      expect(_row('Elizabeth Evans (5h/10h)'), findsOneWidget);
    });
  });

  group('Edge case', () {
    testWidgets('one only looked into for seconds is not listed', (
      tester,
    ) async {
      await _home(tester, evansAt: const Duration(seconds: 3), castAt: _h * 2);
      expect(_list, findsNothing);
      expect(find.text('25% · 6h left'), findsOneWidget);
    });

    testWidgets('one finished in an earlier read is not listed', (
      tester,
    ) async {
      await _home(tester, evansFinished: true, castAt: _h * 2);
      expect(_list, findsNothing);
      expect(find.text('25% · 6h left'), findsOneWidget);
    });

    testWidgets('two by the same narrator are told apart by publisher', (
      tester,
    ) async {
      final book = acotar();
      await _home(
        tester,
        details: ChapterBookDetails.fromJson({
          ...book.toJson(),
          'recordings': [
            for (final r in book.recordings)
              {
                ...r.toJson(),
                'narrators': ['Elizabeth Evans'],
              },
          ],
        }),
        evansAt: _h * 5,
        castAt: _h * 2,
      );
      expect(_row('Elizabeth Evans, Recorded Books (5h/10h)'), findsOneWidget);
      expect(
        _row('Elizabeth Evans, Graphic Audio LLC (2h/8h)'),
        findsOneWidget,
      );
    });

    testWidgets('fits a small screen with large text', (tester) async {
      await _home(
        tester,
        evansAt: _h * 5,
        castAt: _h * 2,
        textScale: 2,
        size: const Size(320, 640),
      );
      // Below the greeting and the title at this size.
      await tester.dragUntilVisible(
        _row('Elizabeth Evans (5h/10h)'),
        find.byType(Scrollable).first,
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
