import 'dart:async';
import 'dart:io';

import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/audio_player_service.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/library_scanner_service.dart';
import 'package:prologue/services/prologue_bridge_service.dart';
import 'package:prologue/services/storage_service.dart';
import 'package:prologue/state/library_controller.dart';
import 'package:prologue/state/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAudioPlayerEngine implements AudiobookPlayerEngine {
  final _posController = StreamController<Duration>.broadcast();
  final _durController = StreamController<Duration?>.broadcast();
  final _playingController = StreamController<bool>.broadcast();
  final _completedController = StreamController<bool>.broadcast();
  final _speedController = StreamController<double>.broadcast();

  Duration _pos = Duration.zero;
  Duration? _dur = const Duration(minutes: 60);
  bool _playing = false;
  double _speed = 1.0;

  @override
  Stream<Duration> get positionStream => _posController.stream;
  @override
  Stream<Duration?> get durationStream => _durController.stream;
  @override
  Stream<bool> get playingStream => _playingController.stream;
  @override
  Stream<bool> get completedStream => _completedController.stream;
  @override
  Stream<double> get speedStream => _speedController.stream;

  @override
  Duration get currentPosition => _pos;
  @override
  Duration? get currentDuration => _dur;
  @override
  bool get isPlaying => _playing;
  @override
  double get currentSpeed => _speed;

  String? lastNotifiedChapterTitle;
  int lastNotifiedChapterIndex = -1;
  bool lastNotifiedChapterModeActive = false;
  Duration lastNotifiedChapterStart = Duration.zero;
  Duration lastNotifiedChapterEnd = Duration.zero;
  Future<dynamic> Function(String name, Map<String, dynamic>? extras)?
  bridgeCommandHandler;

  @override
  void configureNotificationCallbacks({
    Future<void> Function()? onRewind,
    Future<void> Function()? onFastForward,
    Future<void> Function()? onSkipToPrevious,
    Future<void> Function()? onSkipToNext,
    Future<void> Function(Duration target)? onSeekAbsolute,
  }) {}

  @override
  void configureBridgeCallbacks({
    Future<void> Function(String mediaId, Map<String, dynamic>? extras)?
    onPlayFromMediaId,
    Future<dynamic> Function(String name, Map<String, dynamic>? extras)?
    onBridgeCommand,
  }) {
    bridgeCommandHandler = onBridgeCommand;
  }

  @override
  void updateNotificationState({
    Audiobook? book,
    String? chapterTitle,
    int chapterIndex = -1,
    int chapterCount = 0,
    bool hasChapters = false,
    bool chapterModeActive = false,
    Duration chapterStart = Duration.zero,
    Duration chapterEnd = Duration.zero,
    int skipBackSeconds = 15,
    int skipForwardSeconds = 30,
  }) {
    lastNotifiedChapterTitle = chapterTitle;
    lastNotifiedChapterIndex = chapterIndex;
    lastNotifiedChapterModeActive = chapterModeActive;
    lastNotifiedChapterStart = chapterStart;
    lastNotifiedChapterEnd = chapterEnd;
  }

  @override
  Future<void> init() async {}

  @override
  Future<void> load(
    Audiobook book, {
    Duration initialPosition = Duration.zero,
  }) async {
    _pos = initialPosition;
    _dur = book.duration ?? const Duration(minutes: 60);
    _speed = book.playbackSpeed;
    _durController.add(_dur);
    _posController.add(_pos);
    _speedController.add(_speed);
  }

  @override
  Future<void> play() async {
    _playing = true;
    _playingController.add(true);
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _playingController.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    _pos = position;
    _posController.add(_pos);
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed;
    _speedController.add(_speed);
  }

  void emitPosition(Duration position) {
    _pos = position;
    _posController.add(position);
  }

  void emitCompletion() {
    _playing = false;
    _playingController.add(false);
    _completedController.add(true);
  }

  @override
  Future<void> dispose() async {
    await _posController.close();
    await _durController.close();
    await _playingController.close();
    await _completedController.close();
    await _speedController.close();
  }
}

class FakeChapterDataSource implements ChapterDataSource {
  List<ChapterBookDetails> books = const [];

  @override
  String? get lastSyncWarning => null;

  @override
  Future<ChapterSessionInfo?> currentSession(AppSettings settings) async =>
      const ChapterSessionInfo(uid: 'u1', email: 'reader@chapter.test');

  @override
  Future<List<ChapterBookDetails>> fetchUserBooks(AppSettings settings) async =>
      books;

  @override
  Future<ChapterSessionInfo> signInEmulatorTestAccount(
    AppSettings settings,
  ) async => const ChapterSessionInfo(uid: 'u1', email: 'reader@chapter.test');

  @override
  Future<ChapterSessionInfo> signInWithGoogle(AppSettings settings) async =>
      const ChapterSessionInfo(uid: 'u1', email: 'reader@chapter.test');

  @override
  Future<void> signOut(AppSettings settings) async {}

  final List<({String bookId, int activeSec, Duration endPos, bool completed})>
  recordedSessions = [];

  /// What the next writes answer.
  ListeningWriteResult nextResult = ListeningWriteResult.written;
  final List<ListeningSession> written = [];

  @override
  Future<ListeningWriteResult> writeListeningSession(
    AppSettings settings,
    ListeningSession session,
  ) async {
    if (nextResult != ListeningWriteResult.written) return nextResult;
    written.add(session);
    recordedSessions.add((
      bookId: session.bookId,
      activeSec: session.activeDurationSec,
      endPos: Duration(seconds: session.endPositionSec),
      completed: session.isCompleted,
    ));
    return nextResult;
  }
}

void main() {
  test(
    'LocalStorageService persists and restores books and settings',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_store_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final storage = LocalStorageService(baseDirProvider: () async => tempDir);

      const book = Audiobook(
        id: 'id1',
        filePath: '/Audiobooks/dune.m4b',
        fileName: 'dune.m4b',
        fileSizeBytes: 12345,
        title: 'Dune',
        author: 'Frank Herbert',
        position: Duration(minutes: 15),
        playbackSpeed: 1.25,
      );

      await storage.saveAudiobooks([book]);
      await storage.saveSettings(
        const AppSettings(
          audiobooksFolderPath: '/Audiobooks',
          includeSubfolders: true,
          chapterMode: ChapterConnectionMode.devEmulator,
        ),
      );

      final loadedBooks = await storage.loadAudiobooks();
      final loadedSettings = await storage.loadSettings();

      expect(loadedBooks.length, 1);
      expect(loadedBooks.first.title, 'Dune');
      expect(loadedBooks.first.position, const Duration(minutes: 15));
      expect(loadedBooks.first.playbackSpeed, 1.25);
      expect(loadedSettings.includeSubfolders, isTrue);
      expect(loadedSettings.chapterMode, ChapterConnectionMode.devEmulator);
    },
  );

  test('Finishing one part of a split book plays the next part', () async {
    final tempDir = await Directory.systemTemp.createTemp('ab_parts_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    Audiobook part(String id, String word, int n) {
      final file = File('${tempDir.path}/b13-$n.m4b')..writeAsBytesSync([1]);
      return Audiobook(
        id: id,
        filePath: file.path,
        fileName: 'Binding 13- Part $n (Boys of Tommen #1).m4b',
        fileSizeBytes: 1,
        title: 'Binding 13: Part $word: Boys of Tommen, Book 1',
        author: 'Chloe Walsh',
        duration: const Duration(hours: 10),
      );
    }

    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    await storage.saveAudiobooks([part('p2', 'Two', 2), part('p1', 'One', 1)]);
    final library = LibraryController(
      storage: storage,
      scanner: LibraryScannerService(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => tempDir.path,
      ),
      chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
    );
    await library.init(autoScan: false);
    expect(library.listBooks.length, 1);

    final engine = FakeAudioPlayerEngine();
    final player = PlayerController(engine: engine, library: library);
    addTearDown(player.dispose);

    await player.openAndPlay(library.findById('p1')!);
    // Sleep at end of book waits for the last part.
    player.setSleepAtEndOfBook(true);
    engine.emitCompletion();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(library.findById('p1')!.isCompleted, isTrue);
    expect(player.currentBookId, 'p2');
    expect(player.isPlaying, isTrue);
    expect(player.sleepAtEndOfBook, isTrue);
    expect(library.progressOf(library.findById('p2')!).fraction, 0.5);

    engine.emitCompletion();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(player.currentBookId, 'p2');
    expect(player.sleepAtEndOfBook, isFalse);
    expect(library.progressOf(library.findById('p1')!).isCompleted, isTrue);
  });

  test('PlayerController handles playback, skipping, speed, bookmarks, and completion', () async {
    final tempDir = await Directory.systemTemp.createTemp('ab_player_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    final audioFile = File('${tempDir.path}/hobbit.mp3');
    await audioFile.writeAsBytes([1, 2, 3]);

    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    await storage.saveAudiobooks([
      Audiobook(
        id: 'hobbit',
        filePath: audioFile.path,
        fileName: 'hobbit.mp3',
        fileSizeBytes: 3,
        title: 'The Hobbit',
        author: 'J.R.R. Tolkien',
        duration: const Duration(minutes: 30),
        position: const Duration(minutes: 5),
      ),
    ]);

    final scanner = LibraryScannerService(
      isAndroidOverride: () => false,
      defaultFolderResolver: () async => tempDir.path,
    );
    final chapterSync = ChapterSyncService(dataSource: FakeChapterDataSource());
    final library = LibraryController(
      storage: storage,
      scanner: scanner,
      chapterSync: chapterSync,
    );
    await library.init(autoScan: false);

    final engine = FakeAudioPlayerEngine();
    final player = PlayerController(engine: engine, library: library);
    addTearDown(player.dispose);

    await player.openAndPlay(library.allBooks.first);
    await Future<void>.delayed(Duration.zero);

    expect(player.isPlaying, isTrue);
    expect(player.position, const Duration(minutes: 5));

    await player.skipForward(30);
    expect(player.position, const Duration(minutes: 5, seconds: 30));

    await player.skipBackward(15);
    expect(player.position, const Duration(minutes: 5, seconds: 15));

    await player.setSpeed(1.5);
    expect(player.speed, 1.5);
    expect(library.findById('hobbit')?.playbackSpeed, 1.5);

    await player.addBookmarkAtCurrentPosition('Riddles in the dark');
    expect(library.findById('hobbit')?.bookmarks.length, 1);
    expect(
      library.findById('hobbit')?.bookmarks.first.note,
      'Riddles in the dark',
    );

    player.setSleepAtEndOfBook(true);
    expect(player.sleepAtEndOfBook, isTrue);

    engine.emitCompletion();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(library.findById('hobbit')?.isCompleted, isTrue);
    expect(player.sleepAtEndOfBook, isFalse);
  });

  test('PlayerController plays chapter-by-chapter and stops at chapter boundary when enabled', () async {
    final tempDir = await Directory.systemTemp.createTemp('ab_chapter_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    final audioFile = File('${tempDir.path}/crown.mp3');
    await audioFile.writeAsBytes([1, 2, 3]);

    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    await storage.saveAudiobooks([
      Audiobook(
        id: 'crown',
        filePath: audioFile.path,
        fileName: 'crown.mp3',
        fileSizeBytes: 3,
        title: 'Crown of Midnight',
        author: 'Sarah J. Maas',
        duration: const Duration(minutes: 30),
        chapters: const [
          AudiobookChapter(start: Duration.zero, title: 'Chapter 1'),
          AudiobookChapter(start: Duration(minutes: 10), title: 'Chapter 2'),
          AudiobookChapter(start: Duration(minutes: 20), title: 'Chapter 3'),
        ],
      ),
    ]);

    final scanner = LibraryScannerService(
      isAndroidOverride: () => false,
      defaultFolderResolver: () async => tempDir.path,
    );
    final chapterSync = ChapterSyncService(dataSource: FakeChapterDataSource());
    final library = LibraryController(
      storage: storage,
      scanner: scanner,
      chapterSync: chapterSync,
    );
    await library.init(autoScan: false);

    final engine = FakeAudioPlayerEngine();
    final player = PlayerController(engine: engine, library: library);
    addTearDown(player.dispose);

    await player.openAndPlay(library.allBooks.first);
    await Future<void>.delayed(Duration.zero);

    expect(player.hasChapters, isTrue);
    expect(player.chapterViewEnabled, isTrue);
    expect(player.currentChapterIndex, 0);
    expect(player.currentChapter?.title, 'Chapter 1');
    expect(player.chapterDuration, const Duration(minutes: 10));

    // Seek relative to Chapter 1
    await player.seekWithinChapter(const Duration(minutes: 3));
    expect(player.position, const Duration(minutes: 3));
    expect(player.chapterPosition, const Duration(minutes: 3));

    // Next chapter jumps to Chapter 2 and updates notification bounds
    await player.nextChapter();
    expect(player.currentChapterIndex, 1);
    expect(player.position, const Duration(minutes: 10));
    expect(player.chapterPosition, Duration.zero);
    expect(engine.lastNotifiedChapterTitle, 'Chapter 2');
    expect(engine.lastNotifiedChapterIndex, 1);
    expect(engine.lastNotifiedChapterModeActive, isTrue);
    expect(engine.lastNotifiedChapterStart, const Duration(minutes: 10));
    expect(engine.lastNotifiedChapterEnd, const Duration(minutes: 20));

    // Previous chapter when within 4s jumps to Chapter 1
    await player.previousChapter();
    expect(player.currentChapterIndex, 0);
    expect(player.position, Duration.zero);

    // Enable stop at chapter end and simulate reaching Chapter 2 boundary
    await player.setPauseAfterChapter(true);
    expect(player.pauseAfterChapter, isTrue);
    engine.emitPosition(const Duration(minutes: 10, seconds: 1));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(player.isPlaying, isFalse);
    expect(player.currentChapterIndex, 1);
    expect(player.position, const Duration(minutes: 10));
  });

  test(
    'LibraryController sorts books numerically by series position',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('sort_series_test');
      addTearDown(() => tempDir.delete(recursive: true));

      final storage = LocalStorageService(baseDirProvider: () async => tempDir);
      await storage.saveAudiobooks(const [
        Audiobook(
          id: 'b2',
          filePath: '/Audiobooks/b2.mp3',
          fileName: 'b2.mp3',
          fileSizeBytes: 100,
          title: 'Crown of Midnight',
          chapterMatch: ChapterBookDetails(
            workId: 'w2',
            title: 'Crown of Midnight',
            seriesName: 'Throne of Glass',
            seriesPosition: 2.0,
          ),
        ),
        Audiobook(
          id: 'standalone',
          filePath: '/Audiobooks/standalone.mp3',
          fileName: 'standalone.mp3',
          fileSizeBytes: 100,
          title: 'A Standalone Book',
        ),
        Audiobook(
          id: 'b01',
          filePath: '/Audiobooks/b01.mp3',
          fileName: 'b01.mp3',
          fileSizeBytes: 100,
          title: "The Assassin's Blade",
          chapterMatch: ChapterBookDetails(
            workId: 'w01',
            title: "The Assassin's Blade",
            seriesName: 'Throne of Glass',
            seriesPosition: 0.1,
          ),
        ),
        Audiobook(
          id: 'b10',
          filePath: '/Audiobooks/b10.mp3',
          fileName: 'b10.mp3',
          fileSizeBytes: 100,
          title: 'Book Ten',
          chapterMatch: ChapterBookDetails(
            workId: 'w10',
            title: 'Book Ten',
            seriesName: 'Throne of Glass',
            seriesPosition: 10.0,
          ),
        ),
      ]);

      final library = LibraryController(
        storage: storage,
        scanner: LibraryScannerService(
          isAndroidOverride: () => false,
          defaultFolderResolver: () async => '/Audiobooks',
        ),
        chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
      );
      await library.init(autoScan: false);

      await library.setSortOrder(LibrarySortOrder.series);
      expect(library.visibleBooks.map((b) => b.id).toList(), [
        'b01',
        'b2',
        'b10',
        'standalone',
      ]);

      final reloadedLibrary = LibraryController(
        storage: storage,
        scanner: LibraryScannerService(
          isAndroidOverride: () => false,
          defaultFolderResolver: () async => '/Audiobooks',
        ),
        chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
      );
      await reloadedLibrary.init(autoScan: false);
      expect(reloadedLibrary.sortOrder, LibrarySortOrder.series);
      expect(reloadedLibrary.settings.themePreference, ThemePreference.system);
      expect(reloadedLibrary.visibleBooks.map((b) => b.id).toList(), [
        'b01',
        'b2',
        'b10',
        'standalone',
      ]);

      await reloadedLibrary.updateSettings(
        reloadedLibrary.settings.copyWith(
          themePreference: ThemePreference.dark,
        ),
      );
      final restoredSettings = await storage.loadSettings();
      expect(restoredSettings.themePreference, ThemePreference.dark);

      final engine = FakeAudioPlayerEngine();
      final player = PlayerController(engine: engine, library: library);
      addTearDown(player.dispose);
      await player.openBook(library.findById('b01')!, autoPlay: false);
      expect(player.currentBookId, 'b01');
      expect(player.isPlaying, isFalse);

      await player.playChapter(
        Audiobook(
          id: 'b2',
          filePath: '/Audiobooks/b2.mp3',
          fileName: 'b2.mp3',
          title: 'Book Two',
          fileSizeBytes: 100,
          duration: const Duration(minutes: 30),
          chapters: const [
            AudiobookChapter(start: Duration.zero, title: 'Ch 1'),
            AudiobookChapter(start: Duration(minutes: 12), title: 'Ch 2'),
          ],
        ),
        1,
      );
      expect(player.currentBookId, 'b2');
      expect(player.position, const Duration(minutes: 12));
      expect(player.isPlaying, isTrue);
    },
  );

  test('Explicit per-chapter completion tracks sequential play, avoids auto-completing skipped chapters, and preserves position for non-active menu toggles', () async {
    final tempDir = await Directory.systemTemp.createTemp('chapter_comp_test');
    addTearDown(() => tempDir.delete(recursive: true));
    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    final library = LibraryController(
      storage: storage,
      scanner: LibraryScannerService(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => '/Audiobooks',
      ),
      chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
    );
    const book = Audiobook(
      id: 'chap_book',
      filePath: '/Audiobooks/series.m4b',
      fileName: 'series.m4b',
      title: 'Heir of Fire',
      fileSizeBytes: 5000,
      duration: Duration(minutes: 40),
      chapters: [
        AudiobookChapter(start: Duration.zero, title: 'Chapter 1'),
        AudiobookChapter(start: Duration(minutes: 10), title: 'Chapter 2'),
        AudiobookChapter(start: Duration(minutes: 20), title: 'Chapter 3'),
        AudiobookChapter(start: Duration(minutes: 30), title: 'Chapter 4'),
      ],
    );
    await storage.saveAudiobooks([book]);
    await library.init(autoScan: false);

    final engine = FakeAudioPlayerEngine();
    final player = PlayerController(engine: engine, library: library);
    addTearDown(player.dispose);

    // Jumping from Ch 1 directly to Ch 3 must NOT mark Ch 1 or Ch 2 completed.
    await player.openAndPlay(book);
    await player.playChapter(book, 2);
    expect(library.findById('chap_book')!.completedChapters, isEmpty);
    expect(library.findById('chap_book')!.progress, 0.0);

    // Natural sequential crossing from Ch 3 (idx 2) -> Ch 4 (idx 3) marks Ch 3 completed only.
    engine.emitPosition(const Duration(minutes: 30, seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    var current = library.findById('chap_book')!;
    expect(current.completedChapters, [2]);
    expect(current.progress, closeTo(0.25, 0.001));
    expect(
      current.remainingWith(positionOverride: const Duration(minutes: 32)),
      const Duration(minutes: 28),
    );

    // Marking non-current Ch 1 (idx 0) finished must NOT move active position in Ch 4.
    await player.setChapterStatus(current, 0, finished: true);
    current = library.findById('chap_book')!;
    expect(current.completedChapters, [0, 2]);
    expect(player.currentChapterIndex, 3);

    // P38: Marking Ch 3 (idx 2) and previous as finished while active is Ch 4 leaves playback in Ch 4.
    await player.markChaptersFinishedUpTo(current, 2);
    current = library.findById('chap_book')!;
    expect(current.completedChapters, [0, 1, 2]);
    expect(player.currentChapterIndex, 3);
    expect(current.isCompleted, isFalse);

    // Marking the remaining active Ch 4 finished completes the whole book.
    await player.setChapterStatus(current, 3, finished: true);
    current = library.findById('chap_book')!;
    expect(current.isCompleted, isTrue);
    expect(current.completedChapters, [0, 1, 2, 3]);
    expect(current.progress, 1.0);

    // Unchecking Ch 2 from a completed book clears isCompleted while keeping others finished.
    await player.setChapterStatus(current, 1, finished: false);
    current = library.findById('chap_book')!;
    expect(current.isCompleted, isFalse);
    expect(current.completedChapters, [0, 2, 3]);

    // Switching back to Ch 1 (idx 0) and marking Ch 2 & previous finished when
    // Ch 3 & Ch 4 are already done completes the whole book cleanly.
    await player.seekTo(const Duration(minutes: 4));
    await player.markChaptersFinishedUpTo(library.findById('chap_book')!, 1);
    expect(library.findById('chap_book')!.isCompleted, isTrue);
    expect(library.findById('chap_book')!.completedChapters, [0, 1, 2, 3]);

    // On a book with unfinished later chapters, marking Ch 2 & previous finished
    // while active inside 0..1 marks [0, 1] done and advances playback to Ch 3.
    await player.markBookNotStarted(library.findById('chap_book')!);
    await player.seekTo(const Duration(minutes: 4));
    await player.markChaptersFinishedUpTo(library.findById('chap_book')!, 1);
    expect(player.currentChapterIndex, 2);
    expect(player.position, const Duration(minutes: 20));
    expect(library.findById('chap_book')!.isCompleted, isFalse);
    expect(library.findById('chap_book')!.completedChapters, [0, 1]);
  });

  test('Audiobook legacy JSON defaults completedChapters empty and MiniPlayerBar swipeChapter switches chapters cleanly', () async {
    final legacy = Audiobook.fromJson({
      'id': 'legacy_1',
      'filePath': '/Audiobooks/legacy.mp3',
      'fileName': 'legacy.mp3',
      'fileSizeBytes': 512,
      'title': 'Legacy Book',
      'positionMs': const Duration(minutes: 15).inMilliseconds,
      'durationMs': const Duration(minutes: 30).inMilliseconds,
      'chapters': [
        {'startMs': 0, 'title': 'Part 1'},
        {
          'startMs': const Duration(minutes: 10).inMilliseconds,
          'title': 'Part 2',
        },
        {
          'startMs': const Duration(minutes: 20).inMilliseconds,
          'title': 'Part 3',
        },
      ],
    });
    expect(legacy.completedChapters, isEmpty);
    expect(legacy.progress, 0.0);

    final tempDir = await Directory.systemTemp.createTemp('legacy_swipe_test');
    addTearDown(() => tempDir.delete(recursive: true));
    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    await storage.saveAudiobooks([legacy]);
    final library = LibraryController(
      storage: storage,
      scanner: LibraryScannerService(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => '/Audiobooks',
      ),
      chapterSync: ChapterSyncService(dataSource: FakeChapterDataSource()),
    );
    await library.init(autoScan: false);

    final engine = FakeAudioPlayerEngine();
    final player = PlayerController(engine: engine, library: library);
    addTearDown(player.dispose);

    // Swiping left on an idle book jumps to next chapter without forcing playback or marking prior completed.
    await player.swipeChapter(legacy, next: true);
    expect(player.currentBookId, 'legacy_1');
    expect(player.position, const Duration(minutes: 20));
    expect(player.isPlaying, isFalse);
    expect(library.findById('legacy_1')!.completedChapters, isEmpty);
  });

  test('PrologueDeepLink parses URIs and bridge commands manage Reading Mode vs direct sync', () async {
    final link = PrologueDeepLink.tryParse(
      'prologue://book?workId=w_dcc&positionMs=125000&autoPlay=true',
    );
    expect(link, isNotNull);
    expect(link!.workId, 'w_dcc');
    expect(link.position, const Duration(milliseconds: 125000));
    expect(link.autoPlay, isTrue);

    final tempDir = await Directory.systemTemp.createTemp('bridge_test_');
    addTearDown(() => tempDir.delete(recursive: true));
    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    await storage.saveSettings(
      const AppSettings(chapterMode: ChapterConnectionMode.production),
    );
    final linkedBook = const Audiobook(
      id: 'dcc1',
      filePath: '/Audiobooks/dcc1.m4b',
      fileName: 'dcc1.m4b',
      fileSizeBytes: 1024,
      title: 'Dungeon Crawler Carl',
      duration: Duration(hours: 13),
      chapterMatch: ChapterBookDetails(
        workId: 'w_dcc',
        title: 'Dungeon Crawler Carl',
      ),
      chapters: [
        AudiobookChapter(start: Duration.zero, title: 'Opening Credits'),
        AudiobookChapter(start: Duration(minutes: 10), title: 'Chapter 1'),
      ],
    );
    await storage.saveAudiobooks([linkedBook]);

    final fakeData = FakeChapterDataSource();
    final library = LibraryController(
      storage: storage,
      scanner: LibraryScannerService(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => '/Audiobooks',
      ),
      chapterSync: ChapterSyncService(dataSource: fakeData),
    );
    await library.init(autoScan: false);

    final engine = FakeAudioPlayerEngine();
    final player = PlayerController(engine: engine, library: library);
    addTearDown(player.dispose);

    // Start via Reading Mode (`fromReadingMode: true`): seeks & plays, and
    // pause_and_snapshot does NOT duplicate-log a direct session.
    final snap = await engine.bridgeCommandHandler!('start_book', {
      'workId': 'w_dcc',
      'positionMs': const Duration(minutes: 10).inMilliseconds,
      'autoPlay': true,
      'fromReadingMode': true,
    });
    expect(snap['workId'], 'w_dcc');
    expect(player.isPlaying, isTrue);
    expect(player.position, const Duration(minutes: 10));

    final pausedSnap = await engine.bridgeCommandHandler!(
      'pause_and_snapshot',
      null,
    );
    expect(pausedSnap['isPlaying'], isFalse);
    expect(fakeData.recordedSessions, isEmpty);
  });

  test('Playing to the end sends Chapter one finished session', () async {
    final tempDir = await Directory.systemTemp.createTemp('finish_test_');
    addTearDown(() => tempDir.delete(recursive: true));
    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    await storage.saveSettings(
      const AppSettings(chapterMode: ChapterConnectionMode.production),
    );
    const book = Audiobook(
      id: 'dcc1',
      filePath: '/Audiobooks/dcc1.m4b',
      fileName: 'dcc1.m4b',
      fileSizeBytes: 1024,
      title: 'Dungeon Crawler Carl',
      duration: Duration(hours: 13),
      chapterMatch: ChapterBookDetails(
        workId: 'w_dcc',
        title: 'Dungeon Crawler Carl',
      ),
    );
    await storage.saveAudiobooks([book]);

    final fakeData = FakeChapterDataSource();
    final library = LibraryController(
      storage: storage,
      scanner: LibraryScannerService(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => '/Audiobooks',
      ),
      chapterSync: ChapterSyncService(dataSource: fakeData),
    );
    await library.init(autoScan: false);

    final engine = FakeAudioPlayerEngine();
    var now = DateTime(2026, 12, 18, 20);
    final player = PlayerController(
      engine: engine,
      library: library,
      clock: () => now,
    );
    addTearDown(player.dispose);

    await player.openAndPlay(library.findById('dcc1')!);
    now = now.add(const Duration(minutes: 15));
    engine.emitPosition(
      const Duration(hours: 13) - const Duration(milliseconds: 300),
    );
    // The engine stops playing before it reports completion.
    engine.emitCompletion();
    for (var i = 0; i < 20 && fakeData.recordedSessions.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(fakeData.recordedSessions, hasLength(1));
    expect(fakeData.recordedSessions.single.completed, isTrue);
  });
  test(
    'Every chapter finished: the book is finished and Chapter marks it read',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('finish_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final storage = LocalStorageService(baseDirProvider: () async => tempDir);
      await storage.saveSettings(
        const AppSettings(chapterMode: ChapterConnectionMode.production),
      );
      const book = Audiobook(
        id: 'dcc1',
        filePath: '/Audiobooks/dcc1.m4b',
        fileName: 'dcc1.m4b',
        fileSizeBytes: 1024,
        title: 'Dungeon Crawler Carl',
        duration: Duration(hours: 13),
        chapters: [
          AudiobookChapter(start: Duration.zero, title: 'Chapter 1'),
          AudiobookChapter(start: Duration(hours: 6), title: 'Chapter 2'),
          AudiobookChapter(start: Duration(hours: 12), title: 'Chapter 3'),
        ],
        completedChapters: [0, 1],
        chapterMatch: ChapterBookDetails(
          workId: 'w_dcc',
          title: 'Dungeon Crawler Carl',
        ),
      );
      await storage.saveAudiobooks([book]);

      final fakeData = FakeChapterDataSource();
      final library = LibraryController(
        storage: storage,
        scanner: LibraryScannerService(
          isAndroidOverride: () => false,
          defaultFolderResolver: () async => '/Audiobooks',
        ),
        chapterSync: ChapterSyncService(dataSource: fakeData),
      );
      await library.init(autoScan: false);

      final engine = FakeAudioPlayerEngine();
      var now = DateTime(2026, 12, 18, 20);
      final player = PlayerController(
        engine: engine,
        library: library,
        clock: () => now,
      );
      addTearDown(player.dispose);

      await player.openAndPlay(library.findById('dcc1')!);
      now = now.add(const Duration(minutes: 15));
      engine.emitPosition(
        const Duration(hours: 13) - const Duration(milliseconds: 300),
      );
      // The engine stops playing before it reports completion.
      engine.emitCompletion();
      for (var i = 0; i < 20 && fakeData.recordedSessions.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(fakeData.recordedSessions, hasLength(1));
      expect(fakeData.recordedSessions.single.completed, isTrue);
      expect(library.findById('dcc1')!.isCompleted, isTrue);
    },
  );

  test('A chapter not finished: the book stays unfinished, and Chapter is not told it was', () async {
    final tempDir = await Directory.systemTemp.createTemp('finish_test_');
    addTearDown(() => tempDir.delete(recursive: true));
    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    await storage.saveSettings(
      const AppSettings(chapterMode: ChapterConnectionMode.production),
    );
    const book = Audiobook(
      id: 'dcc1',
      filePath: '/Audiobooks/dcc1.m4b',
      fileName: 'dcc1.m4b',
      fileSizeBytes: 1024,
      title: 'Dungeon Crawler Carl',
      duration: Duration(hours: 13),
      chapters: [
        AudiobookChapter(start: Duration.zero, title: 'Chapter 1'),
        AudiobookChapter(start: Duration(hours: 6), title: 'Chapter 2'),
        AudiobookChapter(start: Duration(hours: 12), title: 'Chapter 3'),
      ],
      completedChapters: [0],
      chapterMatch: ChapterBookDetails(
        workId: 'w_dcc',
        title: 'Dungeon Crawler Carl',
      ),
    );
    await storage.saveAudiobooks([book]);

    final fakeData = FakeChapterDataSource();
    final library = LibraryController(
      storage: storage,
      scanner: LibraryScannerService(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => '/Audiobooks',
      ),
      chapterSync: ChapterSyncService(dataSource: fakeData),
    );
    await library.init(autoScan: false);

    final engine = FakeAudioPlayerEngine();
    var now = DateTime(2026, 12, 18, 20);
    final player = PlayerController(
      engine: engine,
      library: library,
      clock: () => now,
    );
    addTearDown(player.dispose);

    await player.openAndPlay(library.findById('dcc1')!);
    now = now.add(const Duration(minutes: 15));
    engine.emitPosition(
      const Duration(hours: 13) - const Duration(milliseconds: 300),
    );
    // The engine stops playing before it reports completion.
    engine.emitCompletion();
    for (var i = 0; i < 20 && fakeData.recordedSessions.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(fakeData.recordedSessions, hasLength(1));
    expect(fakeData.recordedSessions.single.completed, isFalse);
    expect(library.findById('dcc1')!.isCompleted, isFalse);
  });

  test('Playing a finished book again starts it from the beginning', () async {
    final tempDir = await Directory.systemTemp.createTemp('finish_test_');
    addTearDown(() => tempDir.delete(recursive: true));
    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    await storage.saveSettings(
      const AppSettings(chapterMode: ChapterConnectionMode.production),
    );
    const book = Audiobook(
      id: 'dcc1',
      filePath: '/Audiobooks/dcc1.m4b',
      fileName: 'dcc1.m4b',
      fileSizeBytes: 1024,
      title: 'Dungeon Crawler Carl',
      duration: Duration(hours: 13),
      chapters: [
        AudiobookChapter(start: Duration.zero, title: 'Chapter 1'),
        AudiobookChapter(start: Duration(hours: 6), title: 'Chapter 2'),
        AudiobookChapter(start: Duration(hours: 12), title: 'Chapter 3'),
      ],
      completedChapters: [0, 1],
      chapterMatch: ChapterBookDetails(
        workId: 'w_dcc',
        title: 'Dungeon Crawler Carl',
      ),
    );
    await storage.saveAudiobooks([book]);

    final fakeData = FakeChapterDataSource();
    final library = LibraryController(
      storage: storage,
      scanner: LibraryScannerService(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => '/Audiobooks',
      ),
      chapterSync: ChapterSyncService(dataSource: fakeData),
    );
    await library.init(autoScan: false);

    final engine = FakeAudioPlayerEngine();
    var now = DateTime(2026, 12, 18, 20);
    final player = PlayerController(
      engine: engine,
      library: library,
      clock: () => now,
    );
    addTearDown(player.dispose);

    await player.openAndPlay(library.findById('dcc1')!);
    now = now.add(const Duration(minutes: 15));
    engine.emitPosition(
      const Duration(hours: 13) - const Duration(milliseconds: 300),
    );
    // The engine stops playing before it reports completion.
    engine.emitCompletion();
    for (var i = 0; i < 20 && fakeData.recordedSessions.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(library.findById('dcc1')!.isCompleted, isTrue);

    await player.openAndPlay(library.findById('dcc1')!);
    final again = library.findById('dcc1')!;
    expect(again.position, Duration.zero);
    expect(again.isCompleted, isFalse);
    expect(again.completedChapters, isEmpty);
    expect(engine.currentPosition, Duration.zero);
    // Not a second finish for Chapter.
    expect(fakeData.recordedSessions, hasLength(1));
  });
}
