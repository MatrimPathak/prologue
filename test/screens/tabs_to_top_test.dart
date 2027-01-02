import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/widgets/chapter_components.dart';

import '../support/app.dart';

List<Audiobook> _books(int count) => [
  for (var i = 0; i < count; i++)
    Audiobook(
      id: 'b$i',
      filePath: '/Audiobooks/b$i.m4b',
      fileName: 'b$i.m4b',
      fileSizeBytes: 1,
      title: 'Book $i',
      author: 'Author $i',
      duration: const Duration(hours: 10),
      position: Duration(hours: i.isEven ? 1 : 0),
      lastPlayedAt: i.isEven ? DateTime(2026, 12, 1, 0, i) : null,
    ),
];

Future<AppOnScreen> _open(
  WidgetTester tester, {
  int tab = 0,
  int books = 120,
  Size size = const Size(412, 600),
}) => AppOnScreen.open(tester, tab: tab, books: _books(books), size: size);

/// Where the page on screen is scrolled to.
ScrollPosition _page(WidgetTester tester) => tester
    .stateList<ScrollableState>(find.byType(Scrollable).hitTestable())
    .firstWhere((s) => s.axisDirection == AxisDirection.down)
    .position;

Future<void> _scrollTo(WidgetTester tester, double to) async {
  _page(tester).jumpTo(to);
  await tester.pumpAndSettle();
  expect(_page(tester).pixels, greaterThan(0));
}

Future<void> _tab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(ChapterNavBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

/// Tapping the open tab again.
void main() {
  group('Works', () {
    for (final (i, label) in ['Home', 'Library', 'Settings'].indexed) {
      testWidgets('$label goes back to its top', (tester) async {
        await _open(tester, tab: i);
        await _scrollTo(tester, 150);
        await _tab(tester, label);
        expect(_page(tester).pixels, 0);
      });
    }

    testWidgets('it glides there instead of jumping', (tester) async {
      await _open(tester);
      await _scrollTo(tester, 300);
      await tester.tap(find.text('Home'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(_page(tester).pixels, inExclusiveRange(0, 300));
      await tester.pumpAndSettle();
      expect(_page(tester).pixels, 0);
    });
  });

  group('Wrong input', () {
    testWidgets('tapped twice quickly it still ends at the top', (
      tester,
    ) async {
      await _open(tester);
      await _scrollTo(tester, 300);
      await tester.tap(find.text('Home'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(_page(tester).pixels, 0);
    });
  });

  group('Nothing there', () {
    testWidgets('an empty library, or already at the top, stays put', (
      tester,
    ) async {
      await _open(tester, books: 0);
      for (final label in ['Home', 'Library', 'Settings']) {
        await _tab(tester, label);
        await _tab(tester, label);
        expect(tester.takeException(), isNull, reason: label);
      }
    });
  });

  group('Edge case', () {
    testWidgets('another tab keeps its place', (tester) async {
      await _open(tester);
      await _scrollTo(tester, 200);
      await _tab(tester, 'Library');
      await _scrollTo(tester, 400);
      await _tab(tester, 'Library');
      expect(_page(tester).pixels, 0);
      // Coming back is one tap, so it doesn't scroll either.
      await _tab(tester, 'Home');
      expect(_page(tester).pixels, 200);
    });

    testWidgets('only the shelf shown in Library moves', (tester) async {
      await _open(tester, tab: 1);
      await _scrollTo(tester, 400);
      await tester.tap(find.textContaining('Listening ('));
      await tester.pumpAndSettle();
      await _scrollTo(tester, 250);
      await _tab(tester, 'Library');
      expect(_page(tester).pixels, 0);
      expect(find.textContaining('Listening ('), findsOneWidget);
    });

    testWidgets('a row scrolled sideways stays where it is', (tester) async {
      await _open(tester, size: const Size(412, 915));
      final row = tester
          .stateList<ScrollableState>(
            find.byType(Scrollable, skipOffstage: false),
          )
          .firstWhere((s) => s.axisDirection == AxisDirection.right)
          .position;
      row.jumpTo(120);
      await _scrollTo(tester, 60);
      await _tab(tester, 'Home');
      expect(_page(tester).pixels, 0);
      expect(row.pixels, 120);
    });

    testWidgets('from the end of a long library', (tester) async {
      await _open(tester, tab: 1, books: 400);
      await _scrollTo(tester, _page(tester).maxScrollExtent);
      await _tab(tester, 'Library');
      expect(_page(tester).pixels, 0);
    });

    testWidgets('without animations when the phone turns them off', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await _open(tester);
      await _scrollTo(tester, 300);
      await tester.tap(find.text('Home'));
      await tester.pump();
      expect(_page(tester).pixels, 0);
    });
  });
}
