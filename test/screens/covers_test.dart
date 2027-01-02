import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/theme/chapter_theme.dart';
import 'package:prologue/theme/cover_palette.dart';
import 'package:prologue/widgets/book_cover.dart';

Audiobook _book({required bool audiobookCover, String? path}) => Audiobook(
  id: 'b',
  filePath: '/Audiobooks/b.mp3',
  fileName: 'b.mp3',
  fileSizeBytes: 1,
  title: 'Heir of Fire',
  coverPath: path,
  chapterMatch: ChapterBookDetails(
    workId: 'w',
    title: 'Heir of Fire',
    coverUrl: audiobookCover ? null : 'https://covers.test/none.jpg',
    hasAudiobookCover: audiobookCover,
  ),
);

Future<Size> _size(WidgetTester tester, Audiobook book) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ChapterTheme.light(),
      home: Center(
        child: BookCover(book: book, size: 180, maxWidth: 180, maxHeight: 240),
      ),
    ),
  );
  return tester.getSize(find.byType(BookCover));
}

Future<Color> _accent(WidgetTester tester, CoverSchemeLoader loader) async {
  CoverThemed.clearCache();
  addTearDown(CoverThemed.clearCache);
  late Color seen;
  await tester.pumpWidget(
    MaterialApp(
      theme: ChapterTheme.light(),
      home: CoverThemed(
        coverUrl: 'https://covers.test/a.jpg',
        tinted: true,
        loader: loader,
        child: Builder(
          builder: (context) {
            seen = Theme.of(context).colorScheme.primary;
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return seen;
}

/// Cover shapes and the colours taken from them.
void main() {
  group('Works', () {
    testWidgets('an audiobook cover is square', (tester) async {
      final size = await _size(
        tester,
        _book(audiobookCover: true, path: '/cache/none.jpg'),
      );
      expect(size, const Size(180, 180));
    });

    testWidgets("a printed book's cover is two by three", (tester) async {
      final size = await _size(tester, _book(audiobookCover: false));
      expect(size.width, closeTo(160, 0.1));
      expect(size.height, closeTo(240, 0.1));
    });

    testWidgets('screens take their colours from the cover', (tester) async {
      final blue = ColorScheme.fromSeed(seedColor: const Color(0xFF0B57D0));
      expect(await _accent(tester, (_, _, _) async => blue), blue.primary);
    });
  });

  group('Edge case', () {
    test('a cover a few pixels off square is square', () {
      expect(BookCover.normalizeAspectRatio(1490 / 1500), 1.0);
      expect(BookCover.normalizeAspectRatio(2 / 3), closeTo(2 / 3, 0.02));
    });

    test('a cover never passes the width or height it is given', () {
      for (final ratio in [0.5, 2 / 3, 1.0, 1.4]) {
        final size = BookCover.computeCoverSize(
          aspectRatio: ratio,
          maxWidth: 200,
          maxHeight: 240,
        );
        expect(size.width, lessThanOrEqualTo(200.01));
        expect(size.height, lessThanOrEqualTo(240.01));
      }
    });
  });

  group('Offline and errors', () {
    testWidgets('a cover that cannot load leaves the usual colours', (
      tester,
    ) async {
      final usual = ChapterTheme.light().colorScheme.primary;
      expect(await _accent(tester, (_, _, _) async => null), usual);
    });
  });
}
