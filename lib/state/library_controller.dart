import 'dart:async';
import 'dart:io';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import '../models/audio_parts.dart';
import '../models/audiobook.dart';
import '../services/chapter_progress.dart';
import '../services/chapter_sync_service.dart';
import '../services/drive_audio_service.dart';
import '../services/library_scanner_service.dart';
import '../services/prologue_bridge_service.dart';
import '../services/storage_service.dart';
import '../services/telemetry_service.dart';

class LibraryController extends ChangeNotifier {
  LibraryController({
    required this._storage,
    required this._scanner,
    required this._chapterSync,
    PrologueBridgeService? bridge,
    DriveDownloadService? driveDownloads,
    this.telemetry = const TelemetryService(),
  }) : _bridge = bridge ?? PrologueBridgeService(),
       _driveDownloads = driveDownloads ?? DriveDownloadService();

  final LocalStorageService _storage;
  final LibraryScannerService _scanner;
  final ChapterSyncService _chapterSync;
  final PrologueBridgeService _bridge;
  final DriveDownloadService _driveDownloads;
  final TelemetryService telemetry;

  /// Drive books downloading now: book id → fraction done (null: unknown).
  final Map<String, double?> _downloads = {};
  String? _downloadError;
  String? _downloadErrorBook;

  List<Audiobook> _books = [];
  List<ChapterBookDetails> _chapterBooks = [];
  AppSettings _settings = const AppSettings();

  bool _initialized = false;
  bool _isScanning = false;
  bool _isSyncingChapter = false;
  FolderScanStatus? _lastScanStatus;
  String? _statusMessage;
  String? _chapterError;
  String? _chapterWarning;
  ChapterSessionInfo? _chapterSession;

  /// Listening sessions waiting to be written to Chapter (P39).
  List<ListeningSession> _listeningOutbox = [];
  Future<void>? _flushing;
  Timer? _sendAgain;
  int _failedSends = 0;
  bool _chapterUnreachable = false;

  /// How long a page pulled down shows it is refreshing. What takes longer
  /// carries on and shows when it arrives.
  static const pullLimit = Duration(seconds: 20);

  /// Together no longer than [pullLimit]: sending what waited, then reading.
  static const _sendLimit = Duration(seconds: 8);
  static const _progressLimit = Duration(seconds: 12);
  static const _fetchLimit = Duration(seconds: 60);

  /// Every session recorded on this phone, for Insights.
  List<ListeningSession> _history = [];
  static const _historyLimit = 5000;
  List<ListeningSession> get listeningHistory => List.unmodifiable(_history);
  static const _outboxLimit = 500;
  String? _installedChapterPackage;

  String _searchQuery = '';
  LibraryFilter _filter = LibraryFilter.all;

  bool get initialized => _initialized;

  /// Whether Drive book [bookId] is downloading.
  bool isDownloading(String bookId) => _downloads.containsKey(bookId);

  /// How far Drive book [bookId]'s download is (0–1), null when unknown.
  double? downloadProgress(String bookId) => _downloads[bookId];

  /// Why the last download failed, until the next one starts.
  String? get downloadError => _downloadError;

  /// The same, when it was [bookId]'s download.
  String? downloadErrorFor(String bookId) =>
      _downloadErrorBook == bookId ? _downloadError : null;
  bool get isScanning => _isScanning;
  bool get isSyncingChapter => _isSyncingChapter;
  FolderScanStatus? get lastScanStatus => _lastScanStatus;
  String? get statusMessage => _statusMessage;
  String? get chapterError => _chapterError;
  String? get chapterWarning => _chapterWarning;
  ChapterSessionInfo? get chapterSession => _chapterSession;

  /// Whether the last try to reach Chapter failed: what is here may be older
  /// than what Chapter has, and the other way round.
  bool get chapterUnreachable =>
      _chapterUnreachable &&
      _chapterSession != null &&
      _settings.chapterMode != ChapterConnectionMode.disabled;
  int get pendingChapterSessions => _listeningOutbox.length;
  String? get installedChapterPackage => _installedChapterPackage;
  bool get hasChapterApp => _installedChapterPackage != null;
  PrologueBridgeService get bridge => _bridge;

  AppSettings get settings => _settings;
  List<Audiobook> get allBooks => List.unmodifiable(_books);

  /// The books as lists show them: a book split across several files
  /// (Binding 13 Part One and Part Two) appears once, as the part you're on.
  List<Audiobook> get listBooks =>
      List.unmodifiable(collapseAudioParts(_books));

  /// [book]'s progress across every part of the book it belongs to, on the
  /// recording of it that is furthest.
  BookProgress progressOf(Audiobook book) => progressOfBook(book, _books);

  /// The files [book]'s current read is on, of any recording; its own when
  /// it isn't started.
  List<Audiobook> filesInRead(Audiobook book) {
    final recordings = recordingsOf(book, _books);
    final read = recordingsInRead(recordings);
    return recordings.length < 2 || read.isEmpty
        ? recordings.first
        : [for (final r in read) ...r];
  }

  /// The recordings Chapter has of [book], each with its files here (none
  /// when its audio isn't linked yet). Empty for a book with only one.
  List<(BookRecording, List<Audiobook>)> recordingsFor(Audiobook book) {
    final match = book.chapterMatch;
    if (match?.recordingId == null) return const [];
    final all =
        _chapterBooks
            .where((cb) => cb.workId == match!.workId)
            .firstOrNull
            ?.recordings ??
        const <BookRecording>[];
    final available = [
      for (final r in all)
        if (r.isAvailable) r,
    ];
    return [
      for (final r in all)
        // The same recording listed twice in the catalogue shows once.
        if (r.isAvailable ||
            !available.any(
              (a) => a.label == r.label && a.publisher == r.publisher,
            ))
          (
            r,
            [
              for (final b in _books)
                if (b.chapterMatch?.workId == match!.workId &&
                    b.chapterMatch?.recordingId == r.id)
                  b,
            ],
          ),
    ];
  }

  /// Whether playing [book] from a list asks which recording: it has more than
  /// one to play and none is under way.
  bool asksForRecording(Audiobook book) {
    if (recordingsFor(book).where((r) => r.$2.isNotEmpty).length < 2) {
      return false;
    }
    final inUse = recordingInUse(recordingsOf(book, _books));
    return inUse.every((f) => f.isCompleted) ||
        !inUse.any((f) => f.hasStarted || f.lastPlayedAt != null);
  }

  /// Puts an unstarted recording ([files], in order) [fraction] of the way
  /// through, as if listened to up to there. Returns the file to play.
  Future<Audiobook> placeRecording(
    List<Audiobook> files,
    double fraction,
  ) async {
    final place = placeAtFraction(files, fraction);
    if (place == null) return files.first;
    final (index, position) = place;
    final lengths = partLengths(files);
    final now = DateTime.now();
    for (final (i, f) in files.take(index + 1).indexed) {
      final done = i < index;
      await updateBook(
        f.copyWith(
          position: done ? lengths[i] : position,
          isCompleted: done,
          completedChapters: List.generate(
            done ? f.chapters.length : max(0, f.chapterIndexAt(position)),
            (i) => i,
          ),
          lastPlayedAt: now,
        ),
      );
    }
    return findById(files[index].id) ?? files[index];
  }

  /// When the current (else latest) read of [book] started and finished:
  /// Chapter's dates, else this phone's. Chapter's from before it was marked
  /// not started belong to a read that was put away.
  ReadDates datesOf(Audiobook book) {
    final parts = filesInRead(book);
    final resets = [for (final p in parts) ?p.resetAt]..sort();
    final reset = resets.lastOrNull;
    final match =
        book.chapterMatch ??
        parts.map((p) => p.chapterMatch).nonNulls.firstOrNull;
    // Read in Chapter since then: an earlier read is what's left there.
    final readSince =
        reset != null &&
        match?.readingStatus == 'read' &&
        (match?.statusChangedAt?.isAfter(reset) ?? false);
    final starts = [
      for (final p in parts)
        // Just put on: its start is dated once a place is saved.
        ?p.startedAt ??
            (match?.recordingId != null && !p.isCompleted
                ? p.lastPlayedAt
                : null),
    ]..sort();
    final finishes = [for (final p in parts) ?p.finishedAt]..sort();
    final done = progressOf(book).isCompleted;
    // Another recording begun after the read Chapter has the dates of.
    final newRead =
        !done &&
        match?.recordingId != null &&
        match?.finishedAt != null &&
        (starts.firstOrNull?.isAfter(match!.finishedAt!) ?? false);
    DateTime? since(DateTime? at) =>
        at == null ||
            newRead ||
            (reset != null && !readSince && !at.isAfter(reset))
        ? null
        : at;
    return (
      started: since(match?.startedAt) ?? starts.firstOrNull,
      finished: since(match?.finishedAt) ?? (done ? finishes.lastOrNull : null),
    );
  }

  /// Sets when the latest read of [book] started and finished, here and in
  /// Chapter; `null` removes a date. A read can't end before it began, so the
  /// start moves back with an earlier finish.
  Future<void> setDates(Audiobook book, ReadDates dates) async {
    final finish = dates.finished;
    var start = dates.started;
    if (start != null && finish != null && start.isAfter(finish)) {
      start = finish;
    }
    final set = (started: start, finished: finish);
    final parts = {for (final p in filesInRead(book)) p.id};
    final workId = _books
        .where((b) => parts.contains(b.id))
        .map((b) => b.chapterMatch?.workId)
        .nonNulls
        .firstOrNull;
    ChapterBookDetails dated(ChapterBookDetails cb) =>
        cb.workId == workId ? cb.withDates(set) : cb;
    _chapterBooks = _chapterBooks.map(dated).toList();
    _books = [
      for (final b in _books)
        if (parts.contains(b.id))
          b.copyWith(
            clearDates: true,
            startedAt: b.hasStarted || b.isCompleted ? start : null,
            finishedAt: b.isCompleted ? finish : null,
            chapterMatch: b.chapterMatch == null
                ? null
                : dated(b.chapterMatch!),
          )
        else if (b.chapterMatch != null)
          b.copyWith(chapterMatch: dated(b.chapterMatch!))
        else
          b,
    ];
    notifyListeners();
    await _storage.saveChapterBooks(_chapterBooks);
    await _storage.saveAudiobooks(_books);
    if (workId == null ||
        _settings.chapterMode == ChapterConnectionMode.disabled) {
      return;
    }
    final now = DateTime.now();
    await _enqueueForChapter(
      ListeningSession(
        id: newUuidV7(now: now),
        eventId: newUuidV7(now: now),
        bookId: book.id,
        workId: workId,
        startedAt: now,
        endedAt: now,
        activeDurationSec: 0,
        startPositionSec: 0,
        endPositionSec: 0,
        isCompleted: progressOf(book).isCompleted,
        dates: set,
      ),
    );
  }

  /// [cb], just read from Chapter, with the dates still waiting to be sent.
  ChapterBookDetails _withQueuedDates(ChapterBookDetails cb) {
    final queued = _listeningOutbox
        .where((s) => s.workId == cb.workId)
        .map((s) => s.dates)
        .nonNulls
        .lastOrNull;
    return queued == null ? cb : cb.withDates(queued);
  }

  /// [after], just updated from Chapter, without the phone's copy of a date
  /// that was removed there since [before].
  static Audiobook withoutRemovedDates(
    Audiobook after,
    ChapterBookDetails? before,
  ) {
    final now = after.chapterMatch;
    if (before == null || now == null || before.workId != now.workId) {
      return after;
    }
    final read = now.readingStatus == 'read';
    final noStart =
        (read || now.readingStatus == 'reading') &&
        before.startedAt != null &&
        now.startedAt == null;
    final noFinish =
        read && before.finishedAt != null && now.finishedAt == null;
    if (!noStart && !noFinish) return after;
    return after.copyWith(
      clearDates: true,
      startedAt: noStart ? null : after.startedAt,
      finishedAt: noFinish ? null : after.finishedAt,
    );
  }

  /// [after], just updated from Chapter, unread again when it was finished
  /// and its read was deleted or a new one started there since [before].
  static Audiobook withReadOfChapter(
    Audiobook after,
    ChapterBookDetails? before,
  ) {
    final now = after.chapterMatch;
    final changedAt = now?.statusChangedAt;
    final playedAt = after.lastPlayedAt;
    if (!after.isCompleted ||
        before == null ||
        now == null ||
        changedAt == null ||
        before.workId != now.workId ||
        before.readingStatus != 'read' ||
        !const {'reading', 'wantToRead'}.contains(now.readingStatus) ||
        playedAt != null && !changedAt.isAfter(playedAt)) {
      return after;
    }
    return after.copyWith(
      position: Duration.zero,
      isCompleted: false,
      completedChapters: const [],
      clearLastPlayedAt: true,
      clearPlaceBeforeJump: true,
      clearDates: true,
      // The places of the read before don't count for this one.
      resetAt: changedAt,
    );
  }

  /// Remembers that [s] changed its book's status in Chapter, so only changes
  /// made there are taken for the reader's when next read.
  void _statusSent(ListeningSession s) {
    if (s.dates != null) return;
    final status = s.deleteRead || s.markNotStarted
        ? 'wantToRead'
        : s.isCompleted
        ? 'read'
        : 'reading';
    ChapterBookDetails sent(ChapterBookDetails cb) =>
        cb.workId == s.workId && cb.readingStatus != status
        ? cb.withStatus(status)
        : cb;
    _chapterBooks = _chapterBooks.map(sent).toList();
    _books = [
      for (final b in _books)
        if (b.chapterMatch case final m? when m.workId == s.workId)
          b.copyWith(chapterMatch: sent(m))
        else
          b,
    ];
  }

  List<ChapterBookDetails> get chapterBooks => List.unmodifiable(_chapterBooks);

  String get searchQuery => _searchQuery;
  LibrarySortOrder get sortOrder => _settings.sortOrder;
  LibraryFilter get filter => _filter;

  int get matchedChapterCount =>
      _books.where((b) => b.chapterMatch != null).length;

  List<Audiobook> get visibleBooks =>
      booksForFilter(_filter, query: _searchQuery);

  int countForFilter(LibraryFilter filter) => _applyFilter(filter).length;

  Iterable<Audiobook> _applyFilter(LibraryFilter filter) {
    final books = collapseAudioParts(_books);
    switch (filter) {
      case LibraryFilter.all:
        return books;
      case LibraryFilter.listening:
        return books.where((b) {
          final p = progressOf(b);
          return !p.isCompleted && p.hasStarted;
        });
      case LibraryFilter.unstarted:
        return books.where((b) => !progressOf(b).hasStarted);
      case LibraryFilter.completed:
        return books.where((b) => progressOf(b).isCompleted);
    }
  }

  List<Audiobook> booksForFilter(LibraryFilter filter, {String? query}) {
    var items = _applyFilter(filter);

    final q = (query ?? '').trim().toLowerCase();
    if (q.isNotEmpty) {
      items = items.where((b) {
        final haystack = [
          b.displayTitle,
          b.displayAuthor,
          b.displaySeries ?? '',
          b.genre ?? '',
          b.fileName,
          b.chapterMatch?.genres.join(' ') ?? '',
        ].join(' ').toLowerCase();
        return haystack.contains(q);
      });
    }

    final list = items.toList();
    list.sort((a, b) {
      switch (sortOrder) {
        case LibrarySortOrder.recent:
          final aTime = a.lastPlayedAt;
          final bTime = b.lastPlayedAt;
          if (aTime != null && bTime != null) {
            return bTime.compareTo(aTime);
          }
          if (aTime != null) return -1;
          if (bTime != null) return 1;
          return a.displayTitle.toLowerCase().compareTo(
            b.displayTitle.toLowerCase(),
          );
        case LibrarySortOrder.series:
          final aSeries = (a.chapterMatch?.seriesName ?? '')
              .trim()
              .toLowerCase();
          final bSeries = (b.chapterMatch?.seriesName ?? '')
              .trim()
              .toLowerCase();
          if (aSeries.isNotEmpty && bSeries.isEmpty) return -1;
          if (aSeries.isEmpty && bSeries.isNotEmpty) return 1;
          final seriesCmp = aSeries.compareTo(bSeries);
          if (seriesCmp != 0) return seriesCmp;
          final aPos = a.chapterMatch?.seriesPosition ?? double.maxFinite;
          final bPos = b.chapterMatch?.seriesPosition ?? double.maxFinite;
          final posCmp = aPos.compareTo(bPos);
          if (posCmp != 0) return posCmp;
          return a.displayTitle.toLowerCase().compareTo(
            b.displayTitle.toLowerCase(),
          );
        case LibrarySortOrder.title:
          return a.displayTitle.toLowerCase().compareTo(
            b.displayTitle.toLowerCase(),
          );
        case LibrarySortOrder.author:
          final cmp = a.displayAuthor.toLowerCase().compareTo(
            b.displayAuthor.toLowerCase(),
          );
          if (cmp != 0) return cmp;
          return a.displayTitle.toLowerCase().compareTo(
            b.displayTitle.toLowerCase(),
          );
        case LibrarySortOrder.progress:
          return progressOf(b).fraction.compareTo(progressOf(a).fraction);
        case LibrarySortOrder.duration:
          final aDur = progressAcrossParts(a, _books).total?.inMilliseconds;
          final bDur = progressAcrossParts(b, _books).total?.inMilliseconds;
          return (bDur ?? 0).compareTo(aDur ?? 0);
      }
    });

    return list;
  }

  Audiobook? get mostRecentInProgress {
    // A recording left behind when another one finished the book isn't
    // under way any more.
    final active =
        withOneRecording(_books)
            .where((b) => !b.isCompleted && b.lastPlayedAt != null)
            .toList()
          ..sort((a, b) => b.lastPlayedAt!.compareTo(a.lastPlayedAt!));
    if (active.isNotEmpty) return active.first;
    final withLastPlayed = _books.where((b) => b.lastPlayedAt != null).toList()
      ..sort((a, b) => b.lastPlayedAt!.compareTo(a.lastPlayedAt!));
    return withLastPlayed.isNotEmpty ? withLastPlayed.first : null;
  }

  Audiobook? findById(String id) {
    for (final book in _books) {
      if (book.id == id) return book;
    }
    return null;
  }

  Audiobook? findByWorkId(String workId) {
    final target = workId.trim();
    if (target.isEmpty) return null;
    for (final book in _books) {
      if (book.chapterMatch?.workId != target) continue;
      if (book.chapterMatch?.recordingId == null) return book;
      // Several recordings: the one being listened to.
      final files = recordingInUse(recordingsOf(book, _books));
      return files.firstWhere(
        (f) => !f.isCompleted && f.chapterMatch?.workId == target,
        orElse: () => files.first,
      );
    }
    return null;
  }

  Audiobook? findForBridge({String? bookId, String? workId, String? title}) {
    if (bookId != null && bookId.trim().isNotEmpty) {
      final byId = findById(bookId.trim());
      if (byId != null) return byId;
    }
    if (workId != null && workId.trim().isNotEmpty) {
      final byWork = findByWorkId(workId.trim());
      if (byWork != null) return byWork;
    }
    if (title != null && title.trim().isNotEmpty) {
      final normTarget = ChapterBookMatcher.normalize(title);
      if (normTarget.isNotEmpty) {
        for (final book in _books) {
          final normTitle = ChapterBookMatcher.normalize(book.displayTitle);
          if (normTitle == normTarget ||
              (normTitle.length >= 6 &&
                  normTarget.length >= 6 &&
                  (normTitle.contains(normTarget) ||
                      normTarget.contains(normTitle)))) {
            return book;
          }
        }
      }
    }
    return null;
  }

  Future<void> _pushBooksSnapshot() =>
      _bridge.updateBridgeSnapshots(booksJson: Audiobook.encodeList(_books));

  Future<void> init({
    bool autoScan = true,
    bool autoSyncChapter = true,
    bool allowChapterEmulator = false,
  }) async {
    _settings = await _storage.loadSettings();
    // Settings no longer offers the emulator: a phone left on it moves to
    // the real Chapter (Cloud).
    if (_settings.chapterMode == ChapterConnectionMode.devEmulator &&
        !allowChapterEmulator) {
      _settings = _settings.copyWith(
        chapterMode: ChapterConnectionMode.production,
      );
      await _storage.saveSettings(_settings);
    }
    _books = await _storage.loadAudiobooks();
    if (!_settings.missedChaptersRepaired) {
      _books = _books.map((b) => b.withMissedChaptersFinished()).toList();
      await _storage.saveAudiobooks(_books);
      _settings = _settings.copyWith(missedChaptersRepaired: true);
      await _storage.saveSettings(_settings);
    }
    _chapterBooks = await _storage.loadChapterBooks();
    _listeningOutbox = await _storage.loadListeningOutbox();
    _history = await _storage.loadListeningHistory();
    unawaited(_applyTelemetry());

    if (_settings.audiobooksFolderPath == null ||
        _settings.audiobooksFolderPath!.isEmpty) {
      final resolved = await _scanner.resolveDefaultFolder();
      _settings = _settings.copyWith(audiobooksFolderPath: resolved);
      await _storage.saveSettings(_settings);
    }

    if (_chapterBooks.isNotEmpty && _books.isNotEmpty) {
      _books = ChapterBookMatcher.applyMatches(_books, _chapterBooks);
    }

    _initialized = true;
    notifyListeners();
    unawaited(_pushBooksSnapshot());
    unawaited(refreshChapterAppAvailability());

    if (_settings.chapterMode != ChapterConnectionMode.disabled) {
      try {
        _chapterSession = await _chapterSync.currentSession(_settings);
        await _rememberUser();
        notifyListeners();
        // What was listened to without reaching Chapter goes first.
        if (_chapterSession != null) unawaited(flushListeningOutbox());
        // Signed in: fetch Chapter's books now, so audiobooks linked to
        // Google Drive appear without a trip to Settings.
        if (_chapterSession != null && autoSyncChapter) {
          unawaited(syncWithChapter());
        }
      } catch (_) {
        // Ignore startup session check errors until user opens sync.
      }
    }

    if (autoScan) {
      await scanLibrary(requestPermission: false);
    }
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  Future<void> setSortOrder(LibrarySortOrder order) async {
    if (_settings.sortOrder == order) return;
    _settings = _settings.copyWith(sortOrder: order);
    notifyListeners();
    await _storage.saveSettings(_settings);
  }

  void setFilter(LibraryFilter filter) {
    _filter = filter;
    notifyListeners();
  }

  Future<void> toggleGridView() async {
    _settings = _settings.copyWith(gridView: !_settings.gridView);
    await _storage.saveSettings(_settings);
    notifyListeners();
  }

  Future<void> _applyTelemetry() => telemetry.apply(
    analytics: _settings.analyticsConsent,
    crash: _settings.crashConsent,
  );

  Future<void> updateSettings(AppSettings updated) async {
    final consentChanged =
        updated.analyticsConsent != _settings.analyticsConsent ||
        updated.crashConsent != _settings.crashConsent;
    _settings = updated;
    if (consentChanged) unawaited(_applyTelemetry());
    await _storage.saveSettings(_settings);
    notifyListeners();
  }

  Future<void> setAudiobooksFolder(String path, {bool rescan = true}) async {
    _settings = _settings.copyWith(audiobooksFolderPath: path);
    await _storage.saveSettings(_settings);
    notifyListeners();
    if (rescan) {
      await scanLibrary(requestPermission: true);
    }
  }

  Future<void> resetToDefaultFolder() async {
    final defaultPath = await _scanner.resolveDefaultFolder();
    await setAudiobooksFolder(defaultPath);
  }

  Future<LibraryScanResult> scanLibrary({bool requestPermission = true}) async {
    _isScanning = true;
    _statusMessage = null;
    notifyListeners();

    final folder =
        _settings.audiobooksFolderPath ?? await _scanner.resolveDefaultFolder();

    final result = await _scanner.scanFolder(
      folderPath: folder,
      includeSubfolders: _settings.includeSubfolders,
      existingBooks: _books.where((b) => !b.isDrive).toList(),
      requestPermission: requestPermission,
    );

    _lastScanStatus = result.status;
    _statusMessage = result.message;

    if (result.status == FolderScanStatus.success) {
      // A scan takes a while: keep what was listened to (or reset) meanwhile.
      var scanned = [
        for (final book in result.books)
          switch (findById(book.id)) {
            final Audiobook now => book.withListeningOf(now),
            null => book,
          },
      ];
      if (_chapterBooks.isNotEmpty) {
        scanned = ChapterBookMatcher.applyMatches(scanned, _chapterBooks);
      }
      // Drive books aren't in the folder: they stay as they were.
      _books = [...scanned, ..._books.where((b) => b.isDrive)];
      await _storage.saveAudiobooks(_books);
      unawaited(_pushBooksSnapshot());
    }

    _isScanning = false;
    notifyListeners();
    return result;
  }

  /// Pulling a page down: what changed in Chapter, or its books when there
  /// are none here yet.
  Future<void> pullToRefresh() => _refreshNow().timeout(
    pullLimit,
    onTimeout: () {
      _reached(false);
    },
  );

  Future<void> _refreshNow() async {
    if (_books.isEmpty &&
        _chapterSession != null &&
        _settings.chapterMode != ChapterConnectionMode.disabled) {
      if (!_isSyncingChapter) await syncWithChapter();
      return;
    }
    await refreshProgress();
  }

  /// What changed in Chapter about the books already here
  /// (status, dates, rating, position). Finding new books is [syncLibrary].
  Future<void> refreshProgress() async {
    if (_chapterSession == null ||
        _settings.chapterMode == ChapterConnectionMode.disabled ||
        _isSyncingChapter) {
      return;
    }
    _chapterError = null;
    _isSyncingChapter = true;
    notifyListeners();
    try {
      // What was listened to here first, so it isn't read back as older.
      await flushListeningOutbox().timeout(_sendLimit);
      final progress = await _chapterSync
          .fetchProgress(_settings)
          .timeout(_progressLimit);
      _reached(true);
      ChapterBookDetails updated(ChapterBookDetails cb) {
        final p = progress[cb.workId];
        return p == null ? cb : _withQueuedDates(cb.withProgress(p));
      }

      _chapterBooks = _chapterBooks.map(updated).toList();
      final byWork = {for (final cb in _chapterBooks) cb.workId: cb};
      ChapterBookDetails refreshed(ChapterBookDetails match) {
        final id = match.recordingId;
        final book = id == null ? null : byWork[match.workId];
        return book != null && book.recordings.any((r) => r.id == id)
            ? book.forRecording(id)
            : updated(match);
      }

      _books = [
        for (final b in _books)
          b.chapterMatch == null
              ? b
              : withChapterProgress(
                  withReadOfChapter(
                    withoutRemovedDates(
                      b.copyWith(chapterMatch: refreshed(b.chapterMatch!)),
                      b.chapterMatch,
                    ),
                    b.chapterMatch,
                  ),
                  among: _books,
                  before: b.chapterMatch,
                ),
      ];
      await _storage.saveChapterBooks(_chapterBooks);
      await _storage.saveAudiobooks(_books);
      unawaited(_pushBooksSnapshot());
    } catch (e) {
      debugPrint('[ChapterSync] Refresh failed: $e');
      _reached(false);
      _chapterError = '$e';
    } finally {
      _isSyncingChapter = false;
      notifyListeners();
    }
  }

  /// The full sync, from Settings: Chapter's books (and their Drive
  /// audiobooks) when signed in, and the audiobooks folder when one is in
  /// use, without asking for storage access on a phone that only streams.
  Future<void> syncLibrary() async {
    // A streamed file may have been given chapters since it was last read.
    _chaptersTried.clear();
    _lengthsTried.clear();
    if (_chapterSession != null &&
        _settings.chapterMode != ChapterConnectionMode.disabled) {
      await syncWithChapter();
    }
    final usesFolder = _books.any((b) => !b.isDrive);
    await scanLibrary(requestPermission: usesFolder);
  }

  Future<void> updateBook(Audiobook updated, {bool persist = true}) async {
    final idx = _books.indexWhere((b) => b.id == updated.id);
    if (idx < 0) return;
    final dated = updated.datedAfter(_books[idx], DateTime.now());
    // A finished or restarted book has no half-heard chapters. Going back to
    // the first chapter is not a restart: the book is still being played.
    final startsOver =
        dated.isCompleted || (!dated.hasStarted && dated.lastPlayedAt == null);
    _books[idx] =
        startsOver &&
            (dated.chapterStops.isNotEmpty || dated.placeBeforeJump != null)
        ? dated.copyWith(chapterStops: const [], clearPlaceBeforeJump: true)
        : dated;
    notifyListeners();
    unawaited(_pushBooksSnapshot());
    if (persist) {
      await _storage.saveAudiobooks(_books);
    }
  }

  Future<void> updatePlaybackProgress(
    String bookId, {
    required Duration position,
    Duration? duration,
    double? speed,
    bool? isCompleted,
    List<int>? completedChapters,
    DateTime? lastPlayedAt,
    bool persist = true,
  }) async {
    final existing = findById(bookId);
    if (existing == null) return;
    final updated = existing.copyWith(
      position: position,
      duration: duration ?? existing.duration,
      playbackSpeed: speed ?? existing.playbackSpeed,
      isCompleted: isCompleted ?? existing.isCompleted,
      completedChapters: completedChapters ?? existing.completedChapters,
      lastPlayedAt: lastPlayedAt ?? existing.lastPlayedAt,
    );
    await updateBook(updated, persist: persist);
  }

  Future<void> updateChaptersCompleted(
    String bookId, {
    Iterable<int> add = const [],
    Iterable<int> remove = const [],
    Duration? position,
    bool? isCompleted,
    DateTime? lastPlayedAt,
  }) async {
    final existing = findById(bookId);
    if (existing == null || existing.chapters.isEmpty) return;
    final chapterCount = existing.chapters.length;
    final nextSet =
        (existing.isCompleted
                ? List<int>.generate(chapterCount, (i) => i)
                : existing.completedChapters.where(
                    (i) => i >= 0 && i < chapterCount,
                  ))
            .toSet();
    for (final index in add) {
      if (index >= 0 && index < chapterCount) {
        nextSet.add(index);
      }
    }
    for (final index in remove) {
      nextSet.remove(index);
    }
    final sorted = nextSet.toList()..sort();
    await updateBook(
      // Heard to the end, or put back: either way it starts over.
      existing
          .withoutChapterStops([...add, ...remove])
          .copyWith(
            completedChapters: sorted,
            position: position ?? existing.position,
            isCompleted: isCompleted ?? existing.isCompleted,
            lastPlayedAt: lastPlayedAt ?? existing.lastPlayedAt,
          ),
    );
  }

  Future<void> updateChapterCompleted(
    String bookId,
    int chapterIndex, {
    required bool completed,
    Duration? position,
    bool? isCompleted,
    DateTime? lastPlayedAt,
  }) => updateChaptersCompleted(
    bookId,
    add: completed ? [chapterIndex] : const [],
    remove: completed ? const [] : [chapterIndex],
    position: position,
    isCompleted: isCompleted,
    lastPlayedAt: lastPlayedAt,
  );

  /// [tellChapter] is off for all but one part of a book split across files:
  /// Chapter records one finished read, not one per file.
  Future<void> markBookFinished(
    String bookId, {
    bool tellChapter = true,
  }) async {
    final existing = findById(bookId);
    if (existing == null) return;
    final now = DateTime.now();
    final updated = existing.copyWith(
      position: existing.effectiveDuration ?? existing.position,
      isCompleted: true,
      completedChapters: List.generate(existing.chapters.length, (i) => i),
      lastPlayedAt: now,
    );
    await updateBook(updated);
    if (!tellChapter) return;
    unawaited(
      recordDirectSessionToChapter(
        book: updated,
        startedAt: now,
        endedAt: now,
        activeDurationSec: 0,
        startPosition: existing.position,
        endPosition: updated.position,
        isCompleted: true,
      ),
    );
  }

  /// Puts a book back to not started, here and (as Want to Read) in Chapter.
  /// [Audiobook.resetAt] keeps Chapter's older progress from restoring it.
  Future<void> markBookNotStarted(
    String bookId, {
    bool tellChapter = true,
  }) async {
    final existing = findById(bookId);
    if (existing == null) return;
    final now = DateTime.now();
    await updateBook(
      existing.copyWith(
        position: Duration.zero,
        isCompleted: false,
        completedChapters: const [],
        clearLastPlayedAt: true,
        resetAt: now,
      ),
    );
    final match = existing.chapterMatch;
    if (!tellChapter || match == null) return;
    await _tellChapterReset(existing.id, match.workId, deleteRead: false);
  }

  /// Deletes the latest read of [book] in Chapter. The phone's own part of it
  /// is put away with [markBookNotStarted].
  Future<void> deleteReadInChapter(Audiobook book) async {
    final workId = audioPartsOf(
      book,
      _books,
    ).map((p) => p.$2.chapterMatch?.workId).nonNulls.firstOrNull;
    if (workId == null) return;
    await _tellChapterReset(book.id, workId, deleteRead: true);
  }

  Future<void> _tellChapterReset(
    String bookId,
    String workId, {
    required bool deleteRead,
  }) async {
    if (_settings.chapterMode == ChapterConnectionMode.disabled) return;
    final now = DateTime.now();
    await _enqueueForChapter(
      ListeningSession(
        id: newUuidV7(now: now),
        eventId: newUuidV7(now: now),
        bookId: bookId,
        workId: workId,
        startedAt: now,
        endedAt: now,
        activeDurationSec: 0,
        startPositionSec: 0,
        endPositionSec: 0,
        markNotStarted: !deleteRead,
        deleteRead: deleteRead,
      ),
    );
  }

  Future<void> addBookmark(
    String bookId, {
    required Duration position,
    required String note,
  }) async {
    final existing = findById(bookId);
    if (existing == null) return;
    final bookmark = AudiobookBookmark(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      position: position,
      note: note.trim().isEmpty ? 'Bookmark' : note.trim(),
      createdAt: DateTime.now(),
    );
    final updatedBookmarks = [...existing.bookmarks, bookmark]
      ..sort((a, b) => a.position.compareTo(b.position));
    await updateBook(existing.copyWith(bookmarks: updatedBookmarks));
  }

  Future<void> removeBookmark(String bookId, String bookmarkId) async {
    final existing = findById(bookId);
    if (existing == null) return;
    final updatedBookmarks = existing.bookmarks
        .where((b) => b.id != bookmarkId)
        .toList();
    await updateBook(existing.copyWith(bookmarks: updatedBookmarks));
  }

  Future<void> linkBookToChapter(
    String bookId,
    ChapterBookDetails chapterBook,
  ) async {
    final existing = findById(bookId);
    if (existing == null) return;
    await updateBook(
      existing.copyWith(chapterMatch: chapterBook, chapterMatchManual: true),
    );
  }

  Future<void> unlinkChapterBook(String bookId) async {
    final existing = findById(bookId);
    if (existing == null) return;
    await updateBook(
      existing.copyWith(clearChapterMatch: true, chapterMatchManual: false),
    );
  }

  Future<void> refreshChapterAppAvailability() async {
    final pkg = await _bridge.getInstalledChapterPackage();
    if (pkg != _installedChapterPackage) {
      _installedChapterPackage = pkg;
      notifyListeners();
    }
  }

  /// Opens the Chapter app itself; false when it isn't installed.
  Future<bool> openChapter() => _bridge.openChapter();

  Future<bool> openInChapter(String workId) => _bridge.openInChapter(workId);

  Future<void> connectWithChapter() async {
    _chapterError = null;
    _chapterWarning = null;
    _isSyncingChapter = true;
    notifyListeners();

    try {
      final handoff = await _bridge.requestChapterAuth(
        packageName: _installedChapterPackage,
      );
      if (!handoff.installed) {
        _chapterError = 'Chapter app is not installed on this device.';
        _isSyncingChapter = false;
        notifyListeners();
        return;
      }
      if (handoff.error != null && handoff.error!.isNotEmpty) {
        // Chapter has no approval screen to show: signing in with the same
        // Google account links the two just as well.
        await signInChapterGoogle();
        return;
      }
      if (!handoff.approved) {
        _isSyncingChapter = false;
        notifyListeners();
        return;
      }

      if (handoff.mode == 'dev') {
        if (_settings.chapterMode == ChapterConnectionMode.disabled) {
          _settings = _settings.copyWith(
            chapterMode: ChapterConnectionMode.devEmulator,
          );
          await _storage.saveSettings(_settings);
        }
        await signInChapterEmulator();
        return;
      }

      if (_settings.chapterMode == ChapterConnectionMode.disabled) {
        _settings = _settings.copyWith(
          chapterMode: ChapterConnectionMode.production,
        );
        await _storage.saveSettings(_settings);
      }

      final existing = await _chapterSync.currentSession(_settings);
      if (existing != null &&
          (handoff.uid == null || existing.uid == handoff.uid)) {
        _chapterSession = existing;
        _settings = _settings.copyWith(
          chapterUserId: existing.uid,
          chapterUserEmail: existing.email ?? handoff.email,
        );
        await _storage.saveSettings(_settings);
        await syncWithChapter();
        return;
      }

      await signInChapterGoogle();
      if (_chapterSession != null &&
          handoff.uid != null &&
          _chapterSession!.uid != handoff.uid) {
        _chapterWarning =
            'Signed into Google as ${_chapterSession!.email ?? _chapterSession!.uid}, '
            'while Chapter is using ${handoff.email ?? handoff.uid}. '
            'Sign out and pick the matching Google account to share library progress.';
        notifyListeners();
      }
    } catch (e) {
      _chapterError = '$e';
      _isSyncingChapter = false;
      notifyListeners();
    }
  }

  /// Queues a finished listening session for Chapter and tries to write
  /// it (P39). Kept on disk until it's written, so listening offline or
  /// signed out reaches Chapter later; dropped if the book isn't on the
  /// reader's Chapter shelf. For a book in several files, the times are those
  /// in the whole book, and it is finished once every file is.
  Future<void> recordDirectSessionToChapter({
    required Audiobook book,
    required DateTime startedAt,
    required DateTime endedAt,
    required int activeDurationSec,
    required Duration startPosition,
    required Duration endPosition,
    required bool isCompleted,
    String? sessionId,
    bool stillListening = false,
  }) async {
    final match = book.chapterMatch;
    final place = PlaceInWholeBook(book, _books);
    final total = place.total?.inSeconds;
    final finished = isCompleted && place.othersFinished;
    int clampSec(Duration d) {
      final sec = d.inSeconds < 0 ? 0 : (place.heardElsewhere + d).inSeconds;
      return total != null && total > 0 && sec > total ? total : sec;
    }

    final session = ListeningSession(
      id: sessionId ?? newUuidV7(now: startedAt),
      eventId: newUuidV7(now: endedAt),
      bookId: book.id,
      workId: match?.workId ?? '',
      editionId: match?.audiobookEditionId,
      editionPublisher: match?.recordingId == null ? null : match?.publisher,
      startedAt: startedAt,
      endedAt: endedAt,
      activeDurationSec: activeDurationSec,
      startPositionSec: clampSec(startPosition),
      endPositionSec: clampSec(endPosition),
      totalDurationSec: total != null && total > 0 ? total : null,
      isCompleted: finished,
      stillListening: stillListening,
    );
    if (finished) telemetry.event('audiobook_finished');
    if (activeDurationSec > 0 && !stillListening) {
      telemetry.event('listening_session');
      _history.add(session);
      if (_history.length > _historyLimit) {
        _history.removeRange(0, _history.length - _historyLimit);
      }
      await _storage.saveListeningHistory(_history);
      notifyListeners();
    }
    if (match == null ||
        _settings.chapterMode == ChapterConnectionMode.disabled) {
      return;
    }
    await _enqueueForChapter(session);
  }

  Future<void> _enqueueForChapter(ListeningSession session) async {
    // A later word on the same listening says all the earlier ones did.
    _listeningOutbox.removeWhere((s) => s.stillListening && s.id == session.id);
    _listeningOutbox.add(session);
    if (_listeningOutbox.length > _outboxLimit) {
      _listeningOutbox.removeRange(0, _listeningOutbox.length - _outboxLimit);
    }
    await _storage.saveListeningOutbox(_listeningOutbox);
    notifyListeners();
    await flushListeningOutbox();
  }

  /// Writes queued sessions to Chapter, oldest first. Stops at the first
  /// failure (kept for the next try); drops sessions for books no longer on
  /// the reader's shelf.
  Future<void> flushListeningOutbox() {
    _sendAgain?.cancel();
    _sendAgain = null;
    if (_flushing case final sending?) {
      // What was just queued may have come too late for this round.
      _flushAgain = true;
      return sending;
    }
    return _flushing = _flushOutbox().whenComplete(() {
      _flushing = null;
      final again = _flushAgain && _sendAgain == null;
      _flushAgain = false;
      return again ? flushListeningOutbox() : null;
    });
  }

  bool _flushAgain = false;

  Future<void> _flushOutbox() async {
    if (_settings.chapterMode == ChapterConnectionMode.disabled) return;
    var changed = false;
    var failed = false;
    while (_listeningOutbox.isNotEmpty) {
      final next = _listeningOutbox.first;
      ListeningWriteResult result;
      try {
        result = await _chapterSync.writeListeningSession(_settings, next);
      } catch (e) {
        debugPrint('[ChapterSync] Listening write failed: $e');
        result = ListeningWriteResult.failed;
      }
      if (result == ListeningWriteResult.written ||
          result == ListeningWriteResult.notOnShelf) {
        // By id: a later word may have taken its place meanwhile.
        _listeningOutbox.removeWhere((s) => s.eventId == next.eventId);
        _failedSends = 0;
        _reached(true);
        if (result == ListeningWriteResult.written) _statusSent(next);
        changed = true;
        continue;
      }
      if (result == ListeningWriteResult.failed) {
        final i = _listeningOutbox.indexWhere((s) => s.eventId == next.eventId);
        if (i >= 0) _listeningOutbox[i] = next.withAttempt();
        failed = true;
        _reached(false);
        changed = true;
      }
      break;
    }
    if (failed && !_disposed) _sendAgainLater();
    if (changed) {
      await _storage.saveListeningOutbox(_listeningOutbox);
      await _storage.saveAudiobooks(_books);
      notifyListeners();
    }
  }

  /// Tries again by itself: after 15 seconds, then less and less often, at
  /// least every five minutes.
  void _sendAgainLater() {
    final seconds = 15 * (1 << _failedSends.clamp(0, 5));
    _failedSends++;
    _sendAgain = Timer(
      Duration(seconds: seconds.clamp(15, 300)),
      () => unawaited(flushListeningOutbox()),
    );
  }

  void _reached(bool chapter) {
    if (_disposed || _chapterUnreachable == !chapter) return;
    _chapterUnreachable = !chapter;
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _sendAgain?.cancel();
    super.dispose();
  }

  Future<void> signInChapterEmulator() async {
    _chapterError = null;
    _isSyncingChapter = true;
    notifyListeners();
    try {
      _chapterSession = await _chapterSync.signInEmulatorTestAccount(_settings);
      _settings = _settings.copyWith(
        chapterUserId: _chapterSession?.uid,
        chapterUserEmail: _chapterSession?.email,
      );
      await _storage.saveSettings(_settings);
      await syncWithChapter();
    } catch (e, st) {
      debugPrint('[ChapterSync] Emulator sign-in failed: $e\n$st');
      _chapterError = '$e';
      _isSyncingChapter = false;
      notifyListeners();
    }
  }

  Future<void> signInChapterGoogle() async {
    _chapterError = null;
    _isSyncingChapter = true;
    notifyListeners();
    try {
      // Signing in is always to the real Chapter (Cloud).
      if (_settings.chapterMode != ChapterConnectionMode.production) {
        _settings = _settings.copyWith(
          chapterMode: ChapterConnectionMode.production,
        );
        await _storage.saveSettings(_settings);
      }
      _chapterSession = await _chapterSync.signInWithGoogle(_settings);
      _settings = _settings.copyWith(
        chapterUserId: _chapterSession?.uid,
        chapterUserEmail: _chapterSession?.email,
      );
      await _storage.saveSettings(_settings);
      await syncWithChapter();
    } catch (e, st) {
      debugPrint('[ChapterSync] Google sign-in failed: $e\n$st');
      _chapterError = '$e';
      _isSyncingChapter = false;
      notifyListeners();
    }
  }

  Future<void> signOutChapter() async {
    await _chapterSync.signOut(_settings);
    _chapterSession = null;
    _settings = _settings.copyWith(clearChapterUser: true);
    await _storage.saveSettings(_settings);
    notifyListeners();
  }

  /// Keeps the signed-in reader's name and photo for when Prologue opens
  /// without a connection.
  Future<void> _rememberUser() async {
    final session = _chapterSession;
    if (session == null) return;
    if (session.uid == _settings.chapterUserId &&
        (session.email ?? _settings.chapterUserEmail) ==
            _settings.chapterUserEmail &&
        (session.displayName ?? _settings.chapterUserName) ==
            _settings.chapterUserName &&
        (session.photoUrl ?? _settings.chapterPhotoUrl) ==
            _settings.chapterPhotoUrl) {
      return;
    }
    _settings = _settings.copyWith(
      chapterUserId: session.uid,
      chapterUserEmail: session.email,
      chapterUserName: session.displayName,
      chapterPhotoUrl: session.photoUrl,
    );
    await _storage.saveSettings(_settings);
  }

  DateTime? _lastResumeSync;

  /// [syncWithChapter] when the app comes back to the foreground, at most
  /// once a minute, and only when signed in to Chapter.
  Future<void> syncOnResume({DateTime? now}) async {
    final at = now ?? DateTime.now();
    if (_chapterSession == null ||
        _settings.chapterMode == ChapterConnectionMode.disabled ||
        _isSyncingChapter) {
      return;
    }
    final last = _lastResumeSync;
    if (last != null && at.difference(last) < const Duration(minutes: 1)) {
      return;
    }
    _lastResumeSync = at;
    await syncWithChapter();
  }

  Future<void> syncWithChapter() async {
    if (_settings.chapterMode == ChapterConnectionMode.disabled) {
      _chapterError = 'Enable Chapter integration first.';
      notifyListeners();
      return;
    }

    _chapterError = null;
    _chapterWarning = null;
    _isSyncingChapter = true;
    notifyListeners();

    try {
      _chapterSession ??= await _chapterSync.currentSession(_settings);
      await _rememberUser();
      // What was listened to here first, so it isn't read back as older.
      await flushListeningOutbox().timeout(_sendLimit);
      final fetched =
          (await _chapterSync.fetchLibrary(_settings).timeout(_fetchLimit))
              .map(_withQueuedDates)
              .toList();
      _reached(true);
      _chapterWarning = _chapterSync.lastSyncWarning;
      _chapterBooks = fetched;
      await _storage.saveChapterBooks(fetched);
      final before = {for (final b in _books) b.id: b.chapterMatch};

      // Books Chapter's admin site links to Google Drive files. When the
      // catalogue couldn't be read, none are dropped.
      final drive = reconcileDriveBooks(
        chapterBooks: fetched,
        existing: _books,
        complete: _chapterWarning == null,
      );
      for (final gone in drive.removed) {
        unawaited(_driveDownloads.delete(gone.filePath));
      }
      _books = [..._books.where((b) => !b.isDrive), ...drive.books];

      if (_books.isNotEmpty) {
        var matched = [
          for (final b in ChapterBookMatcher.applyMatches(_books, fetched))
            withReadOfChapter(
              withoutRemovedDates(b, before[b.id]),
              before[b.id],
            ),
        ];
        // Pull newer audiobook progress from Chapter when available.
        matched = [
          for (final b in matched)
            withChapterProgress(b, among: matched, before: before[b.id]),
        ];
        _books = matched;
        await _storage.saveAudiobooks(_books);
        unawaited(_pushBooksSnapshot());
      }
    } catch (e, st) {
      debugPrint('[ChapterSync] Sync failed: $e\n$st');
      _reached(false);
      _chapterError = '$e';
    } finally {
      _isSyncingChapter = false;
      notifyListeners();
    }
    unawaited(readDriveChapters());
  }

  /// Drive files whose chapters were looked for since the app started.
  final _chaptersTried = <String>{};
  final _chaptersReading = <String, Future<void>>{};
  Future<void>? _readingChapters;

  /// Whether Drive book [bookId]'s chapters are still to be read from Drive.
  bool chaptersPending(String bookId) {
    final book = findById(bookId);
    return book != null &&
        book.isDrive &&
        book.chapters.isEmpty &&
        !_chaptersTried.contains(book.driveFileId);
  }

  /// Reads the chapters of streamed Drive books that have none yet, one book
  /// at a time, from the parts of each file that hold them. A file is tried
  /// once per app start, so one without chapters isn't read again and again.
  Future<void> readDriveChapters() => _readingChapters ??= _readDriveChapters()
      .whenComplete(() => _readingChapters = null);

  /// Files whose length was looked for: once per app start, as chapters.
  final _lengthsTried = <String>{};

  /// Reads how long each file of the streamed books in several files is.
  /// Chapter only knows the length of the whole recording.
  Future<void> readPartLengths() async {
    while (true) {
      final book = _books
          .where(
            (b) =>
                b.isDrive &&
                b.duration == null &&
                b.chapterMatch != null &&
                b.chapterMatch!.driveFileIds.length > 1 &&
                !_lengthsTried.contains(b.driveFileId),
          )
          .firstOrNull;
      if (book == null) return;
      _lengthsTried.add(book.driveFileId!);
      try {
        final length = await _driveDownloads.readLength(book.driveFileId!);
        final current = findById(book.id);
        if (length != null && current != null && current.duration == null) {
          await updateBook(current.copyWith(duration: length));
        }
      } catch (e) {
        debugPrint('[Drive] Could not read a length: $e');
      }
    }
  }

  Future<void> _readDriveChapters() async {
    await readPartLengths();
    while (true) {
      final book = _books
          .where(
            (b) =>
                chaptersPending(b.id) &&
                !_chaptersReading.containsKey(b.driveFileId),
          )
          .firstOrNull;
      if (book == null) return;
      await readChaptersOf(book.id);
    }
  }

  /// Reads Drive book [bookId]'s chapters now, ahead of the others: for the
  /// book being looked at. Does nothing when they're read or being read.
  Future<void> readChaptersOf(String bookId) {
    final book = findById(bookId);
    if (book == null || !chaptersPending(bookId)) return Future.value();
    final fileId = book.driveFileId!;
    return _chaptersReading[fileId] ??= () async {
      try {
        final chapters = await _driveDownloads.readChapters(fileId);
        final current = findById(bookId);
        if (chapters.isNotEmpty &&
            current != null &&
            current.chapters.isEmpty) {
          await updateBook(current.withChapters(chapters));
        }
      } catch (e) {
        debugPrint('[Drive] Could not read chapters of $fileId: $e');
      }
      _chaptersTried.add(fileId);
      _chaptersReading.remove(fileId);
      notifyListeners();
    }();
  }

  /// [book] with Chapter's audiobook progress when it's newer and further on
  /// than the position here: the same time (4 h 37 min), on any edition.
  /// [among] holds the other files of a book split across several.
  @visibleForTesting
  static Audiobook withChapterProgress(
    Audiobook book, {
    Iterable<Audiobook> among = const [],
    ChapterBookDetails? before,
  }) {
    final cb = book.chapterMatch;
    if (cb == null || book.isCompleted) return book;
    // Read in Chapter finishes one recording: the main one, unless the
    // reader has listened to another.
    final readHere =
        cb.recordingId == null ||
        cb.isMainRecording &&
            !recordingsOf(
              book,
              among,
            ).skip(1).any((r) => r.any((f) => f.hasStarted));
    // Marked read in Chapter since [before], after the last listen here:
    // finished, wherever that listen had got to.
    final playedAt = book.lastPlayedAt;
    if (readHere &&
        before != null &&
        before.workId == cb.workId &&
        before.readingStatus != 'read' &&
        cb.readingStatus == 'read' &&
        playedAt != null &&
        (cb.statusChangedAt?.isAfter(playedAt) ?? false)) {
      return book.copyWith(
        position: book.effectiveDuration ?? book.position,
        isCompleted: true,
        completedChapters: List.generate(book.chapters.length, (i) => i),
        clearPlaceBeforeJump: true,
      );
    }
    Audiobook finishedIfAtEnd(Audiobook b) =>
        _finishedIfAtEnd(b, readCounts: readHere);
    final recordedAt = cb.audioProgressRecordedAt;
    // Finished in Chapter after its last saved place, and not started here:
    // that place is no longer where the reader is.
    final changedAt = cb.statusChangedAt;
    if (!book.isInProgress &&
        changedAt != null &&
        !(recordedAt?.isAfter(changedAt) ?? false)) {
      final done = finishedIfAtEnd(book);
      if (done.isCompleted) return done;
    }
    final resetAt = book.resetAt;
    final beforeReset =
        recordedAt != null && resetAt != null && !recordedAt.isAfter(resetAt);
    if (recordedAt == null || cb.audioProgressSec == null || beforeReset) {
      return finishedIfAtEnd(book);
    }
    // The same time in this file as logged in Chapter, kept within it.
    final length = book.effectiveDuration;
    final place = PlaceInWholeBook(book, among);
    final inWhole = Duration(seconds: cb.audioProgressSec!);
    final logged = inWhole - place.before;
    // Our own report of how much was heard: not a place to move to.
    final heard = place.heardElsewhere + book.heardAt(book.position);
    if ((inWhole - heard).abs() < const Duration(seconds: 2) ||
        logged <= Duration.zero) {
      return finishedIfAtEnd(book);
    }
    // Listened on into a later file: this one is done.
    if (!place.isLast && length != null && logged > length) {
      return book.copyWith(
        position: length,
        isCompleted: true,
        completedChapters: List.generate(book.chapters.length, (i) => i),
        lastPlayedAt: recordedAt,
        clearPlaceBeforeJump: true,
      );
    }
    final remotePos =
        length != null && length > Duration.zero && logged > length
        ? length
        : logged;
    final remoteNewer =
        book.lastPlayedAt == null || recordedAt.isAfter(book.lastPlayedAt!);
    // Taken from Chapter before (its time is Chapter's), or newer and
    // further on: listened up to there elsewhere.
    final fromChapter = book.lastPlayedAt == recordedAt;
    if ((remoteNewer && remotePos > book.position) || fromChapter) {
      final pos = fromChapter && !remoteNewer ? book.position : remotePos;
      // The chapters before it are finished, so time left counts from
      // there, not from the start.
      final before = book.chapters.isEmpty
          ? const <int>[]
          : List<int>.generate(book.chapterIndexAt(pos), (i) => i);
      return finishedIfAtEnd(
        book.copyWith(
          position: pos,
          lastPlayedAt: recordedAt,
          clearPlaceBeforeJump: !fromChapter,
          completedChapters: {...book.completedChapters, ...before}.toList()
            ..sort(),
        ),
      );
    }
    return finishedIfAtEnd(book);
  }

  /// [book] marked finished when Chapter has it as read, or when its
  /// position is at its end, as when Chapter's progress is a listen that
  /// reached the last minute.
  static Audiobook _finishedIfAtEnd(Audiobook book, {bool readCounts = true}) {
    if (book.isCompleted) return book;
    // Read in Chapter and not being listened to here: finished. A listen
    // in progress here (a re-listen) is left alone.
    final length = book.effectiveDuration;
    final atEnd =
        length != null &&
        length > Duration.zero &&
        (book.placeBeforeJump ?? book.position) >=
            length - const Duration(minutes: 1);
    final match = book.chapterMatch;
    final resetAt = book.resetAt;
    final readBeforeReset =
        resetAt != null && !(match?.statusChangedAt?.isAfter(resetAt) ?? false);
    if (readCounts &&
        match?.readingStatus?.toLowerCase() == 'read' &&
        !readBeforeReset &&
        (!book.isInProgress || atEnd)) {
      return book.copyWith(isCompleted: true);
    }
    if (!atEnd) return book;
    // At its end: finished, unless a chapter isn't (the reader's rule).
    if (book.chapters.isNotEmpty &&
        book.completedChapters.toSet().length < book.chapters.length) {
      return book;
    }
    return book.copyWith(isCompleted: true);
  }

  /// Saves Drive book [bookId] on the phone for offline listening, then
  /// reads its length and chapters from the file.
  Future<void> downloadBook(String bookId) async {
    final book = findById(bookId);
    if (book == null || !book.isDrive || book.isDownloaded) return;
    if (_downloads.containsKey(bookId)) return;
    _downloadError = null;
    _downloads[bookId] = null;
    notifyListeners();
    var lastShown = -1;
    try {
      final path = await _driveDownloads.download(
        book.driveFileId!,
        onProgress: (fraction) {
          // A redraw per percent, not per chunk.
          final percent = fraction == null ? -1 : (fraction * 100).floor();
          if (percent == lastShown) return;
          lastShown = percent;
          _downloads[bookId] = fraction;
          notifyListeners();
        },
      );
      if (path == null) return; // Cancelled.
      final current = findById(bookId);
      if (current == null) {
        await _driveDownloads.delete(path);
        return;
      }
      var updated = current.copyWith(
        filePath: path,
        fileSizeBytes: await File(path).length(),
      );
      try {
        final tags = await _scanner.metadataExtractor.extractFromFile(
          File(path),
        );
        updated = updated.copyWith(
          duration: tags.duration,
          bitrate: tags.bitrate,
          sampleRate: tags.sampleRate,
          coverPath: tags.coverPath,
        );
        if (tags.chapters.isNotEmpty) {
          updated = updated.withChapters(tags.chapters);
        }
      } catch (e) {
        debugPrint('[Drive] Could not read tags of $bookId: $e');
      }
      await updateBook(updated);
    } catch (e) {
      debugPrint('[Drive] Download of $bookId failed: $e');
      _downloadError = '$e';
      _downloadErrorBook = bookId;
    } finally {
      _downloads.remove(bookId);
      notifyListeners();
    }
  }

  /// Stops Drive book [bookId]'s download.
  void cancelDownload(String bookId) {
    final book = findById(bookId);
    if (book?.driveFileId != null) _driveDownloads.cancel(book!.driveFileId!);
  }

  /// Deletes Drive book [bookId]'s saved copy; it streams again.
  Future<void> removeDownload(String bookId) async {
    final book = findById(bookId);
    if (book == null || !book.isDownloaded) return;
    await _driveDownloads.delete(book.filePath);
    await updateBook(
      Audiobook.fromJson({
        ...book.toJson(),
        'filePath': '',
        'fileSizeBytes': 0,
      }),
    );
  }
}
