import 'dart:async';
import 'dart:io';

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

class LibraryController extends ChangeNotifier {
  LibraryController({
    required this._storage,
    required this._scanner,
    required this._chapterSync,
    PrologueBridgeService? bridge,
    DriveDownloadService? driveDownloads,
  }) : _bridge = bridge ?? PrologueBridgeService(),
       _driveDownloads = driveDownloads ?? DriveDownloadService();

  final LocalStorageService _storage;
  final LibraryScannerService _scanner;
  final ChapterSyncService _chapterSync;
  final PrologueBridgeService _bridge;
  final DriveDownloadService _driveDownloads;

  /// Drive books downloading now: book id → fraction done (null: unknown).
  final Map<String, double?> _downloads = {};
  String? _downloadError;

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
  bool get isScanning => _isScanning;
  bool get isSyncingChapter => _isSyncingChapter;
  FolderScanStatus? get lastScanStatus => _lastScanStatus;
  String? get statusMessage => _statusMessage;
  String? get chapterError => _chapterError;
  String? get chapterWarning => _chapterWarning;
  ChapterSessionInfo? get chapterSession => _chapterSession;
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

  /// [book]'s progress across every part of the book it belongs to.
  BookProgress progressOf(Audiobook book) => progressAcrossParts(book, _books);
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
          final aDur = a.effectiveDuration?.inMilliseconds ?? 0;
          final bDur = b.effectiveDuration?.inMilliseconds ?? 0;
          return bDur.compareTo(aDur);
      }
    });

    return list;
  }

  Audiobook? get mostRecentInProgress {
    final active =
        _books.where((b) => !b.isCompleted && b.lastPlayedAt != null).toList()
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
      if (book.chapterMatch?.workId == target) return book;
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
    _chapterBooks = await _storage.loadChapterBooks();
    _listeningOutbox = await _storage.loadListeningOutbox();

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
        notifyListeners();
        // Signed in: fetch Chapter's books now, so audiobooks linked to
        // Google Drive appear without a trip to Settings.
        if (_chapterSession != null && autoSyncChapter) {
          unawaited(syncWithChapter());
        } else if (_chapterSession != null) {
          unawaited(flushListeningOutbox());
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

  Future<void> updateSettings(AppSettings updated) async {
    _settings = updated;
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
      var scanned = result.books;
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

  /// Pull to refresh: Chapter's books (and their Drive audiobooks) when
  /// signed in, and the audiobooks folder when one is in use, without
  /// asking for storage access on a phone that only streams.
  Future<void> refreshLibrary() async {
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
    _books[idx] = updated;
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
      existing.copyWith(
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

  Future<void> markBookFinished(String bookId) async {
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

  Future<void> markBookNotStarted(String bookId) async {
    final existing = findById(bookId);
    if (existing == null) return;
    await updateBook(
      existing.copyWith(
        position: Duration.zero,
        isCompleted: false,
        completedChapters: const [],
        clearLastPlayedAt: true,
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
      if (!handoff.approved) {
        if (handoff.error != null && handoff.error!.isNotEmpty) {
          _chapterError = handoff.error;
        }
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
  /// reader's Chapter shelf.
  Future<void> recordDirectSessionToChapter({
    required Audiobook book,
    required DateTime startedAt,
    required DateTime endedAt,
    required int activeDurationSec,
    required Duration startPosition,
    required Duration endPosition,
    required bool isCompleted,
  }) async {
    if (_settings.chapterMode == ChapterConnectionMode.disabled) return;
    final match = book.chapterMatch;
    if (match == null) return;
    final total = book.effectiveDuration?.inSeconds;
    int clampSec(Duration d) {
      final sec = d.inSeconds < 0 ? 0 : d.inSeconds;
      return total != null && total > 0 && sec > total ? total : sec;
    }

    _listeningOutbox.add(
      ListeningSession(
        id: newUuidV7(now: startedAt),
        eventId: newUuidV7(now: endedAt),
        bookId: book.id,
        workId: match.workId,
        editionId: match.audiobookEditionId,
        startedAt: startedAt,
        endedAt: endedAt,
        activeDurationSec: activeDurationSec,
        startPositionSec: clampSec(startPosition),
        endPositionSec: clampSec(endPosition),
        totalDurationSec: total != null && total > 0 ? total : null,
        isCompleted: isCompleted,
      ),
    );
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
    return _flushing ??= _flushOutbox().whenComplete(() => _flushing = null);
  }

  Future<void> _flushOutbox() async {
    if (_settings.chapterMode == ChapterConnectionMode.disabled) return;
    var changed = false;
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
        _listeningOutbox.removeAt(0);
        changed = true;
        continue;
      }
      if (result == ListeningWriteResult.failed) {
        _listeningOutbox[0] = next.withAttempt();
        changed = true;
      }
      break;
    }
    if (changed) {
      await _storage.saveListeningOutbox(_listeningOutbox);
      notifyListeners();
    }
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
      final fetched = await _chapterSync.fetchLibrary(_settings);
      _chapterWarning = _chapterSync.lastSyncWarning;
      _chapterBooks = fetched;
      await _storage.saveChapterBooks(fetched);
      await flushListeningOutbox();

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
        var matched = ChapterBookMatcher.applyMatches(_books, fetched);
        // Pull newer audiobook progress from Chapter when available.
        matched = matched.map(withChapterProgress).toList();
        _books = matched;
        await _storage.saveAudiobooks(_books);
        unawaited(_pushBooksSnapshot());
      }
    } catch (e, st) {
      debugPrint('[ChapterSync] Sync failed: $e\n$st');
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

  Future<void> _readDriveChapters() async {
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
          await updateBook(current.copyWith(chapters: chapters));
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
  @visibleForTesting
  static Audiobook withChapterProgress(Audiobook book) {
    final cb = book.chapterMatch;
    if (cb == null || book.isCompleted) return book;
    final recordedAt = cb.audioProgressRecordedAt;
    if (recordedAt == null || cb.audioProgressSec == null) {
      return _finishedIfAtEnd(book);
    }
    // The same time in this file as logged in Chapter, kept within it.
    final length = book.effectiveDuration;
    final logged = Duration(seconds: cb.audioProgressSec!);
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
      return _finishedIfAtEnd(
        book.copyWith(
          position: pos,
          lastPlayedAt: recordedAt,
          completedChapters: {...book.completedChapters, ...before}.toList()
            ..sort(),
        ),
      );
    }
    return _finishedIfAtEnd(book);
  }

  /// [book] marked finished when Chapter has it as read, or when its
  /// position is at its end, as when Chapter's progress is a listen that
  /// reached the last minute.
  static Audiobook _finishedIfAtEnd(Audiobook book) {
    if (book.isCompleted) return book;
    // Read in Chapter and not being listened to here: finished. A listen
    // in progress here (a re-listen) is left alone.
    final length = book.effectiveDuration;
    final atEnd =
        length != null &&
        length > Duration.zero &&
        book.position >= length - const Duration(minutes: 1);
    if (book.chapterMatch?.readingStatus?.toLowerCase() == 'read' &&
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
          chapters: tags.chapters.isNotEmpty ? tags.chapters : null,
          bitrate: tags.bitrate,
          sampleRate: tags.sampleRate,
          coverPath: tags.coverPath,
        );
      } catch (e) {
        debugPrint('[Drive] Could not read tags of $bookId: $e');
      }
      await updateBook(updated);
    } catch (e) {
      debugPrint('[Drive] Download of $bookId failed: $e');
      _downloadError = '$e';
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
