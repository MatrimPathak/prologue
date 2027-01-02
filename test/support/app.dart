import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/main.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/book_detail_screen.dart';
import 'package:prologue/screens/main_shell.dart';
import 'package:prologue/screens/player_screen.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/services/listening_stats.dart';
import 'package:prologue/services/prologue_bridge_service.dart';
import 'package:prologue/services/telemetry_service.dart';
import 'package:prologue/state/library_controller.dart';
import 'package:prologue/state/player_controller.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

/// The whole app on a phone-sized screen.
class AppOnScreen {
  AppOnScreen._(this.tester, this.engine, this.chapter, this.storage);

  static Future<AppOnScreen> open(
    WidgetTester tester, {
    List<Audiobook> books = const [],
    List<ChapterBookDetails> chapterBooks = const [],
    int tab = 0,
    bool grid = true,
    bool signedIn = true,
    ChapterReadingData? reading,
    ChapterReadingData? savedReading,
    bool offline = false,
    PrologueBridgeService? bridge,
    DriveDownloadService? driveDownloads,
    TelemetryService telemetry = const TelemetryService(),
    double textScale = 1,
    Size size = const Size(412, 915),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final chapter = FakeChapterDataSource()..books = chapterBooks;
    if (!signedIn) chapter.session = null;
    if (reading != null) chapter.reading = reading;
    chapter.offline = offline;
    final storage = InMemoryStorageService(
      books: books,
      chapterBooks: chapterBooks,
      settings: AppSettings(
        audiobooksFolderPath: '/Audiobooks',
        chapterMode: signedIn
            ? ChapterConnectionMode.production
            : ChapterConnectionMode.disabled,
        missedChaptersRepaired: true,
        gridView: grid,
      ),
    );
    storage.reading = savedReading;
    final engine = FakeAudioPlayerEngine();
    await tester.pumpWidget(
      PrologueApp(
        storage: storage,
        scanner: FolderScanner(books),
        chapterSync: ChapterSyncService(dataSource: chapter),
        engine: engine,
        bridge: bridge,
        driveDownloads: driveDownloads,
        telemetry: telemetry,
        autoScanOnInit: false,
        initialTab: tab,
      ),
    );
    await tester.pumpAndSettle();
    return AppOnScreen._(tester, engine, chapter, storage);
  }

  final WidgetTester tester;
  final FakeAudioPlayerEngine engine;
  final FakeChapterDataSource chapter;
  final InMemoryStorageService storage;

  BuildContext get _shell =>
      tester.element(find.byType(MainShell, skipOffstage: false));
  LibraryController get library => _shell.read<LibraryController>();
  PlayerController get player => _shell.read<PlayerController>();
  Audiobook book([String id = 'b']) => library.findById(id)!;

  Future<void> tap(Finder finder) async {
    if (finder.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
      await tester.pumpAndSettle();
    }
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(String key) => tap(find.byKey(Key(key)));

  Future<void> tapValue(String key) => tap(find.byKey(ValueKey(key)));

  Future<void> tapText(String text) => tap(find.text(text).last);

  Future<void> scrollTo(Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
  }

  Future<void> show(Widget screen) async {
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    await tester.pumpAndSettle();
  }

  Future<void> showBook([String id = 'b']) =>
      show(BookDetailScreen(bookId: id));

  /// Opens the player on [id], paused.
  Future<void> showPlayer([String id = 'b']) async {
    await player.openBook(book(id), autoPlay: false);
    PlayerScreen.open(_shell);
    await tester.pumpAndSettle();
  }
}
