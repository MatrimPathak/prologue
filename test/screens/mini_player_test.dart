import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/screens/player_screen.dart';
import 'package:prologue/theme/cover_palette.dart';
import 'package:prologue/widgets/mini_player_bar.dart';

import '../support/app.dart';
import '../support/fakes.dart';

final _bar = find.byType(MiniPlayerBar);
Finder _inBar(Finder f) => find.descendant(of: _bar, matching: f);

Future<AppOnScreen> _open(WidgetTester tester, {int chapters = 10}) =>
    AppOnScreen.open(
      tester,
      books: [
        bookOf(
          'b',
          title: 'Dune',
          position: const Duration(minutes: 35),
          chapters: chapters,
          completed: chapters == 0 ? const [] : const [0, 1, 2],
          lastPlayedAt: DateTime(2026, 12, 20),
        ),
      ],
    );

/// The player bar at the bottom of the screens.
void main() {
  group('Works', () {
    testWidgets('offers the last book, then plays it in place', (tester) async {
      final app = await _open(tester);
      expect(_inBar(find.text('CONTINUE LISTENING')), findsOneWidget);
      await app.tapKey('bottom-player-play-pause');
      expect(app.engine.isPlaying, isTrue);
      expect(app.engine.currentPosition, const Duration(minutes: 35));
      expect(_inBar(find.text('NOW PLAYING')), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
      await app.tapKey('bottom-player-play-pause');
      expect(app.engine.isPlaying, isFalse);
    });

    testWidgets('forward and rewind move by the seconds set', (tester) async {
      final app = await _open(tester);
      await app.tapKey('bottom-player-play-pause');
      await app.tapKey('bottom-player-forward');
      expect(
        app.engine.currentPosition,
        const Duration(minutes: 35, seconds: 30),
      );
      await app.tapKey('bottom-player-rewind');
      expect(
        app.engine.currentPosition,
        const Duration(minutes: 35, seconds: 15),
      );
    });

    testWidgets('a swipe left goes to the next chapter', (tester) async {
      final app = await _open(tester);
      await app.player.openBook(app.book(), autoPlay: false);
      await tester.pumpAndSettle();
      await tester.drag(_bar, const Offset(-140, 0));
      await tester.pumpAndSettle();
      expect(app.engine.currentPosition, const Duration(minutes: 40));
    });

    testWidgets('a swipe right restarts the chapter, then goes back', (
      tester,
    ) async {
      final app = await _open(tester);
      await app.player.openBook(app.book(), autoPlay: false);
      await tester.pumpAndSettle();
      await tester.drag(_bar, const Offset(140, 0));
      await tester.pumpAndSettle();
      expect(app.engine.currentPosition, const Duration(minutes: 30));
      await tester.drag(_bar, const Offset(140, 0));
      await tester.pumpAndSettle();
      expect(app.engine.currentPosition, const Duration(minutes: 20));
    });

    testWidgets('a tap opens one player, and Back closes it', (tester) async {
      final app = await _open(tester);
      await app.tapKey('bottom-player-play-pause');
      await app.tap(_inBar(find.text('NOW PLAYING')));
      expect(find.byType(PlayerScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(PlayerScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsNothing);
    });

    testWidgets('takes its colours from the cover and stays low', (
      tester,
    ) async {
      await _open(tester);
      expect(_inBar(find.byType(CoverThemed)), findsOneWidget);
      expect(tester.getSize(_bar).height, lessThan(130));
      final fill = tester.widget<FractionallySizedBox>(
        find.byKey(const Key('bottom-player-progress-fill')),
      );
      expect(fill.widthFactor, closeTo(0.35, 0.01));
    });
  });

  group('Edge case', () {
    testWidgets('a short swipe changes nothing', (tester) async {
      final app = await _open(tester);
      await app.player.openBook(app.book(), autoPlay: false);
      await tester.pumpAndSettle();
      await tester.timedDrag(
        _bar,
        const Offset(-30, 0),
        const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
      expect(app.engine.currentPosition, const Duration(minutes: 35));
    });

    testWidgets('a book without chapters ignores swipes', (tester) async {
      final app = await _open(tester, chapters: 0);
      await app.player.openBook(app.book(), autoPlay: false);
      await tester.pumpAndSettle();
      await tester.drag(_bar, const Offset(-140, 0));
      await tester.pumpAndSettle();
      expect(app.engine.currentPosition, const Duration(minutes: 35));
    });
  });

  group('Nothing there', () {
    testWidgets('nothing started: no bar', (tester) async {
      await AppOnScreen.open(tester, books: [bookOf('n')]);
      expect(_inBar(find.byType(Text)), findsNothing);
      expect(tester.getSize(_bar).height, 0);
    });
  });
}
