import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/services/prologue_bridge_service.dart';

/// Links from the Chapter app, and questions to it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.chapterreads.prologue/bridge');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final bridge = PrologueBridgeService();

  void answer(Future<Object?> Function(MethodCall call)? handler) =>
      messenger.setMockMethodCallHandler(channel, handler);
  tearDown(() => answer(null));

  group('Works', () {
    test('a link names a book, a place and whether to play', () {
      final link = PrologueDeepLink.tryParse(
        'prologue://play?workId=w1&title=Heir%20of%20Fire'
        '&positionMs=5000&autoPlay=true',
      )!;
      expect((link.workId, link.title), ('w1', 'Heir of Fire'));
      expect(link.position, const Duration(seconds: 5));
      expect(link.autoPlay, isTrue);
      final book = PrologueDeepLink.tryParse('prologue://book/b1')!;
      expect((book.bookId, book.autoPlay), ('b1', false));
    });

    test('opens Chapter, and a book in Chapter', () async {
      final calls = <MethodCall>[];
      answer((call) async {
        calls.add(call);
        return true;
      });
      expect(await bridge.openChapter(), isTrue);
      expect(await bridge.openInChapter(' w '), isTrue);
      expect(calls.map((c) => c.method), ['openChapter', 'openInChapter']);
      expect(calls.last.arguments, {'workId': 'w'});
    });

    test("Chapter's answer to a sign-in is read", () async {
      answer((_) async => {'installed': true, 'approved': true, 'uid': 'u1'});
      final result = await bridge.requestChapterAuth();
      expect(
        (result.installed, result.approved, result.uid),
        (true, true, 'u1'),
      );
    });
  });

  group('Wrong input', () {
    test('a link that is not ours, or names no book, is ignored', () {
      for (final raw in [
        null,
        '',
        '  ',
        'https://example.com/book/b1',
        'prologue://play',
        'prologue://play?workId=%20',
        '::bad::',
      ]) {
        expect(PrologueDeepLink.tryParse(raw), isNull, reason: '$raw');
      }
    });

    test('a place that is not a number is left out', () {
      for (final at in ['x', '-5']) {
        expect(
          PrologueDeepLink.tryParse('prologue://play?bookId=b&positionMs=$at')!
              .position,
          isNull,
        );
      }
    });

    test('a book without an id is not opened', () async {
      answer((_) async => true);
      expect(await bridge.openInChapter('  '), isFalse);
    });
  });

  group('Nothing there', () {
    test('without the Chapter app every question answers no', () async {
      expect(await bridge.getInstalledChapterPackage(), isNull);
      expect(await bridge.openChapter(), isFalse);
      expect(await bridge.openInChapter('w'), isFalse);
      expect(await bridge.getInitialDeepLink(), isNull);
      expect((await bridge.requestChapterAuth()).installed, isFalse);
      await bridge.updateBridgeSnapshots(booksJson: '[]');
    });
  });

  group('Offline and errors', () {
    test('an error from Chapter is passed on', () async {
      answer((_) async => throw PlatformException(code: 'x', message: 'busy'));
      final result = await bridge.requestChapterAuth();
      expect((result.installed, result.approved), (true, false));
      expect(result.error, 'busy');
    });
  });
}
