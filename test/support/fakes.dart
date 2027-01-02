import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/audio_player_service.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/services/library_scanner_service.dart';
import 'package:prologue/services/listening_stats.dart';
import 'package:prologue/services/prologue_bridge_service.dart';
import 'package:prologue/services/storage_service.dart';
import 'package:prologue/services/telemetry_service.dart';
import 'package:prologue/state/library_controller.dart';
import 'package:prologue/state/player_controller.dart';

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
  Duration lastNotifiedBookStart = Duration.zero;
  Duration lastNotifiedBookLength = Duration.zero;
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
    Duration bookStart = Duration.zero,
    Duration bookLength = Duration.zero,
  }) {
    lastNotifiedBookStart = bookStart;
    lastNotifiedBookLength = bookLength;
    lastNotifiedChapterTitle = chapterTitle;
    lastNotifiedChapterIndex = chapterIndex;
    lastNotifiedChapterModeActive = chapterModeActive;
    lastNotifiedChapterStart = chapterStart;
    lastNotifiedChapterEnd = chapterEnd;
  }

  @override
  Future<void> init() async {}

  /// Thrown by the next [load], as for a file that is gone.
  Object? loadError;
  final List<String> loaded = [];

  @override
  Future<void> load(
    Audiobook book, {
    Duration initialPosition = Duration.zero,
  }) async {
    if (loadError case final error?) throw error;
    loaded.add(book.id);
    _pos = initialPosition;
    _dur = book.duration ?? const Duration(minutes: 60);
    _speed = book.playbackSpeed;
    _durController.add(_dur);
    _posController.add(_pos);
    _speedController.add(_speed);
  }

  /// Like just_audio's: done when playback pauses, not when it starts.
  @override
  Future<void> play() {
    _playing = true;
    _playingController.add(true);
    return (_played ??= Completer<void>()).future;
  }

  Completer<void>? _played;

  @override
  Future<void> pause() async {
    _playing = false;
    _played?.complete();
    _played = null;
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

  /// Who is signed in to Chapter; null for nobody.
  ChapterSessionInfo? session = const ChapterSessionInfo(
    uid: 'u1',
    email: 'reader@chapter.test',
  );

  /// Thrown when signing in, as when the reader backs out.
  Object? signInError;

  @override
  Future<ChapterSessionInfo?> currentSession(AppSettings settings) async =>
      session;

  @override
  Future<List<ChapterBookDetails>> fetchUserBooks(AppSettings settings) async {
    fullFetches++;
    if (offline) throw StateError('unavailable');
    return books;
  }

  Map<String, ChapterBookProgress> progress = const {};
  int fullFetches = 0;
  int progressFetches = 0;
  int readingFetches = 0;

  /// Whether nothing is ever answered, as on a network that is connected but
  /// doesn't get through.
  bool silent = false;

  /// Whether reads fail, as they do from the server without a connection.
  bool offline = false;

  ChapterReadingData reading = const ChapterReadingData(uid: 'u1');
  final List<(String, Map<String, dynamic>)> goalWrites = [];

  @override
  Future<ChapterReadingData> fetchReadingData(AppSettings settings) async {
    readingFetches++;
    if (offline) throw StateError('unavailable');
    return reading;
  }

  @override
  Future<void> writeGoal(
    AppSettings settings,
    String id,
    Map<String, dynamic> fields,
  ) async {
    if (offline) throw StateError('unavailable');
    goalWrites.add((id, fields));
  }

  @override
  Future<Map<String, ChapterBookProgress>> fetchProgress(
    AppSettings settings,
  ) async {
    progressFetches++;
    if (silent) await Completer<void>().future;
    if (offline) throw StateError('unavailable');
    return progress;
  }

  @override
  Future<ChapterSessionInfo> signInEmulatorTestAccount(
    AppSettings settings,
  ) async => const ChapterSessionInfo(uid: 'u1', email: 'reader@chapter.test');

  @override
  Future<ChapterSessionInfo> signInWithGoogle(AppSettings settings) async {
    if (signInError case final error?) throw error;
    return session = const ChapterSessionInfo(
      uid: 'u1',
      email: 'reader@chapter.test',
    );
  }

  @override
  Future<void> signOut(AppSettings settings) async => session = null;

  final List<({String bookId, int activeSec, Duration endPos, bool completed})>
  recordedSessions = [];

  /// What the next writes answer.
  ListeningWriteResult nextResult = ListeningWriteResult.written;
  final List<ListeningSession> written = [];

  /// What was sent while a book was still playing.
  final List<ListeningSession> places = [];

  @override
  Future<ListeningWriteResult> writeListeningSession(
    AppSettings settings,
    ListeningSession session,
  ) async {
    if (nextResult != ListeningWriteResult.written) return nextResult;
    if (session.stillListening) {
      places.add(session);
      return nextResult;
    }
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

  List<ListeningSession> history = [];
  ChapterReadingData? reading;

  @override
  Future<List<ListeningSession>> loadListeningHistory() async =>
      List.of(history);

  @override
  Future<void> saveListeningHistory(List<ListeningSession> sessions) async {
    history = List.of(sessions);
  }

  @override
  Future<ChapterReadingData?> loadReadingData() async => reading;

  @override
  Future<void> saveReadingData(ChapterReadingData data) async {
    reading = data;
  }

  List<ListeningSession> _outbox = [];

  /// Runs while it is saved that everything was sent.
  Future<void> Function()? onAllSent;

  @override
  Future<List<ListeningSession>> loadListeningOutbox() async =>
      List.of(_outbox);

  @override
  Future<void> saveListeningOutbox(List<ListeningSession> sessions) async {
    _outbox = List.of(sessions);
    if (sessions.isEmpty) await onAllSent?.call();
  }
}

/// Finds [found] in the folder, keeping the saved listening state as the
/// real scanner does.
class FolderScanner extends LibraryScannerService {
  FolderScanner([this.found = const []])
    : super(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => '/Audiobooks',
      );

  List<Audiobook> found;

  /// Runs while the folder is being read.
  Future<void> Function()? during;

  @override
  Future<LibraryScanResult> scanFolder({
    required String folderPath,
    bool includeSubfolders = false,
    List<Audiobook> existingBooks = const [],
    bool requestPermission = true,
  }) async {
    final saved = {for (final b in existingBooks) b.id: b};
    await during?.call();
    return LibraryScanResult(
      status: FolderScanStatus.success,
      folderPath: folderPath,
      books: [
        for (final f in found)
          saved[f.id] == null ? f : f.withListeningOf(saved[f.id]!),
      ],
    );
  }
}

/// [count] chapters of ten minutes.
List<AudiobookChapter> tenMinuteChapters(int count) => [
  for (var i = 0; i < count; i++)
    AudiobookChapter(
      start: Duration(minutes: 10 * i),
      title: 'Chapter ${i + 1}',
    ),
];

/// An audiobook file, 100 minutes unless said otherwise.
Audiobook bookOf(
  String id, {
  String? title,
  String author = 'Sarah J. Maas',
  Duration duration = const Duration(minutes: 100),
  Duration position = Duration.zero,
  int chapters = 0,
  List<int> completed = const [],
  bool finished = false,
  ChapterBookDetails? match,
  DateTime? lastPlayedAt,
}) => Audiobook(
  id: id,
  filePath: '/Audiobooks/$id.m4b',
  fileName: '$id.m4b',
  fileSizeBytes: 1,
  title: title ?? 'Book $id',
  author: author,
  duration: duration,
  position: position,
  chapters: tenMinuteChapters(chapters),
  completedChapters: completed,
  isCompleted: finished,
  chapterMatch: match,
  chapterMatchManual: match != null,
  lastPlayedAt: lastPlayedAt,
);

/// Lets what was started without waiting finish.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

/// Prologue without its screens: a library, a player and what they talk to.
class TestPrologue {
  TestPrologue._({
    required this.library,
    required this.player,
    required this.engine,
    required this.chapter,
    required this.scanner,
    required this.storage,
  });

  static Future<TestPrologue> start(
    List<Audiobook> books, {
    AppSettings settings = const AppSettings(
      audiobooksFolderPath: '/Audiobooks',
      chapterMode: ChapterConnectionMode.production,
      missedChaptersRepaired: true,
    ),
    PrologueBridgeService? bridge,
    FakeChapterDataSource? chapter,
    TelemetryService telemetry = const TelemetryService(),
  }) async {
    final source = chapter ?? FakeChapterDataSource();
    final scanner = FolderScanner(books);
    final storage = InMemoryStorageService(books: books, settings: settings);
    final library = LibraryController(
      storage: storage,
      scanner: scanner,
      chapterSync: ChapterSyncService(dataSource: source),
      bridge: bridge,
      telemetry: telemetry,
    );
    await library.init(autoScan: false, autoSyncChapter: false);
    final engine = FakeAudioPlayerEngine();
    late final TestPrologue app;
    final player = PlayerController(
      engine: engine,
      library: library,
      clock: () => app.now,
    );
    addTearDown(player.dispose);
    return app = TestPrologue._(
      library: library,
      player: player,
      engine: engine,
      chapter: source,
      scanner: scanner,
      storage: storage,
    );
  }

  final LibraryController library;
  final PlayerController player;
  final FakeAudioPlayerEngine engine;
  final FakeChapterDataSource chapter;
  final FolderScanner scanner;
  final InMemoryStorageService storage;

  /// The player's clock.
  DateTime now = DateTime(2026, 12, 30, 20);

  Audiobook book([String id = 'b']) => library.findById(id)!;

  Future<void> play([String id = 'b']) async {
    await player.openAndPlay(book(id));
    await settle();
  }

  /// Plays on for [time], a few seconds at a time.
  Future<void> listen(Duration time) async {
    for (var s = 0; s < time.inSeconds; s += 5) {
      now = now.add(const Duration(seconds: 5));
      engine.emitPosition(player.position + const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Plays to the end of the file, as the phone's player reports it.
  Future<void> playToEnd() async {
    now = now.add(const Duration(minutes: 15));
    engine.emitPosition(player.duration! - const Duration(milliseconds: 300));
    // The engine stops playing before it reports completion.
    engine.emitCompletion();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// The Chapter app next door, as Prologue sees it.
class FakeBridge extends PrologueBridgeService {
  FakeBridge({
    this.handoff = const ChapterAuthHandoffResult(
      installed: false,
      approved: false,
    ),
  });

  ChapterAuthHandoffResult handoff;
  String? installed;

  /// Whether Chapter opens what it is asked to.
  bool opens = true;

  /// The books opened in Chapter, and '' for Chapter itself.
  final List<String> opened = [];
  final _links = StreamController<PrologueDeepLink>.broadcast();

  /// As when Chapter opens a book here.
  void send(PrologueDeepLink link) => _links.add(link);

  @override
  Stream<PrologueDeepLink> get deepLinks => _links.stream;

  @override
  Future<PrologueDeepLink?> getInitialDeepLink() async => null;

  @override
  Future<bool> openChapter() async {
    opened.add('');
    return opens;
  }

  @override
  Future<bool> openInChapter(String workId) async {
    opened.add(workId);
    return opens;
  }

  @override
  Future<String?> getInstalledChapterPackage() async => installed;

  @override
  Future<ChapterAuthHandoffResult> requestChapterAuth({
    String? packageName,
  }) async => handoff;

  @override
  Future<void> updateBridgeSnapshots({
    String? booksJson,
    String? nowPlayingJson,
  }) async {}
}

/// Keeps what usage statistics and crash reports were told.
class FakeTelemetry extends TelemetryService {
  final List<(bool, bool)> applied = [];
  final List<String> events = [];

  @override
  Future<void> apply({required bool analytics, required bool crash}) async =>
      applied.add((analytics, crash));

  @override
  void event(String name) => events.add(name);
}

/// Downloads that stay where the test puts them.
class FakeDownloads extends DriveDownloadService {
  void Function(double?)? _progress;
  Completer<String?>? _running;
  final deleted = <String>[];

  void reach(double fraction) => _progress!(fraction);
  void fail(String why) => _running!.completeError(why);

  @override
  Future<String?> download(
    String fileId, {
    void Function(double? fraction)? onProgress,
  }) {
    _progress = onProgress;
    return (_running = Completer()).future;
  }

  @override
  void cancel(String fileId) => _running!.complete(null);

  @override
  Future<void> delete(String path) async => deleted.add(path);

  @override
  Future<List<AudiobookChapter>> readChapters(String fileId) async => [];

  @override
  Future<Duration?> readLength(String fileId) async => null;
}
