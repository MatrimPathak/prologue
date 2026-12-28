import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpException, SocketException;

import 'package:flutter/foundation.dart';

import '../models/audio_parts.dart';
import '../models/audiobook.dart';
import '../services/audio_player_service.dart';
import '../services/drive_audio_service.dart' show DriveFileUnavailable;
import 'library_controller.dart';

class PlayerController extends ChangeNotifier {
  PlayerController({
    required this._engine,
    required this._library,
    @visibleForTesting DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _engine.configureNotificationCallbacks(
      onRewind: () => skipBackward(),
      onFastForward: () => skipForward(),
      onSkipToPrevious: () => hasChapters ? previousChapter() : skipBackward(),
      onSkipToNext: () => hasChapters ? nextChapter() : skipForward(),
      onSeekAbsolute: seekTo,
    );
    _engine.configureBridgeCallbacks(
      onPlayFromMediaId: _handleBridgePlayFromMediaId,
      onBridgeCommand: _handleBridgeCommand,
    );
    _library.addListener(_onLibraryChanged);
    _bindStreams();
  }

  final AudiobookPlayerEngine _engine;
  final LibraryController _library;

  /// Times listening sessions; tests pass their own.
  final DateTime Function() _clock;

  String? _currentBookId;
  String? _loadedBookId;
  int _openRequestId = 0;
  bool _isPlayerOpen = false;
  Duration _position = Duration.zero;
  Duration? _duration;
  bool _isPlaying = false;
  bool _isLoading = false;
  double _speed = 1.0;
  String? _errorMessage;

  Timer? _sleepTimer;
  DateTime? _sleepEndsAt;
  bool _sleepAtEndOfBook = false;
  bool _sleepAtEndOfChapter = false;
  int? _playingChapterIndex;
  bool _handlingChapterBoundary = false;

  DateTime _lastPersistedAt = DateTime.fromMillisecondsSinceEpoch(0);
  final List<StreamSubscription<dynamic>> _subs = [];

  // Direct listening session tracking for automatic Chapter stats/progress sync.
  String? _sessionBookId;
  DateTime? _sessionStartedAt;
  Duration _sessionStartPosition = Duration.zero;
  DateTime? _activeSegmentStartedAt;
  int _accumulatedActiveMs = 0;
  bool _managedByExternalReadingMode = false;

  String? get currentBookId => _currentBookId;
  bool get isPlayerOpen => _isPlayerOpen;
  Audiobook? get currentBook =>
      _currentBookId == null ? null : _library.findById(_currentBookId!);

  void setPlayerOpen(bool value) {
    _isPlayerOpen = value;
  }

  Duration get position => _position;
  Duration? get duration => _duration ?? currentBook?.effectiveDuration;
  bool get isPlaying => _isPlaying;
  double get speed => _speed;
  String? get errorMessage => _errorMessage;

  bool get hasChapters => currentBook?.chapters.isNotEmpty ?? false;
  bool get chapterViewEnabled =>
      hasChapters && _library.settings.chapterViewEnabled;
  bool get pauseAfterChapter => _library.settings.pauseAfterChapter;

  /// Whether the current book's audio is being opened (for a streamed
  /// book, fetched) and isn't ready to play yet.
  bool get isLoading => _isLoading;

  int get currentChapterIndex {
    final book = currentBook;
    if (book == null || book.chapters.isEmpty) return -1;
    return book.chapterIndexAt(_position);
  }

  AudiobookChapter? get currentChapter {
    final book = currentBook;
    final idx = currentChapterIndex;
    if (book == null || idx < 0 || idx >= book.chapters.length) return null;
    return book.chapters[idx];
  }

  Duration get chapterStart {
    final book = currentBook;
    final idx = currentChapterIndex;
    if (book == null || idx < 0) return Duration.zero;
    final (start, _) = book.chapterRangeAt(idx, duration);
    return start;
  }

  Duration get chapterEnd {
    final book = currentBook;
    final idx = currentChapterIndex;
    if (book == null || idx < 0) return duration ?? Duration.zero;
    final (_, end) = book.chapterRangeAt(idx, duration);
    return end;
  }

  Duration get chapterDuration {
    final diff = chapterEnd - chapterStart;
    return diff.isNegative ? Duration.zero : diff;
  }

  Duration get chapterPosition {
    final rel = _position - chapterStart;
    if (rel.isNegative) return Duration.zero;
    final maxDur = chapterDuration;
    return rel > maxDur ? maxDur : rel;
  }

  bool get hasSleepTimer =>
      _sleepEndsAt != null || _sleepAtEndOfBook || _sleepAtEndOfChapter;
  bool get sleepAtEndOfBook => _sleepAtEndOfBook;
  bool get sleepAtEndOfChapter => _sleepAtEndOfChapter;

  Duration? get sleepRemaining {
    if (_sleepEndsAt == null) return null;
    final rem = _sleepEndsAt!.difference(DateTime.now());
    return rem.isNegative ? Duration.zero : rem;
  }

  void _bindStreams() {
    _subs.add(
      _engine.positionStream.listen((pos) {
        _position = pos;
        unawaited(_checkChapterBoundary(pos));
        notifyListeners();
        _maybePersistPosition(pos);
      }),
    );

    _subs.add(
      _engine.durationStream.listen((dur) {
        if (dur != null && dur > Duration.zero) {
          _duration = dur;
          final bookId = _currentBookId;
          if (bookId != null) {
            unawaited(
              _library.updatePlaybackProgress(
                bookId,
                position: _position,
                duration: dur,
                persist: false,
              ),
            );
          }
          _syncNotificationChapterState();
          notifyListeners();
        }
      }),
    );

    _subs.add(
      _engine.playingStream.listen((playing) {
        if (_isPlaying != playing) {
          _isPlaying = playing;
          if (playing) {
            _onPlaybackResumed();
          } else {
            _onPlaybackPaused();
            unawaited(_persistNow());
            // At the natural end the engine stops playing before it reports
            // completion; leave the session for _handlePlaybackCompleted so
            // Chapter is told the book was finished.
            if (!_atEndOfFile()) {
              unawaited(_flushDirectSessionIfNeeded(isCompleted: false));
            }
          }
          _pushNowPlayingSnapshot();
          notifyListeners();
        }
      }),
    );

    _subs.add(
      _engine.speedStream.listen((sp) {
        _speed = sp;
        notifyListeners();
      }),
    );

    _subs.add(
      _engine.completedStream.listen((completed) {
        if (completed) {
          unawaited(_handlePlaybackCompleted());
        }
      }),
    );
  }

  Future<void> openBook(Audiobook book, {bool autoPlay = false}) async {
    _errorMessage = null;
    final requestId = ++_openRequestId;
    final isSameBook = _currentBookId == book.id;

    if (isSameBook && _loadedBookId == book.id) {
      if (autoPlay && !_isPlaying) {
        // A finished book, or one played to its end, starts again from the
        // beginning: playing it never un-finishes it where it ended.
        final latest = _library.findById(book.id) ?? book;
        if (latest.isCompleted || _atEndOfFile()) {
          _resetSessionTracking();
          _position = Duration.zero;
          _playingChapterIndex = latest.chapters.isEmpty ? null : 0;
          await _engine.seek(Duration.zero);
          await _library.updatePlaybackProgress(
            book.id,
            position: Duration.zero,
            lastPlayedAt: DateTime.now(),
            isCompleted: false,
            completedChapters: const [],
          );
        } else {
          await _library.updatePlaybackProgress(
            book.id,
            position: _position,
            lastPlayedAt: DateTime.now(),
            isCompleted: false,
          );
        }
        await _engine.play();
      }
      return;
    }

    if (!isSameBook) {
      await _flushDirectSessionIfNeeded(isCompleted: false);
      _resetSessionTracking();
      await _persistNow();
      if (requestId != _openRequestId) return;
    }

    final resumePos = book.isCompleted ? Duration.zero : book.position;
    _currentBookId = book.id;
    _loadedBookId = null;
    _position = resumePos;
    _duration = book.effectiveDuration;
    _speed = book.playbackSpeed;
    _playingChapterIndex = book.chapters.isEmpty
        ? null
        : book.chapterIndexAt(resumePos);
    notifyListeners();

    _isLoading = true;
    notifyListeners();
    try {
      await _engine.load(book, initialPosition: resumePos);
      if (requestId != _openRequestId) return;
      _loadedBookId = book.id;
      _syncNotificationChapterState();
      if (autoPlay) {
        await _library.updatePlaybackProgress(
          book.id,
          position: resumePos,
          lastPlayedAt: DateTime.now(),
          isCompleted: false,
        );
        await _engine.play();
      }
    } catch (e) {
      if (requestId != _openRequestId) return;
      _errorMessage = playErrorMessage(book, e);
      notifyListeners();
    } finally {
      if (requestId == _openRequestId && _isLoading) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> openAndPlay(Audiobook book) => openBook(book, autoPlay: true);

  Future<void> playChapter(Audiobook book, int chapterIndex) async {
    if (chapterIndex < 0 || chapterIndex >= book.chapters.length) return;
    final target = book.chapters[chapterIndex].start;
    await openBook(book, autoPlay: false);
    if (_loadedBookId != book.id) return;
    await seekTo(target);
    if (!_isPlaying) {
      await togglePlayPause();
    }
  }

  Future<void> togglePlayPause() async {
    final book = currentBook;
    if (book == null) return;
    if (_isPlaying) {
      await _engine.pause();
      await _persistNow();
    } else {
      await openBook(book, autoPlay: true);
    }
  }

  Future<void> seekTo(Duration target) async {
    final maxDur = duration;
    var clamped = target.isNegative ? Duration.zero : target;
    if (maxDur != null && clamped > maxDur) {
      clamped = maxDur;
    }
    _position = clamped;
    final book = currentBook;
    if (book != null && book.chapters.isNotEmpty) {
      _playingChapterIndex = book.chapterIndexAt(clamped);
    }
    _syncNotificationChapterState();
    notifyListeners();
    await _engine.seek(clamped);
    await _persistNow();
  }

  Future<void> seekWithinChapter(Duration offsetInChapter) async {
    if (!hasChapters) {
      await seekTo(offsetInChapter);
      return;
    }
    final target = chapterStart + offsetInChapter;
    final maxTarget = chapterEnd;
    final clamped = target > maxTarget ? maxTarget : target;
    await seekTo(clamped);
  }

  Future<void> previousChapter() async {
    final book = currentBook;
    if (book == null || book.chapters.isEmpty) return;
    final idx = currentChapterIndex;
    final start = book.chapters[idx].start;
    if (_position - start > const Duration(seconds: 4) || idx == 0) {
      await seekTo(start);
    } else {
      await seekTo(book.chapters[idx - 1].start);
    }
  }

  Future<void> nextChapter() async {
    final book = currentBook;
    if (book == null || book.chapters.isEmpty) return;
    final idx = currentChapterIndex;
    if (idx + 1 < book.chapters.length) {
      await seekTo(book.chapters[idx + 1].start);
    }
  }

  /// Navigates chapters when swiping the bottom player bar (active or idle),
  /// doing nothing when a book has no embedded chapters.
  Future<void> swipeChapter(Audiobook book, {required bool next}) async {
    if (book.chapters.isEmpty) return;
    if (_currentBookId == book.id) {
      if (next) {
        await nextChapter();
      } else {
        await previousChapter();
      }
      return;
    }

    final pos = book.isCompleted ? Duration.zero : book.position;
    final idx = book.chapterIndexAt(pos);
    final Duration? target;
    if (next) {
      target = idx + 1 < book.chapters.length
          ? book.chapters[idx + 1].start
          : null;
    } else {
      target =
          (pos - book.chapters[idx].start) > const Duration(seconds: 4) ||
              idx == 0
          ? book.chapters[idx].start
          : book.chapters[idx - 1].start;
    }
    if (target == null) return;

    await openBook(book, autoPlay: false);
    if (_loadedBookId != book.id) return;
    await seekTo(target);
  }

  Future<void> setChapterViewEnabled(bool enabled) async {
    await _library.updateSettings(
      _library.settings.copyWith(chapterViewEnabled: enabled),
    );
    _syncNotificationChapterState();
    notifyListeners();
  }

  Future<void> setPauseAfterChapter(bool enabled) async {
    await _library.updateSettings(
      _library.settings.copyWith(pauseAfterChapter: enabled),
    );
    notifyListeners();
  }

  Future<void> skipBackward([int? seconds]) async {
    final step = seconds ?? _library.settings.skipBackSeconds;
    await seekTo(_position - Duration(seconds: step));
  }

  Future<void> skipForward([int? seconds]) async {
    final step = seconds ?? _library.settings.skipForwardSeconds;
    await seekTo(_position + Duration(seconds: step));
  }

  Future<void> setSpeed(double newSpeed) async {
    final clamped = newSpeed.clamp(0.5, 2.5);
    _speed = clamped;
    notifyListeners();
    await _engine.setSpeed(clamped);
    final bookId = _currentBookId;
    if (bookId != null) {
      await _library.updatePlaybackProgress(
        bookId,
        position: _position,
        speed: clamped,
      );
    }
  }

  Future<void> markCompleted() async {
    final bookId = _currentBookId;
    if (bookId == null) return;
    await _engine.pause();
    final book = currentBook;
    final allChapters = book == null
        ? const <int>[]
        : List<int>.generate(book.chapters.length, (i) => i);
    await _library.updatePlaybackProgress(
      bookId,
      position: duration ?? _position,
      isCompleted: true,
      completedChapters: allChapters,
      lastPlayedAt: DateTime.now(),
    );
    notifyListeners();
  }

  Future<void> markBookFinished(Audiobook book) async {
    if (_currentBookId == book.id) {
      await markCompleted();
      return;
    }
    await _library.markBookFinished(book.id);
  }

  Future<void> markBookNotStarted(Audiobook book) async {
    if (_currentBookId == book.id) {
      await _engine.pause();
      if (_loadedBookId == book.id) {
        await _engine.seek(Duration.zero);
      }
      _position = Duration.zero;
      _playingChapterIndex = book.chapters.isEmpty ? null : 0;
    }
    await _library.markBookNotStarted(book.id);
    if (_currentBookId == book.id) {
      _syncNotificationChapterState();
      notifyListeners();
    }
  }

  /// Marks chapter [chapterIndex] and all preceding chapters (`0..chapterIndex`)
  /// as finished, advancing playback past [chapterIndex] only if the active
  /// chapter falls within that range (or completing the book if all chapters
  /// are now finished).
  Future<void> markChaptersFinishedUpTo(
    Audiobook book,
    int chapterIndex,
  ) async {
    if (chapterIndex < 0 || chapterIndex >= book.chapters.length) return;

    final isCurrentBook = _currentBookId == book.id;
    final currentIdx = isCurrentBook
        ? (_playingChapterIndex ?? book.chapterIndexAt(_position))
        : book.chapterIndexAt(book.position);
    final activeInRange =
        !book.isCompleted && currentIdx >= 0 && currentIdx <= chapterIndex;

    final range = List<int>.generate(chapterIndex + 1, (i) => i);
    final nextSet =
        (book.isCompleted
                ? List<int>.generate(book.chapters.length, (i) => i)
                : book.completedChapters.where(
                    (i) => i >= 0 && i < book.chapters.length,
                  ))
            .toSet()
          ..addAll(range);

    if (nextSet.length >= book.chapters.length) {
      await markBookFinished(book);
      return;
    }

    if (activeInRange && chapterIndex + 1 < book.chapters.length) {
      await _applyChapterPosition(
        book,
        target: book.chapters[chapterIndex + 1].start,
        targetChapterIndex: chapterIndex + 1,
        addChapters: range,
        lastPlayedAt: DateTime.now(),
      );
      return;
    }

    await _library.updateChaptersCompleted(
      book.id,
      add: range,
      isCompleted: false,
    );
    if (isCurrentBook) notifyListeners();
  }

  /// Marks [chapterIndex] as finished or not started without changing playback
  /// position unless [chapterIndex] is the active chapter (advances to next on
  /// finish, resets to its start on not-started).
  Future<void> setChapterStatus(
    Audiobook book,
    int chapterIndex, {
    required bool finished,
  }) async {
    if (chapterIndex < 0 || chapterIndex >= book.chapters.length) return;

    final isCurrentBook = _currentBookId == book.id;
    final currentIdx = isCurrentBook
        ? (_playingChapterIndex ?? book.chapterIndexAt(_position))
        : book.chapterIndexAt(book.position);
    final isCurrentChapter = !book.isCompleted && chapterIndex == currentIdx;

    final nextSet =
        (book.isCompleted
                ? List<int>.generate(book.chapters.length, (i) => i)
                : book.completedChapters.where(
                    (i) => i >= 0 && i < book.chapters.length,
                  ))
            .toSet();
    if (finished) {
      nextSet.add(chapterIndex);
    } else {
      nextSet.remove(chapterIndex);
    }
    final allChaptersDone = nextSet.length >= book.chapters.length;

    if (finished) {
      if (allChaptersDone) {
        await markBookFinished(book);
        return;
      }
      if (isCurrentChapter && chapterIndex + 1 < book.chapters.length) {
        await _applyChapterPosition(
          book,
          target: book.chapters[chapterIndex + 1].start,
          targetChapterIndex: chapterIndex + 1,
          addChapters: [chapterIndex],
          lastPlayedAt: DateTime.now(),
        );
        return;
      }
      if (isCurrentChapter && isCurrentBook) {
        await _engine.pause();
      }
      await _library.updateChapterCompleted(
        book.id,
        chapterIndex,
        completed: true,
        isCompleted: false,
      );
      if (isCurrentBook) notifyListeners();
      return;
    }

    if (isCurrentChapter) {
      await _applyChapterPosition(
        book,
        target: book.chapters[chapterIndex].start,
        targetChapterIndex: chapterIndex,
        removeChapters: [chapterIndex],
        pauseIfActive: true,
      );
      return;
    }

    await _library.updateChapterCompleted(
      book.id,
      chapterIndex,
      completed: false,
      isCompleted: false,
    );
    if (isCurrentBook) notifyListeners();
  }

  Future<void> _applyChapterPosition(
    Audiobook book, {
    required Duration target,
    required int targetChapterIndex,
    Iterable<int> addChapters = const [],
    Iterable<int> removeChapters = const [],
    bool pauseIfActive = false,
    DateTime? lastPlayedAt,
  }) async {
    if (_currentBookId == book.id) {
      if (pauseIfActive) {
        await _engine.pause();
      }
      if (_loadedBookId == book.id) {
        await _engine.seek(target);
      }
      _position = target;
      _playingChapterIndex = targetChapterIndex;
    }
    if (addChapters.isNotEmpty || removeChapters.isNotEmpty) {
      await _library.updateChaptersCompleted(
        book.id,
        add: addChapters,
        remove: removeChapters,
        position: target,
        isCompleted: false,
        lastPlayedAt: lastPlayedAt,
      );
    } else {
      await _library.updatePlaybackProgress(
        book.id,
        position: target,
        isCompleted: false,
        lastPlayedAt: lastPlayedAt,
      );
    }
    if (_currentBookId == book.id) {
      _syncNotificationChapterState();
      notifyListeners();
    }
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;
    _sleepAtEndOfBook = false;
    _sleepAtEndOfChapter = false;

    if (duration == null) {
      notifyListeners();
      return;
    }

    _sleepEndsAt = DateTime.now().add(duration);
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      final rem = sleepRemaining;
      if (rem == null || rem <= Duration.zero) {
        timer.cancel();
        _sleepTimer = null;
        _sleepEndsAt = null;
        await _engine.pause();
        await _persistNow();
      }
      notifyListeners();
    });
    notifyListeners();
  }

  void setSleepAtEndOfBook(bool enabled) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;
    _sleepAtEndOfChapter = false;
    _sleepAtEndOfBook = enabled;
    notifyListeners();
  }

  void setSleepAtEndOfChapter(bool enabled) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;
    _sleepAtEndOfBook = false;
    _sleepAtEndOfChapter = enabled;
    notifyListeners();
  }

  Future<void> _checkChapterBoundary(Duration pos) async {
    final book = currentBook;
    if (!_isPlaying ||
        _handlingChapterBoundary ||
        book == null ||
        book.chapters.isEmpty) {
      return;
    }

    final trackedIdx = _playingChapterIndex ?? book.chapterIndexAt(pos);
    if (trackedIdx < 0 || trackedIdx + 1 >= book.chapters.length) {
      _playingChapterIndex = book.chapterIndexAt(pos);
      return;
    }

    final nextStart = book.chapters[trackedIdx + 1].start;
    if (pos < nextStart) {
      return;
    }

    if (pauseAfterChapter || _sleepAtEndOfChapter) {
      _handlingChapterBoundary = true;
      try {
        _sleepAtEndOfChapter = false;
        _playingChapterIndex = trackedIdx + 1;
        _position = nextStart;
        _isPlaying = false;
        await _engine.pause();
        await _engine.seek(nextStart);
        _syncNotificationChapterState();
        if (!book.isChapterCompleted(trackedIdx)) {
          await _library.updateChapterCompleted(
            book.id,
            trackedIdx,
            completed: true,
            position: nextStart,
            lastPlayedAt: DateTime.now(),
          );
        } else {
          await _persistNow();
        }
        notifyListeners();
      } finally {
        _handlingChapterBoundary = false;
      }
    } else {
      final newIdx = book.chapterIndexAt(pos);
      if (newIdx != _playingChapterIndex) {
        // Only mark the exited chapter finished on sequential chapter transition;
        // jumping across chapters never auto-completes skipped chapters.
        if (newIdx == trackedIdx + 1 && !book.isChapterCompleted(trackedIdx)) {
          unawaited(
            _library.updateChapterCompleted(
              book.id,
              trackedIdx,
              completed: true,
              lastPlayedAt: DateTime.now(),
            ),
          );
        }
        _playingChapterIndex = newIdx;
        _syncNotificationChapterState();
      }
    }
  }

  void _onLibraryChanged() {
    _syncNotificationChapterState();
  }

  void _syncNotificationChapterState() {
    final book = currentBook;
    if (book == null) return;
    _engine.updateNotificationState(
      book: book,
      chapterTitle: currentChapter?.title,
      chapterIndex: currentChapterIndex,
      chapterCount: book.chapters.length,
      hasChapters: book.chapters.isNotEmpty,
      chapterModeActive: chapterViewEnabled,
      chapterStart: chapterStart,
      chapterEnd: chapterEnd,
      skipBackSeconds: _library.settings.skipBackSeconds,
      skipForwardSeconds: _library.settings.skipForwardSeconds,
    );
  }

  Future<void> addBookmarkAtCurrentPosition(String note) async {
    final bookId = _currentBookId;
    if (bookId == null) return;
    await _library.addBookmark(bookId, position: _position, note: note);
  }

  void _maybePersistPosition(Duration pos) {
    final now = DateTime.now();
    if (now.difference(_lastPersistedAt) < const Duration(seconds: 4)) {
      return;
    }
    _lastPersistedAt = now;
    final bookId = _currentBookId;
    if (bookId != null) {
      unawaited(
        _library.updatePlaybackProgress(
          bookId,
          position: pos,
          duration: _duration,
          lastPlayedAt: now,
        ),
      );
    }
  }

  Future<void> _persistNow() async {
    final bookId = _currentBookId;
    if (bookId == null) return;
    _lastPersistedAt = DateTime.now();
    await _library.updatePlaybackProgress(
      bookId,
      position: _position,
      duration: _duration,
      speed: _speed,
      lastPlayedAt: DateTime.now(),
    );
  }

  Future<void> _handleBridgePlayFromMediaId(
    String mediaId,
    Map<String, dynamic>? extras,
  ) async {
    await _handleBridgeCommand('start_book', {
      'bookId': mediaId,
      'workId': mediaId,
      ...?extras,
    });
  }

  Future<dynamic> _handleBridgeCommand(
    String name,
    Map<String, dynamic>? extras,
  ) async {
    switch (name) {
      case 'start_book':
        final bookId = extras?['bookId'] as String?;
        final workId = extras?['workId'] as String?;
        final title = extras?['title'] as String?;
        final positionMs = (extras?['positionMs'] as num?)?.toInt();
        final autoPlay = extras?['autoPlay'] != false;
        final fromReadingMode = extras?['fromReadingMode'] == true;

        final book = _library.findForBridge(
          bookId: bookId,
          workId: workId,
          title: title,
        );
        if (book == null) {
          return {'found': false};
        }

        _managedByExternalReadingMode = fromReadingMode;
        await openBook(book, autoPlay: false);
        if (positionMs != null && positionMs >= 0) {
          await seekTo(Duration(milliseconds: positionMs));
        }
        if (autoPlay && !_isPlaying) {
          await openBook(book, autoPlay: true);
        }
        return _buildBridgeSnapshot();
      case 'seek_book':
        final positionMs = (extras?['positionMs'] as num?)?.toInt();
        if (positionMs != null) {
          await seekTo(Duration(milliseconds: positionMs));
        }
        return _buildBridgeSnapshot();
      case 'set_speed':
        final speed = (extras?['speed'] as num?)?.toDouble();
        if (speed != null) {
          await setSpeed(speed);
        }
        return _buildBridgeSnapshot();
      case 'skip_chapter':
        final next = extras?['next'] != false;
        if (next) {
          await nextChapter();
        } else {
          await previousChapter();
        }
        return _buildBridgeSnapshot();
      case 'pause_and_snapshot':
        if (_isPlaying) {
          await _engine.pause();
        }
        await _persistNow();
        final snap = _buildBridgeSnapshot();
        _managedByExternalReadingMode = false;
        _resetSessionTracking();
        return snap;
      case 'release_reading_mode':
        _managedByExternalReadingMode = false;
        return _buildBridgeSnapshot();
      case 'get_snapshot':
        return _buildBridgeSnapshot();
      default:
        return null;
    }
  }

  Map<String, dynamic> _buildBridgeSnapshot() {
    final book = currentBook;
    if (book == null) return const {'hasBook': false};
    final dur = duration ?? book.effectiveDuration;
    return {
      'hasBook': true,
      'bookId': book.id,
      'workId': book.chapterMatch?.workId ?? '',
      'title': book.displayTitle,
      'author': book.displayAuthor,
      'positionMs': _position.inMilliseconds,
      'durationMs': dur?.inMilliseconds ?? 0,
      'chapterIndex': currentChapterIndex,
      'chapterCount': book.chapters.length,
      'chapterTitle': currentChapter?.title ?? '',
      'chapterStartMs': chapterStart.inMilliseconds,
      'chapterEndMs': chapterEnd.inMilliseconds,
      'playbackSpeed': _speed,
      'isPlaying': _isPlaying,
      'isCompleted': book.isCompleted,
      'completedChapters': book.completedChapters,
    };
  }

  void _pushNowPlayingSnapshot() {
    unawaited(
      _library.bridge.updateBridgeSnapshots(
        nowPlayingJson: jsonEncode(_buildBridgeSnapshot()),
      ),
    );
  }

  void _onPlaybackResumed() {
    final now = _clock();
    if (_sessionBookId != _currentBookId || _sessionStartedAt == null) {
      _sessionBookId = _currentBookId;
      _sessionStartedAt = now;
      _sessionStartPosition = _position;
      _accumulatedActiveMs = 0;
    }
    _activeSegmentStartedAt ??= now;
  }

  void _onPlaybackPaused() {
    if (_activeSegmentStartedAt != null) {
      final elapsed = _clock()
          .difference(_activeSegmentStartedAt!)
          .inMilliseconds;
      if (elapsed > 0) {
        _accumulatedActiveMs += elapsed;
      }
      _activeSegmentStartedAt = null;
    }
  }

  /// Whether playback has reached the end of the loaded file.
  bool _atEndOfFile() {
    final total = _engine.currentDuration ?? _duration;
    if (total == null || total <= Duration.zero) return false;
    final pos = _engine.currentPosition > _position
        ? _engine.currentPosition
        : _position;
    return pos >= total - const Duration(seconds: 1);
  }

  void _resetSessionTracking() {
    _sessionBookId = null;
    _sessionStartedAt = null;
    _sessionStartPosition = Duration.zero;
    _activeSegmentStartedAt = null;
    _accumulatedActiveMs = 0;
  }

  Future<void> _flushDirectSessionIfNeeded({required bool isCompleted}) async {
    if (_managedByExternalReadingMode) return;
    _onPlaybackPaused();
    final bookId = _sessionBookId ?? _currentBookId;
    final startedAt = _sessionStartedAt;
    if (bookId == null || startedAt == null) return;
    final book = _library.findById(bookId);
    if (book == null || book.chapterMatch == null) {
      if (isCompleted) _resetSessionTracking();
      return;
    }

    final activeSec = (_accumulatedActiveMs / 1000).round();
    if (!isCompleted && activeSec < 10) return;

    final endedAt = _clock();
    final startPos = _sessionStartPosition;
    final endPos = isCompleted ? (duration ?? _position) : _position;

    // Reset before network call so concurrent triggers don't double-submit.
    _resetSessionTracking();

    await _library.recordDirectSessionToChapter(
      book: book,
      startedAt: startedAt,
      endedAt: endedAt,
      activeDurationSec: activeSec,
      startPosition: startPos,
      endPosition: endPos,
      isCompleted: isCompleted,
    );
  }

  Future<void> _handlePlaybackCompleted() async {
    _isPlaying = false;
    final book = currentBook;
    final bookId = _currentBookId;
    // A book split across files (Binding 13 Part One, Part Two) carries on
    // into its next part; "sleep at end of book" waits for the last one.
    final next = book == null ? null : _nextAudioPart(book);
    if (_sleepAtEndOfBook && next == null) {
      _sleepAtEndOfBook = false;
    }
    // Finished only when every chapter is: then Chapter marks the book read.
    var finished = true;
    if (bookId != null) {
      if (book != null && book.chapters.isNotEmpty) {
        final lastIdx = book.chapters.length - 1;
        final nextSet =
            book.completedChapters
                .where((i) => i >= 0 && i < book.chapters.length)
                .toSet()
              ..add(lastIdx);
        final allDone = nextSet.length >= book.chapters.length;
        finished = allDone;
        await _library.updateChapterCompleted(
          bookId,
          lastIdx,
          completed: true,
          position: duration ?? _position,
          isCompleted: allDone,
          lastPlayedAt: DateTime.now(),
        );
      } else {
        await _library.updatePlaybackProgress(
          bookId,
          position: duration ?? _position,
          isCompleted: true,
          lastPlayedAt: DateTime.now(),
        );
      }
      await _flushDirectSessionIfNeeded(isCompleted: finished);
    }
    _pushNowPlayingSnapshot();
    notifyListeners();
    if (next != null) {
      final latest = _library.findById(next.id) ?? next;
      await openBook(latest, autoPlay: true);
    }
  }

  /// The part after [book] when it is one file of a split book.
  Audiobook? _nextAudioPart(Audiobook book) {
    final parts = audioPartsOf(book, _library.allBooks);
    final i = parts.indexWhere((e) => e.$2.id == book.id);
    return i >= 0 && i + 1 < parts.length ? parts[i + 1].$2 : null;
  }

  @override
  void dispose() {
    _library.removeListener(_onLibraryChanged);
    _sleepTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _engine.dispose();
    super.dispose();
  }
}

/// What to tell the reader when [book] can't be played because of [error].
String playErrorMessage(Audiobook book, Object error) {
  if (error is DriveFileUnavailable) return error.message;
  if (book.isDrive && !book.isDownloaded) {
    if (error is SocketException || error is HttpException) {
      return "Couldn't reach this audiobook. Check your internet connection "
          'and try again.';
    }
    return "Couldn't play this audiobook: $error";
  }
  return 'Could not play ${book.fileName}: $error';
}
