import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/player_screen.dart';
import 'package:prologue/services/prologue_bridge_service.dart';

import '../support/app.dart';
import '../support/fakes.dart';

Future<(AppOnScreen, FakeBridge)> _open(WidgetTester tester) async {
  final bridge = FakeBridge();
  final app = await AppOnScreen.open(
    tester,
    bridge: bridge,
    books: [
      bookOf(
        'b',
        title: 'Dune',
        position: const Duration(minutes: 10),
        match: const ChapterBookDetails(workId: 'w', title: 'Dune'),
      ),
    ],
  );
  return (app, bridge);
}

/// Chapter opening a book in Prologue, and leaving the app and coming back.
void main() {
  group('Works', () {
    testWidgets('a book sent from Chapter opens at its place and plays', (
      tester,
    ) async {
      final (app, bridge) = await _open(tester);
      bridge.send(
        const PrologueDeepLink(
          workId: 'w',
          position: Duration(minutes: 42),
          autoPlay: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(app.engine.currentPosition, const Duration(minutes: 42));
      expect(app.engine.isPlaying, isTrue);
    });

    testWidgets('without autoplay it opens paused where it was left', (
      tester,
    ) async {
      final (app, bridge) = await _open(tester);
      bridge.send(const PrologueDeepLink(workId: 'w'));
      await tester.pumpAndSettle();
      expect(app.engine.currentPosition, const Duration(minutes: 10));
      expect(app.engine.isPlaying, isFalse);
    });

    testWidgets('coming back to the app reads Chapter', (tester) async {
      final (app, _) = await _open(tester);
      final before = app.chapter.fullFetches;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(app.chapter.fullFetches, greaterThan(before));
      expect(tester.takeException(), isNull);
    });
  });

  group('Edge case', () {
    testWidgets('Back from another tab goes to Home first', (tester) async {
      final (app, _) = await _open(tester);
      await app.tapText('Library');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Continue listening'), findsOneWidget);
    });
  });

  group('Nothing there', () {
    testWidgets('a book not here says so and opens nothing', (tester) async {
      final (_, bridge) = await _open(tester);
      bridge.send(const PrologueDeepLink(workId: 'other', title: 'Emma'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Audiobook not found'), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
    });
  });
}
