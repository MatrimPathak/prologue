import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import '../models/audiobook.dart';
import '../services/chapter_sync_service.dart';
import '../services/library_scanner_service.dart';
import '../services/storage_service.dart';

class LibraryController extends ChangeNotifier {
  LibraryController({
    required this._storage,
    required this._scanner,
    required this._chapterSync,
  });

  final LocalStorageService _storage;
  final LibraryScannerService _scanner;
  final ChapterSyncService _chapterSync;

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

  String _searchQuery = '';
  LibraryFilter _filter = LibraryFilter.all;

  bool get initialized => _initialized;
  bool get isScanning => _isScanning;
  bool get isSyncingChapter => _isSyncingChapter;
  FolderScanStatus? get lastScanStatus => _lastScanStatus;
  String? get statusMessage => _statusMessage;
  String? get chapterError => _chapterError;
  String? get chapterWarning => _chapterWarning;
  ChapterSessionInfo? get chapterSession => _chapterSession;

  AppSettings get settings => _settings;
  List<Audiobook> get allBooks => List.unmodifiable(_books);
  List<ChapterBookDetails> get chapterBooks => List.unmodifiable(_chapterBooks);

  String get searchQuery => _searchQuery;
  LibrarySortOrder get sortOrder => _settings.sortOrder;
  LibraryFilter get filter => _filter;

  int get matchedChapterCount =>
      _books.where((b) => b.chapterMatch != null).length;

  List<Audiobook> get visibleBooks {
    Iterable<Audiobook> items = _books;

    switch (_filter) {
      case LibraryFilter.all:
        break;
      case LibraryFilter.listening:
        items = items.where(
          (b) => !b.isCompleted && b.position > const Duration(seconds: 1),
        );
      case LibraryFilter.unstarted:
        items = items.where(
          (b) => !b.isCompleted && b.position <= const Duration(seconds: 1),
        );
      case LibraryFilter.completed:
        items = items.where((b) => b.isCompleted);
    }

    final q = _searchQuery.trim().toLowerCase();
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
          return b.progress.compareTo(a.progress);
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

  Future<void> init({bool autoScan = true}) async {
    _settings = await _storage.loadSettings();
    _books = await _storage.loadAudiobooks();
    _chapterBooks = await _storage.loadChapterBooks();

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

    if (_settings.chapterMode != ChapterConnectionMode.disabled) {
      try {
        _chapterSession = await _chapterSync.currentSession(_settings);
        notifyListeners();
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
      existingBooks: _books,
      requestPermission: requestPermission,
    );

    _lastScanStatus = result.status;
    _statusMessage = result.message;

    if (result.status == FolderScanStatus.success) {
      var scanned = result.books;
      if (_chapterBooks.isNotEmpty) {
        scanned = ChapterBookMatcher.applyMatches(scanned, _chapterBooks);
      }
      _books = scanned;
      await _storage.saveAudiobooks(_books);
    }

    _isScanning = false;
    notifyListeners();
    return result;
  }

  Future<void> updateBook(Audiobook updated, {bool persist = true}) async {
    final idx = _books.indexWhere((b) => b.id == updated.id);
    if (idx < 0) return;
    _books[idx] = updated;
    notifyListeners();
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
    await updateBook(
      existing.copyWith(
        position: existing.effectiveDuration ?? existing.position,
        isCompleted: true,
        completedChapters: List.generate(existing.chapters.length, (i) => i),
        lastPlayedAt: DateTime.now(),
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

      if (_books.isNotEmpty) {
        _books = ChapterBookMatcher.applyMatches(_books, fetched);
        await _storage.saveAudiobooks(_books);
      }
    } catch (e, st) {
      debugPrint('[ChapterSync] Sync failed: $e\n$st');
      _chapterError = '$e';
    } finally {
      _isSyncingChapter = false;
      notifyListeners();
    }
  }
}
