import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:prologue/main.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/screens/book_detail_screen.dart';
import 'package:prologue/screens/home_screen.dart';
import 'package:prologue/screens/main_shell.dart';
import 'package:prologue/screens/player_screen.dart';
import 'package:prologue/screens/search_screen.dart';
import 'package:prologue/screens/settings_screen.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/library_scanner_service.dart';
import 'package:prologue/services/storage_service.dart';
import 'package:prologue/state/player_controller.dart';
import 'package:prologue/theme/chapter_theme.dart';
import 'package:prologue/theme/cover_palette.dart';
import 'package:prologue/widgets/book_cover.dart';
import 'package:prologue/widgets/chapter_components.dart';
import 'package:prologue/widgets/mini_player_bar.dart';

import 'player_and_storage_test.dart';

class InMemoryStorageService extends LocalStorageService {
  InMemoryStorageService({
    List<Audiobook> books = const [],
    this._settings = const AppSettings(audiobooksFolderPath: '/Audiobooks'),
    List<ChapterBookDetails> chapterBooks = const [],
  }) : _books = List.of(books),
       _chapterBooks = List.of(chapterBooks);

  List<Audiobook> _books;
  AppSettings _settings;
  List<ChapterBookDetails> _chapterBooks;

  @override
  Future<List<Audiobook>> loadAudiobooks() async => List.of(_books);

  @override
  Future<void> saveAudiobooks(List<Audiobook> books) async {
    _books = List.of(books);
  }

  @override
  Future<AppSettings> loadSettings() async => _settings;

  @override
  Future<void> saveSettings(AppSettings settings) async {
    _settings = settings;
  }

  @override
  Future<List<ChapterBookDetails>> loadChapterBooks() async =>
      List.of(_chapterBooks);

  @override
  Future<void> saveChapterBooks(List<ChapterBookDetails> books) async {
    _chapterBooks = List.of(books);
  }

  List<ListeningSession> _outbox = [];

  @override
  Future<List<ListeningSession>> loadListeningOutbox() async =>
      List.of(_outbox);

  @override
  Future<void> saveListeningOutbox(List<ListeningSession> sessions) async {
    _outbox = List.of(sessions);
  }
}

void main() {
  testWidgets('Library renders books, searches, and opens PlayerScreen', (
    WidgetTester tester,
  ) async {
    final storage = InMemoryStorageService(
      books: const [
        Audiobook(
          id: 'b1',
          filePath: '/Audiobooks/dune.m4b',
          fileName: 'dune.m4b',
          fileSizeBytes: 5000000,
          title: 'Dune',
          author: 'Frank Herbert',
          duration: Duration(hours: 20),
          position: Duration(hours: 2),
        ),
        Audiobook(
          id: 'b2',
          filePath: '/Audiobooks/mistborn.mp3',
          fileName: 'mistborn.mp3',
          fileSizeBytes: 4000000,
          title: 'Mistborn',
          author: 'Brandon Sanderson',
          duration: Duration(hours: 24),
        ),
      ],
    );

    final scanner = LibraryScannerService(
      isAndroidOverride: () => false,
      defaultFolderResolver: () async => '/Audiobooks',
    );
    final chapterSync = ChapterSyncService(dataSource: FakeChapterDataSource());
    final engine = FakeAudioPlayerEngine();

    await tester.pumpWidget(
      PrologueApp(
        storage: storage,
        scanner: scanner,
        chapterSync: chapterSync,
        engine: engine,
        autoScanOnInit: false,
        initialTab: 1,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Dune'), findsOneWidget);
    expect(find.text('Mistborn'), findsOneWidget);

    // App bar search action opens SearchScreen.
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Sanderson');
    await tester.pumpAndSettle();
    expect(find.text('Mistborn'), findsOneWidget);
    expect(find.text('Dune'), findsNothing);

    // Clear search and tap Mistborn to open BookDetailScreen, then open PlayerScreen.
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Mistborn').first);
    await tester.pumpAndSettle();

    expect(engine.isPlaying, isFalse);
    expect(find.byType(BookDetailScreen), findsOneWidget);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.text('Details'), findsOneWidget);
    expect(find.byKey(const Key('book-detail-play-button')), findsOneWidget);
    expect(
      find.byKey(const Key('book-detail-open-player-button')),
      findsNothing,
    );
    expect(find.text('Resume'), findsNothing);
    expect(find.text('Player'), findsNothing);

    await tester.tap(find.byKey(const Key('book-detail-play-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('book-detail-play-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('NOW PLAYING'));
    await tester.pumpAndSettle();

    expect(engine.isPlaying, isFalse);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.text('Now Playing'), findsNothing);
    expect(find.text('Mistborn'), findsWidgets);
    expect(find.text('Brandon Sanderson'), findsWidgets);
    expect(find.textContaining('% completed'), findsOneWidget);
    expect(find.text('Bookmarks (0)'), findsNothing);

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Bookmarks (0)'), findsOneWidget);
    expect(find.text('Book info'), findsOneWidget);
  });

  testWidgets(
    'Chapters sheet shows completed state and active chapter progress',
    (WidgetTester tester) async {
      final storage = InMemoryStorageService(
        books: const [
          Audiobook(
            id: 'chbook',
            filePath: '/Audiobooks/crown.mp3',
            fileName: 'crown.mp3',
            fileSizeBytes: 5000000,
            title: 'Crown of Midnight',
            author: 'Sarah J. Maas',
            duration: Duration(minutes: 30),
            position: Duration(minutes: 13),
            completedChapters: [0],
            chapters: [
              AudiobookChapter(start: Duration.zero, title: 'Opening'),
              AudiobookChapter(start: Duration(minutes: 10), title: 'Midnight'),
              AudiobookChapter(start: Duration(minutes: 20), title: 'Finale'),
            ],
          ),
        ],
      );

      final scanner = LibraryScannerService(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => '/Audiobooks',
      );
      final chapterSync = ChapterSyncService(
        dataSource: FakeChapterDataSource(),
      );
      final engine = FakeAudioPlayerEngine();

      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: scanner,
          chapterSync: chapterSync,
          engine: engine,
          autoScanOnInit: false,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Crown of Midnight'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('book-detail-play-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NOW PLAYING'));
      await tester.pumpAndSettle();

      expect(find.text('17mins left | 33% completed'), findsOneWidget);
      expect(find.text('Chapter 2'), findsOneWidget);
      expect(find.byType(ActionChip), findsNothing);

      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Full book'), findsOneWidget);
      expect(find.text('Speed (1x)'), findsOneWidget);
      expect(find.text('Sleep timer'), findsOneWidget);
      expect(find.text('Auto-next ch.'), findsOneWidget);
      expect(find.text('Mark Done'), findsOneWidget);

      await tester.tap(find.text('Chapters (3)'));
      await tester.pumpAndSettle();

      expect(find.text('1/3 completed'), findsOneWidget);
      expect(find.text('Completed • 10m'), findsOneWidget);
      expect(find.text('03:00 / 10:00 • 30%'), findsOneWidget);
      expect(find.text('10m'), findsOneWidget);
    },
  );

  testWidgets(
    'BookCover renders 1:1 for audiobook cover and 2:3 for print fallback',
    (WidgetTester tester) async {
      const audioBook = Audiobook(
        id: 'aud1',
        filePath: '/Audiobooks/tog.mp3',
        fileName: 'tog.mp3',
        fileSizeBytes: 1000,
        title: 'Throne of Glass',
        coverPath: '/cache/tog.jpg',
        chapterMatch: ChapterBookDetails(
          workId: 'w1',
          title: 'Throne of Glass',
          hasAudiobookCover: true,
        ),
      );
      const printFallbackBook = Audiobook(
        id: 'prt1',
        filePath: '/Audiobooks/heir.mp3',
        fileName: 'heir.mp3',
        fileSizeBytes: 1000,
        title: 'Heir of Fire',
        chapterMatch: ChapterBookDetails(
          workId: 'w2',
          title: 'Heir of Fire',
          coverUrl: 'https://assets.hardcover.app/nonexistent.jpg',
          hasAudiobookCover: false,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ChapterTheme.light(),
          home: const Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BookCover(
                    key: Key('audio-cover'),
                    book: audioBook,
                    size: 180,
                    maxWidth: 180,
                    maxHeight: 240,
                  ),
                  SizedBox(height: 12),
                  BookCover(
                    key: Key('print-cover'),
                    book: printFallbackBook,
                    size: 180,
                    maxWidth: 180,
                    maxHeight: 240,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      final audioSize = tester.getSize(find.byKey(const Key('audio-cover')));
      final printSize = tester.getSize(find.byKey(const Key('print-cover')));

      expect(audioSize.width, closeTo(180, 0.1));
      expect(audioSize.height, closeTo(180, 0.1));
      expect(printSize.width, closeTo(160, 0.1));
      expect(printSize.height, closeTo(240, 0.1));
    },
  );

  testWidgets('CoverThemed applies extracted cover ColorScheme', (
    WidgetTester tester,
  ) async {
    CoverThemed.clearCache();
    final customScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF0B57D0),
      brightness: Brightness.light,
    );

    Color? observedPrimary;
    await tester.pumpWidget(
      MaterialApp(
        theme: ChapterTheme.light(),
        home: CoverThemed(
          coverUrl: 'https://example.com/custom-cover.jpg',
          tinted: true,
          loader: (_, _, brightness) async => customScheme,
          child: Builder(
            builder: (context) {
              observedPrimary = Theme.of(context).colorScheme.primary;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(observedPrimary, customScheme.primary);
    CoverThemed.clearCache();
  });

  testWidgets('PlayerScreen expands cover to fill available space', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final storage = InMemoryStorageService(
      books: const [
        Audiobook(
          id: 'exp1',
          filePath: '/Audiobooks/tog.mp3',
          fileName: 'tog.mp3',
          fileSizeBytes: 5000000,
          title: 'Throne of Glass',
          author: 'Sarah J. Maas',
          duration: Duration(hours: 12),
          position: Duration(hours: 1),
          chapters: [
            AudiobookChapter(start: Duration.zero, title: 'Chapter 1'),
          ],
        ),
      ],
    );
    final scanner = LibraryScannerService(
      isAndroidOverride: () => false,
      defaultFolderResolver: () async => '/Audiobooks',
    );
    final chapterSync = ChapterSyncService(dataSource: FakeChapterDataSource());
    final engine = FakeAudioPlayerEngine();

    await tester.pumpWidget(
      PrologueApp(
        storage: storage,
        scanner: scanner,
        chapterSync: chapterSync,
        engine: engine,
        autoScanOnInit: false,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Throne of Glass'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('book-detail-play-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('NOW PLAYING'));
    await tester.pumpAndSettle();

    final coverSize = tester.getSize(find.byType(BookCover));
    expect(coverSize.width, closeTo(352, 0.1));
    expect(coverSize.height, closeTo(352, 0.1));
  });

  testWidgets('Homepage Continue Listening and MiniPlayerBar use CoverThemed', (
    WidgetTester tester,
  ) async {
    final storage = InMemoryStorageService(
      books: [
        Audiobook(
          id: 'hp1',
          filePath: '/Audiobooks/hp1.mp3',
          fileName: 'hp1.mp3',
          fileSizeBytes: 5000000,
          title: 'Crown of Midnight',
          author: 'Sarah J. Maas',
          duration: const Duration(hours: 10),
          position: const Duration(hours: 2),
          lastPlayedAt: DateTime(2026, 12, 14),
        ),
      ],
    );
    final scanner = LibraryScannerService(
      isAndroidOverride: () => false,
      defaultFolderResolver: () async => '/Audiobooks',
    );
    final chapterSync = ChapterSyncService(dataSource: FakeChapterDataSource());
    final engine = FakeAudioPlayerEngine();

    await tester.pumpWidget(
      PrologueApp(
        storage: storage,
        scanner: scanner,
        chapterSync: chapterSync,
        engine: engine,
        autoScanOnInit: false,
      ),
    );
    await tester.pumpAndSettle();

    // Before playback starts, sticky bottom bar renders Continue Listening with CoverThemed and progress fill.
    expect(
      find.descendant(
        of: find.byType(MiniPlayerBar),
        matching: find.text('CONTINUE LISTENING'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(MiniPlayerBar),
        matching: find.byType(CoverThemed),
      ),
      findsOneWidget,
    );
    final fill = tester.widget<FractionallySizedBox>(
      find.byKey(const Key('bottom-player-progress-fill')),
    );
    expect(fill.widthFactor, closeTo(0.2, 0.01));
    expect(tester.getSize(find.byType(MiniPlayerBar)).height, lessThan(130));

    // Tapping the Play button plays in place on Home without pushing PlayerScreen.
    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayerBar),
        matching: find.byIcon(Icons.play_arrow_rounded),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PlayerScreen), findsNothing);
    expect(engine.isPlaying, isTrue);
    expect(
      find.descendant(
        of: find.byType(MiniPlayerBar),
        matching: find.text('NOW PLAYING'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(MiniPlayerBar),
        matching: find.byType(CoverThemed),
      ),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(MiniPlayerBar)).height, lessThan(130));
  });

  testWidgets(
    'Topbar sort icon exposes Series Order sorting and grid info button uses theme',
    (WidgetTester tester) async {
      final storage = InMemoryStorageService(
        settings: const AppSettings(
          audiobooksFolderPath: '/Audiobooks',
          gridView: true,
        ),
        books: const [
          Audiobook(
            id: 's2',
            filePath: '/Audiobooks/s2.mp3',
            fileName: 's2.mp3',
            fileSizeBytes: 1000,
            title: 'Crown of Midnight',
            chapterMatch: ChapterBookDetails(
              workId: 'w2',
              title: 'Crown of Midnight',
              seriesName: 'Throne of Glass',
              seriesPosition: 2,
            ),
          ),
          Audiobook(
            id: 's1',
            filePath: '/Audiobooks/s1.mp3',
            fileName: 's1.mp3',
            fileSizeBytes: 1000,
            title: 'Throne of Glass',
            chapterMatch: ChapterBookDetails(
              workId: 'w1',
              title: 'Throne of Glass',
              seriesName: 'Throne of Glass',
              seriesPosition: 1,
            ),
          ),
        ],
      );

      final library = PrologueApp(
        storage: storage,
        scanner: LibraryScannerService(
          isAndroidOverride: () => false,
          defaultFolderResolver: () async => '/Audiobooks',
        ),
        chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
        engine: FakeAudioPlayerEngine(),
        autoScanOnInit: false,
        initialTab: 1,
      );

      await tester.pumpWidget(library);
      await tester.pumpAndSettle();

      // Sort icon is in the top AppBar, not inside the filter chip row.
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.sort_rounded),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.sort_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Series Order'), findsOneWidget);

      await tester.tap(find.text('Series Order'));
      await tester.pumpAndSettle();

      final togPos = tester.getTopLeft(find.text('Throne of Glass').first);
      final comPos = tester.getTopLeft(find.text('Crown of Midnight').first);
      expect(togPos.dx, lessThan(comPos.dx));
      expect(find.byIcon(Icons.info_outline_rounded), findsNothing);
      expect(find.byKey(const ValueKey('book-card-play-s1')), findsOneWidget);
      expect(find.byKey(const ValueKey('book-card-play-s2')), findsOneWidget);
    },
  );

  testWidgets(
    'Tapping Continue Listening card opens a single PlayerScreen paused and returns on one Back',
    (WidgetTester tester) async {
      final storage = InMemoryStorageService(
        books: [
          Audiobook(
            id: 'cont1',
            filePath: '/Audiobooks/cont1.mp3',
            fileName: 'cont1.mp3',
            fileSizeBytes: 5000000,
            title: 'Heir of Fire',
            author: 'Sarah J. Maas',
            duration: const Duration(hours: 10),
            position: const Duration(hours: 1),
            lastPlayedAt: DateTime(2026, 12, 14),
          ),
        ],
      );
      final engine = FakeAudioPlayerEngine();

      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: LibraryScannerService(
            isAndroidOverride: () => false,
            defaultFolderResolver: () async => '/Audiobooks',
          ),
          chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
          engine: engine,
          autoScanOnInit: false,
        ),
      );
      await tester.pumpAndSettle();

      // Tap Continue Listening card text (not Play button), then trigger open again while opening.
      final homeContext = tester.element(find.byType(MiniPlayerBar));
      await tester.tap(find.text('CONTINUE LISTENING'));
      await tester.pump();
      await PlayerScreen.open(homeContext);
      await tester.pumpAndSettle();

      // Single PlayerScreen opened, paused at saved position.
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(engine.isPlaying, isFalse);

      // Single back returns directly to Home screen.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    },
  );

  testWidgets(
    'Card play button plays on Home below cover while card tap opens BookDetailScreen',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = FakeAudioPlayerEngine();
      final storage = InMemoryStorageService(
        settings: const AppSettings(
          audiobooksFolderPath: '/Audiobooks',
          gridView: true,
        ),
        books: [
          Audiobook(
            id: 'b1',
            filePath: '/Audiobooks/way_of_kings.m4b',
            fileName: 'way_of_kings.m4b',
            title: 'The Way of Kings',
            author: 'Brandon Sanderson',
            description: 'Roshar epic fantasy audiobook.',
            duration: const Duration(hours: 45),
            fileSizeBytes: 5000,
          ),
        ],
      );

      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: LibraryScannerService(
            isAndroidOverride: () => false,
            defaultFolderResolver: () async => '/Audiobooks',
          ),
          chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
          engine: engine,
          autoScanOnInit: false,
          initialTab: 1,
        ),
      );
      await tester.pumpAndSettle();

      // No (i) icon; Play button sits below the cover at the card's bottom-right.
      expect(find.byIcon(Icons.info_outline_rounded), findsNothing);
      final playBtnFinder = find.byKey(const ValueKey('book-card-play-b1'));
      expect(playBtnFinder, findsOneWidget);
      final coverBottom = tester.getBottomLeft(find.byType(BookCover).first).dy;
      final btnTop = tester.getTopLeft(playBtnFinder).dy;
      expect(btnTop, greaterThanOrEqualTo(coverBottom));

      // Tapping card Play starts playback right on Home without navigating.
      await tester.tap(playBtnFinder);
      await tester.pumpAndSettle();
      expect(engine.isPlaying, isTrue);
      expect(find.byType(BookDetailScreen), findsNothing);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.text('NOW PLAYING'), findsOneWidget);

      // Tapping card Play again pauses right on Home.
      await tester.tap(playBtnFinder);
      await tester.pumpAndSettle();
      expect(engine.isPlaying, isFalse);

      // Tapping the audiobook card opens BookDetailScreen with Play staying on page.
      await tester.tap(find.text('The Way of Kings').first);
      await tester.pumpAndSettle();
      expect(find.byType(BookDetailScreen), findsOneWidget);
      expect(find.text('About'), findsOneWidget);
      expect(find.text('Details'), findsOneWidget);
      expect(find.byType(MiniPlayerBar), findsOneWidget);

      // Not started: no progress bar or percentage, just the length.
      final detailStatusFinder = find.text('Not started · 45h');
      final detailProgressFinder = find.descendant(
        of: find.byType(BookDetailScreen),
        matching: find.byType(LinearProgressIndicator),
      );
      final detailPlayFinder = find.byKey(const Key('book-detail-play-button'));
      expect(detailStatusFinder, findsOneWidget);
      expect(detailProgressFinder, findsNothing);
      expect(detailPlayFinder, findsOneWidget);
      expect(
        tester.getTopLeft(detailPlayFinder).dx,
        greaterThanOrEqualTo(tester.getTopRight(detailStatusFinder).dx),
      );

      await tester.tap(detailPlayFinder);
      await tester.pumpAndSettle();
      expect(engine.isPlaying, isTrue);
      expect(find.byType(BookDetailScreen), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
    },
  );

  testWidgets(
    'Appearance selector switches MaterialApp between System, Light, and Dark modes',
    (WidgetTester tester) async {
      final storage = InMemoryStorageService();
      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: LibraryScannerService(
            isAndroidOverride: () => false,
            defaultFolderResolver: () async => '/Audiobooks',
          ),
          chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
          engine: FakeAudioPlayerEngine(),
          autoScanOnInit: false,
        ),
      );
      await tester.pumpAndSettle();

      MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app().themeMode, ThemeMode.system);

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();

      expect(find.text('Appearance'), findsOneWidget);
      expect(find.byKey(const Key('settings-theme-segmented')), findsOneWidget);

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.dark);
      expect(
        Theme.of(tester.element(find.text('Appearance'))).brightness,
        Brightness.dark,
      );

      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.light);
      expect(
        Theme.of(tester.element(find.text('Appearance'))).brightness,
        Brightness.light,
      );

      await tester.tap(find.text('System'));
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.system);
    },
  );

  testWidgets(
    'Grid tile top-right 3-dot menu marks books finished or not started',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = FakeAudioPlayerEngine();
      final storage = InMemoryStorageService(
        settings: const AppSettings(
          audiobooksFolderPath: '/Audiobooks',
          gridView: true,
        ),
        books: [
          Audiobook(
            id: 'm1',
            filePath: '/Audiobooks/mistborn.m4b',
            fileName: 'mistborn.m4b',
            title: 'Mistborn',
            author: 'Brandon Sanderson',
            duration: const Duration(hours: 20),
            position: const Duration(hours: 5),
            lastPlayedAt: DateTime(2026, 12, 10),
            fileSizeBytes: 2048,
          ),
        ],
      );

      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: LibraryScannerService(
            isAndroidOverride: () => false,
            defaultFolderResolver: () async => '/Audiobooks',
          ),
          chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
          engine: engine,
          autoScanOnInit: false,
          initialTab: 1,
        ),
      );
      await tester.pumpAndSettle();

      // Start playback first so we also verify active-player synchronization.
      await tester.tap(find.byKey(const ValueKey('book-card-play-m1')));
      await tester.pumpAndSettle();
      expect(engine.isPlaying, isTrue);

      final menuFinder = find.byKey(const ValueKey('book-card-menu-m1'));
      expect(menuFinder, findsOneWidget);
      final coverRect = tester.getRect(find.byType(BookCover).first);
      final menuRect = tester.getRect(menuFinder);
      expect(menuRect.top, lessThan(coverRect.center.dy));
      expect(menuRect.right, greaterThan(coverRect.center.dx));

      await tester.tap(menuFinder);
      await tester.pumpAndSettle();
      expect(find.text('Mark as finished'), findsOneWidget);
      expect(find.text('Mark as not started'), findsOneWidget);

      await tester.tap(find.text('Mark as finished'));
      await tester.pumpAndSettle();
      final finished = (await storage.loadAudiobooks()).single;
      expect(finished.isCompleted, isTrue);
      expect(finished.position, const Duration(hours: 20));
      expect(engine.isPlaying, isFalse);

      await tester.tap(menuFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark as not started'));
      await tester.pumpAndSettle();
      final reset = (await storage.loadAudiobooks()).single;
      expect(reset.isCompleted, isFalse);
      expect(reset.position, Duration.zero);
      expect(reset.lastPlayedAt, isNull);
    },
  );

  testWidgets(
    'List view tile hides cloud icon and places 3-dot menu top-right above bottom-right play',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = FakeAudioPlayerEngine();
      final storage = InMemoryStorageService(
        settings: const AppSettings(
          audiobooksFolderPath: '/Audiobooks',
          gridView: false,
        ),
        books: [
          Audiobook(
            id: 'l1',
            filePath: '/Audiobooks/elantris.m4b',
            fileName: 'elantris.m4b',
            title: 'Elantris',
            author: 'Brandon Sanderson',
            duration: const Duration(hours: 28),
            position: const Duration(hours: 4),
            fileSizeBytes: 2048,
            chapterMatch: ChapterBookDetails(
              workId: 'w_elantris',
              title: 'Elantris',
              authors: ['Brandon Sanderson'],
              seriesName: 'Throne of Glass',
              seriesPosition: 5,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: LibraryScannerService(
            isAndroidOverride: () => false,
            defaultFolderResolver: () async => '/Audiobooks',
          ),
          chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
          engine: engine,
          autoScanOnInit: false,
          initialTab: 1,
        ),
      );
      await tester.pumpAndSettle();

      // Cloud icon removed in list view; series text uses primary/accent scheme.
      expect(find.byIcon(Icons.cloud_done_rounded), findsNothing);
      final seriesWidget = tester.widget<Text>(find.text('Throne of Glass #5'));
      expect(
        seriesWidget.style?.color,
        Theme.of(tester.element(find.text('Throne of Glass #5')))
            .colorScheme
            .primary,
      );

      final menuFinder = find.byKey(const ValueKey('book-card-menu-l1'));
      final playFinder = find.byKey(const ValueKey('book-card-play-l1'));
      final coverRect = tester.getRect(find.byType(BookCover).first);
      final menuRect = tester.getRect(menuFinder);
      final playRect = tester.getRect(playFinder);

      expect(menuRect.right, greaterThan(coverRect.right));
      expect(playRect.right, greaterThan(coverRect.right));
      expect(menuRect.bottom, lessThanOrEqualTo(playRect.top));

      await tester.tap(playFinder);
      await tester.pumpAndSettle();
      expect(engine.isPlaying, isTrue);
      expect(find.byIcon(Icons.graphic_eq_rounded), findsNothing);

      await tester.tap(menuFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark as finished'));
      await tester.pumpAndSettle();
      expect((await storage.loadAudiobooks()).single.isCompleted, isTrue);
    },
  );

  testWidgets(
    'BookDetailScreen About and Chapters tabs switch views and play selected chapter in place',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = FakeAudioPlayerEngine();
      final storage = InMemoryStorageService(
        books: [
          Audiobook(
            id: 'tab_book',
            filePath: '/Audiobooks/crown.m4b',
            fileName: 'crown.m4b',
            title: 'Crown of Midnight',
            author: 'Sarah J. Maas',
            description: 'Celaena continues her deadly service.',
            duration: const Duration(minutes: 30),
            position: const Duration(minutes: 13),
            completedChapters: const [0],
            fileSizeBytes: 3000,
            chapters: const [
              AudiobookChapter(start: Duration.zero, title: 'Chapter 1'),
              AudiobookChapter(
                start: Duration(minutes: 10),
                title: 'Chapter 2',
              ),
              AudiobookChapter(
                start: Duration(minutes: 20),
                title: 'Chapter 3',
              ),
            ],
          ),
          Audiobook(
            id: 'empty_ch',
            filePath: '/Audiobooks/short.mp3',
            fileName: 'short.mp3',
            title: 'Short Story',
            author: 'Author Name',
            duration: const Duration(minutes: 15),
            fileSizeBytes: 1000,
          ),
        ],
      );

      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: LibraryScannerService(
            isAndroidOverride: () => false,
            defaultFolderResolver: () async => '/Audiobooks',
          ),
          chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
          engine: engine,
          autoScanOnInit: false,
          initialTab: 1,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Crown of Midnight'));
      await tester.pumpAndSettle();

      // About tab active by default with Details & Chapter Link inside.
      expect(find.byKey(const Key('book-detail-tab-about')), findsOneWidget);
      expect(find.byKey(const Key('book-detail-tab-chapters')), findsOneWidget);
      expect(
        find.text('Celaena continues her deadly service.'),
        findsOneWidget,
      );
      expect(find.text('Details'), findsOneWidget);

      // Switch to Chapters tab and verify progress + tap-to-play in place.
      await tester.tap(find.byKey(const Key('book-detail-tab-chapters')));
      await tester.pumpAndSettle();
      expect(find.text('1/3 completed'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('10m'), findsNWidgets(3));
      expect(find.text('03:00 / 10:00 • 30%'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('book-detail-chapter-2')));
      await tester.pumpAndSettle();
      expect(engine.isPlaying, isTrue);
      expect(engine.currentPosition, const Duration(minutes: 20));
      expect(find.byType(BookDetailScreen), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.text('NOW PLAYING'), findsOneWidget);

      // Check empty chapters state on Short Story.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Short Story'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('book-detail-tab-chapters')));
      await tester.pumpAndSettle();
      expect(find.text('No chapters available'), findsOneWidget);
    },
  );

  testWidgets('An empty shelf offers Chapter first, not a folder scan', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      PrologueApp(
        storage: InMemoryStorageService(books: const []),
        scanner: LibraryScannerService(
          isAndroidOverride: () => false,
          defaultFolderResolver: () async => '/Audiobooks',
        ),
        chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
        engine: FakeAudioPlayerEngine(),
        autoScanOnInit: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('empty-connect-chapter')), findsOneWidget);
    expect(find.text('Connect Chapter'), findsOneWidget);
    expect(find.byIcon(Icons.folder_open_rounded), findsNothing);
    expect(find.text('Scan Audiobooks'), findsNothing);
    expect(find.text('Choose Folder'), findsNothing);

    await tester.tap(find.text('Connect Chapter'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);

    // Settings: only the Chapter account, no mode picker or folder section.
    expect(find.text('CHAPTER ACCOUNT'), findsOneWidget);
    expect(find.byKey(const Key('settings-chapter-google')), findsOneWidget);
    for (final gone in ['Off', 'Emulator', 'Cloud', 'LOCAL LIBRARY']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    await tester.scrollUntilVisible(
      find.text('PLAYBACK CONTROLS'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Audiobooks Folder'), findsNothing);
    expect(find.text('Scan Now'), findsNothing);
  });

  testWidgets('A Drive book shows it streams and offers a download', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final storage = InMemoryStorageService(
      books: [
        const Audiobook(
          id: 'drive_x',
          filePath: '',
          fileName: 'Streamed',
          fileSizeBytes: 0,
          title: 'Dune',
          driveFileId: '1AbCdEfGhIjKlMnOpQrStUvWxYz012345',
          chapterMatchManual: true,
          chapterMatch: ChapterBookDetails(
            workId: 'w_dune',
            title: 'Dune',
            authors: ['Frank Herbert'],
            audioDurationSec: 3600,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      PrologueApp(
        storage: storage,
        scanner: LibraryScannerService(
          isAndroidOverride: () => false,
          defaultFolderResolver: () async => '/Audiobooks',
        ),
        chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
        engine: FakeAudioPlayerEngine(),
        autoScanOnInit: false,
        initialTab: 1,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dune'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const Key('drive-download')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Streamed'), findsWidgets);
    expect(find.textContaining('Google'), findsNothing);
    expect(find.textContaining('Drive'), findsNothing);
    expect(find.text('Folder Path'), findsNothing);
    // Its Chapter link is set in the admin site, not here.
    expect(find.text('Unlink'), findsNothing);
  });

  testWidgets(
    'BookDetailScreen Chapters menu (including Mark this and previous), In this series tab, and MiniPlayerBar swipe work cleanly',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = FakeAudioPlayerEngine();
      final storage = InMemoryStorageService(
        books: [
          Audiobook(
            id: 'tog1',
            filePath: '/Audiobooks/tog1.m4b',
            fileName: 'tog1.m4b',
            title: 'Throne of Glass',
            author: 'Sarah J. Maas',
            duration: const Duration(minutes: 40),
            position: const Duration(minutes: 32),
            lastPlayedAt: DateTime(2026, 12, 15),
            fileSizeBytes: 3000,
            chapterMatch: const ChapterBookDetails(
              workId: 'w1',
              title: 'Throne of Glass',
              authors: ['Sarah J. Maas'],
              seriesName: 'Throne of Glass',
              seriesPosition: 1,
            ),
            chapters: const [
              AudiobookChapter(start: Duration.zero, title: 'Ch 1'),
              AudiobookChapter(start: Duration(minutes: 10), title: 'Ch 2'),
              AudiobookChapter(start: Duration(minutes: 20), title: 'Ch 3'),
              AudiobookChapter(start: Duration(minutes: 30), title: 'Ch 4'),
            ],
          ),
          Audiobook(
            id: 'tog3',
            filePath: '/Audiobooks/tog3.m4b',
            fileName: 'tog3.m4b',
            title: 'Heir of Fire',
            author: 'Sarah J. Maas',
            duration: const Duration(minutes: 30),
            fileSizeBytes: 3000,
            chapterMatch: const ChapterBookDetails(
              workId: 'w3',
              title: 'Heir of Fire',
              authors: ['Sarah J. Maas'],
              seriesName: 'Throne of Glass',
              seriesPosition: 3,
            ),
          ),
        ],
        chapterBooks: const [
          ChapterBookDetails(
            workId: 'w2',
            title: 'Crown of Midnight',
            authors: ['Sarah J. Maas'],
            seriesName: 'Throne of Glass',
            seriesPosition: 2,
          ),
        ],
      );

      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: LibraryScannerService(
            isAndroidOverride: () => false,
            defaultFolderResolver: () async => '/Audiobooks',
          ),
          chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
          engine: engine,
          autoScanOnInit: false,
        ),
      );
      await tester.pumpAndSettle();

      // Home MiniPlayerBar exposes Forward button & swipe left-to-right / right-to-left switches chapters.
      final miniBar = find.byType(MiniPlayerBar);
      expect(miniBar, findsOneWidget);
      await tester.tap(find.byKey(const Key('bottom-player-play-pause')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bottom-player-forward')), findsOneWidget);

      // Pause first so swipe animation completes without periodic timers, then swipe to Ch 3.
      await tester.tap(find.byKey(const Key('bottom-player-play-pause')));
      await tester.pumpAndSettle();
      // First left-to-right swipe >4s into Ch 4 restarts Ch 4 (30m); second goes to Ch 3 (20m).
      await tester.drag(miniBar, const Offset(140, 0));
      await tester.pumpAndSettle();
      expect(engine.currentPosition, const Duration(minutes: 30));
      await tester.drag(miniBar, const Offset(140, 0));
      await tester.pumpAndSettle();
      expect(engine.currentPosition, const Duration(minutes: 20));

      // Open Throne of Glass -> Chapters tab & test 3-dot Mark this and previous as finished.
      await tester.tap(find.text('Throne of Glass').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('book-detail-tab-chapters')));
      await tester.pumpAndSettle();

      // Chapter 1 (idx 0) should not display Mark this and previous as finished.
      await tester.tap(
        find.byKey(const ValueKey('book-detail-chapter-menu-0')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mark this and previous as finished'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Chapter 2 (idx 1) displays Mark this and previous as finished and marks [0, 1] completed.
      await tester.tap(
        find.byKey(const ValueKey('book-detail-chapter-menu-1')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mark this and previous as finished'), findsOneWidget);
      await tester.tap(find.text('Mark this and previous as finished'));
      await tester.pumpAndSettle();
      expect(find.text('2/4 completed'), findsOneWidget);
      expect((await storage.loadAudiobooks()).first.completedChapters, [0, 1]);

      // In this series tab mirrors Chapter's SeriesScreen: header, progress card, then Reading order.
      await tester.tap(find.byKey(const Key('book-detail-tab-series')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('series-progress')),
        220,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('series-progress')), findsOneWidget);
      expect(find.text('Your progress'), findsOneWidget);
      expect(find.text('0 of 3 finished'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Crown of Midnight'),
        220,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Reading order'), findsOneWidget);
      expect(find.text('Crown of Midnight'), findsOneWidget);
      expect(find.text('Not in Audiobooks'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Heir of Fire'),
        220,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Heir of Fire'), findsOneWidget);
      await tester.tap(find.text('Heir of Fire'));
      await tester.pumpAndSettle();
      expect(find.text('Not started · 30m'), findsOneWidget);
    },
  );

  testWidgets(
    'MainShell navigates across Home, Library capsule tabs, Search, and Settings',
    (WidgetTester tester) async {
      final storage = InMemoryStorageService(
        books: [
          Audiobook(
            id: 'h1',
            filePath: '/Audiobooks/carl1.m4b',
            fileName: 'carl1.m4b',
            title: 'Dungeon Crawler Carl',
            author: 'Matt Dinniman',
            duration: const Duration(hours: 13),
            position: const Duration(hours: 2),
            lastPlayedAt: DateTime(2026, 12, 16),
            fileSizeBytes: 5000,
          ),
          Audiobook(
            id: 'h2',
            filePath: '/Audiobooks/dune.m4b',
            fileName: 'dune.m4b',
            title: 'Dune',
            author: 'Frank Herbert',
            duration: const Duration(hours: 20),
            fileSizeBytes: 5000,
          ),
        ],
      );

      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: LibraryScannerService(
            isAndroidOverride: () => false,
            defaultFolderResolver: () async => '/Audiobooks',
          ),
          chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
          engine: FakeAudioPlayerEngine(),
          autoScanOnInit: false,
        ),
      );
      await tester.pumpAndSettle();

      // Starts on Home with Continue listening hero card and shelf summary.
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('Continue listening'), findsOneWidget);
      final listenBtn = find.widgetWithText(FilledButton, 'Listen');
      final detailsBtn = find.widgetWithText(OutlinedButton, 'Details');
      expect(listenBtn, findsOneWidget);
      expect(detailsBtn, findsOneWidget);
      final listenRect = tester.getRect(listenBtn);
      final detailsRect = tester.getRect(detailsBtn);
      expect(listenRect.center.dy, closeTo(detailsRect.center.dy, 1.0));
      expect(listenRect.right, lessThanOrEqualTo(detailsRect.left));
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -350),
      );
      await tester.pumpAndSettle();
      expect(find.text('Your audio shelf'), findsOneWidget);
      expect(find.text('In library'), findsOneWidget);

      // Switch to Library tab via bottom navigation.
      await tester.tap(find.text('Library').last);
      await tester.pumpAndSettle();
      expect(find.text('All (2)'), findsOneWidget);
      expect(find.text('Listening (1)'), findsOneWidget);
      expect(find.text('Not started yet (1)'), findsOneWidget);
      expect(find.text('Completed (0)'), findsOneWidget);

      // Open Search from app bar icon (no bottom Search tab).
      expect(
        find.descendant(
          of: find.byType(ChapterNavBar),
          matching: find.text('Search'),
        ),
        findsNothing,
      );
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Dinniman');
      await tester.pumpAndSettle();
      expect(find.text('Dungeon Crawler Carl'), findsWidgets);
      expect(find.text('Dune'), findsNothing);
    },
  );

  testWidgets(
    'In this series folds split audiobooks and books published in parts into one entry',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const series = 'Test Saga';
      final engine = FakeAudioPlayerEngine();
      final storage = InMemoryStorageService(
        books: [
          // One book in two files: only Part 1 is matched to Chapter.
          Audiobook(
            id: 'b13p1',
            filePath: '/Audiobooks/b13-1.m4b',
            fileName: 'b13-1.m4b',
            title: 'Binding 13 Part 1',
            author: 'Chloe Walsh',
            duration: const Duration(hours: 10),
            position: const Duration(hours: 6),
            completedChapters: const [0],
            lastPlayedAt: DateTime(2026, 12, 17),
            fileSizeBytes: 3000,
            chapters: const [
              AudiobookChapter(start: Duration.zero, title: 'Johnny 1'),
              AudiobookChapter(start: Duration(hours: 5), title: 'Shannon 2'),
            ],
            chapterMatch: const ChapterBookDetails(
              workId: 'b13',
              title: 'Binding 13',
              authors: ['Chloe Walsh'],
              seriesName: series,
              seriesPosition: 1,
            ),
          ),
          Audiobook(
            id: 'b13p2',
            filePath: '/Audiobooks/b13-2.m4b',
            fileName: 'b13-2.m4b',
            title: 'Binding 13 Part 2',
            author: 'Chloe Walsh',
            album: series,
            duration: const Duration(hours: 8),
            fileSizeBytes: 3000,
            chapters: const [
              AudiobookChapter(start: Duration.zero, title: 'Johnny 30'),
              AudiobookChapter(start: Duration(hours: 4), title: 'Shannon 31'),
            ],
          ),
          // One audiobook of a book Chapter also lists as two parts.
          Audiobook(
            id: 'sos',
            filePath: '/Audiobooks/sos.m4b',
            fileName: 'sos.m4b',
            title: 'A Storm of Swords',
            author: 'George R. R. Martin',
            duration: const Duration(hours: 47),
            fileSizeBytes: 3000,
            chapterMatch: const ChapterBookDetails(
              workId: 'sos',
              title: 'A Storm of Swords',
              authors: ['George R. R. Martin'],
              seriesName: series,
              seriesPosition: 3,
            ),
          ),
        ],
        chapterBooks: const [
          ChapterBookDetails(
            workId: 'sos-1',
            title: 'Steel and Snow',
            authors: ['George R. R. Martin'],
            seriesName: series,
            seriesPosition: 3,
            partOfId: 'sos',
            partNumber: 1,
            partOfTitle: 'A Storm of Swords',
          ),
          ChapterBookDetails(
            workId: 'sos-2',
            title: 'Blood and Gold',
            authors: ['George R. R. Martin'],
            seriesName: series,
            seriesPosition: 3,
            partOfId: 'sos',
            partNumber: 2,
            partOfTitle: 'A Storm of Swords',
          ),
        ],
      );

      await tester.pumpWidget(
        PrologueApp(
          storage: storage,
          scanner: LibraryScannerService(
            isAndroidOverride: () => false,
            defaultFolderResolver: () async => '/Audiobooks',
          ),
          chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
          engine: engine,
          autoScanOnInit: false,
        ),
      );
      await tester.pumpAndSettle();

      // The mini player fills by the whole book: half of the 10h Part One
      // out of 18h in all.
      final fill = tester.widget<FractionallySizedBox>(
        find.byKey(const Key('bottom-player-progress-fill')),
      );
      expect(fill.widthFactor, closeTo(5 / 18, 1e-6));
      expect(
        find.descendant(
          of: find.byType(MiniPlayerBar),
          matching: find.textContaining('13h left'),
        ),
        findsOneWidget,
      );

      unawaited(
        BookDetailScreen.open(
          tester.element(find.byType(MainShell)),
          bookId: 'b13p1',
        ),
      );
      await tester.pumpAndSettle();
      // Started: the bar and percentage show, for the whole book.
      final headerBar = find.descendant(
        of: find.byType(BookDetailScreen),
        matching: find.byType(LinearProgressIndicator),
      );
      expect(headerBar, findsOneWidget);
      expect(
        tester.widget<LinearProgressIndicator>(headerBar).value,
        closeTo(5 / 18, 1e-6),
      );
      expect(find.text('28% completed · 13h left'), findsOneWidget);

      await tester.tap(find.byKey(const Key('book-detail-tab-series')));
      await tester.pumpAndSettle();
      final list = find.byType(Scrollable).last;

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('series-progress')),
        220,
        scrollable: list,
      );
      expect(find.text('0 of 2 finished'), findsOneWidget);
      expect(find.text('Continue with A Storm of Swords'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('2 audiobook parts'),
        220,
        scrollable: list,
      );
      expect(find.text('2 books'), findsWidgets);
      expect(find.text('Binding 13 Part 2'), findsNothing);
      expect(find.text('This audiobook'), findsOneWidget);
      expect(find.text('28% listened'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Published in 2 parts'),
        220,
        scrollable: list,
      );
      expect(find.text('Book 3'), findsOneWidget);
      expect(find.text('Steel and Snow'), findsNothing);
      expect(find.text('Blood and Gold'), findsNothing);

      // About says which part this file is.
      await tester.tap(find.byKey(const Key('book-detail-tab-about')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining('Part 1 of 2'),
        220,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.textContaining('Part 1 of 2'), findsOneWidget);

      // Chapters lists both parts with their chapters; a Part 2 chapter
      // plays the Part 2 file.
      await tester.tap(find.byKey(const Key('book-detail-tab-chapters')));
      await tester.pumpAndSettle();
      expect(find.text('2 audiobook parts'), findsOneWidget);
      expect(find.byKey(const ValueKey('book-detail-part-1')), findsOneWidget);
      expect(find.text('Johnny 1'), findsOneWidget);
      // Only this file's part is open at first; tapping a part's heading
      // shows or hides its chapters.
      expect(find.text('Johnny 30'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('book-detail-part-1')));
      await tester.pumpAndSettle();
      expect(find.text('Johnny 1'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('book-detail-part-2')));
      await tester.pumpAndSettle();
      expect(find.text('Johnny 30'), findsOneWidget);
      final part2Chapter = find.byKey(
        const ValueKey('book-detail-chapter-b13p2-1'),
      );
      await tester.scrollUntilVisible(
        part2Chapter,
        220,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.byKey(const ValueKey('book-detail-part-2')), findsOneWidget);
      expect(find.text('Shannon 31'), findsOneWidget);
      await tester.tap(part2Chapter);
      await tester.pumpAndSettle();
      final player = Provider.of<PlayerController>(
        tester.element(find.byType(BookDetailScreen)),
        listen: false,
      );
      expect(player.currentBookId, 'b13p2');
      expect(engine.currentPosition, const Duration(hours: 4));
    },
  );
}
