import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpException, SocketException;

import 'package:flutter/foundation.dart';

import '../models/audio_parts.dart';
import '../models/audiobook.dart';
import '../services/chapter_progress.dart';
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
      onSeekAbsolute: seekAcross,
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
  String? _sessionId;

  /// When, and where, Chapter was last told of the listening under way.
  DateTime? _placeSentAt;
  Duration? _placeSent;

  /// Chapter hears of a book soon after it starts playing, then now and then
  /// while it plays on.
  static const _firstPlaceAfter = Duration(seconds: 15);
  static const _nextPlaceAfter = Duration(minutes: 5);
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
        _settleAfterJump(from: _position, to: pos);
        _position = pos;
        unawaited(_checkChapterBoundary(pos));
        notifyListeners();
        _maybePersistPosition(pos);
        _maybeSendPlace();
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

    _subs.add(_engine.playingStream.listen(_onPlayingChanged));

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
        _startPlaying(book);
      }
      return;
    }

    if (!isSameBook) {
      if (_isPlaying) {
        // Else the player goes straight on into the next file, and what is
        // heard there is never counted.
        await _engine.pause();
        _onPlayingChanged(false);
        if (requestId != _openRequestId) return;
      }
      await _flushDirectSessionIfNeeded(isCompleted: false);
      _resetSessionTracking();
      await _persistNow();
      if (requestId != _openRequestId) return;
    }

    final resumePos = book.isCompleted ? Duration.zero : book.position;
    _currentBookId = book.id;
    _loadedBookId = null;
    _heardSinceJump = Duration.zero;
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
          completedChapters: book.isCompleted ? const [] : null,
        );
        _startPlaying(book);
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

  void _onPlayingChanged(bool playing) {
    if (_isPlaying == playing) return;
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

  /// Starts playback without waiting for it: the player's `play` only
  /// completes when it pauses or the book ends.
  void _startPlaying(Audiobook book) {
    unawaited(
      _engine.play().catchError((Object e) {
        if (_currentBookId != book.id) return;
        _errorMessage = playErrorMessage(book, e);
        notifyListeners();
      }),
    );
    _onPlayingChanged(_engine.isPlaying);
  }

  Future<void> openAndPlay(Audiobook book) => openBook(book, autoPlay: true);

  /// Plays one recording of a book ([files], in order) where it was left. One
  /// not started begins at [from], a share of the book, else at the
  /// beginning; a finished one starts over.
  Future<void> playRecording(List<Audiobook> files, {double? from}) async {
    if (files.isEmpty) return;
    if (files.any((f) => f.id == _currentBookId && !f.isCompleted)) {
      return togglePlayPause();
    }
    if (files.every((f) => f.isCompleted)) {
      for (final f in files.skip(1)) {
        await _library.markBookNotStarted(f.id, tellChapter: false);
      }
      return openAndPlay(files.first);
    }
    if (from != null && !files.any((f) => f.hasStarted)) {
      // Where the parts meet is known once each was opened.
      for (final f in files) {
        if (files.length < 2 || f.duration != null) continue;
        await openBook(f);
        if (_currentBookId != f.id || _loadedBookId != f.id) return;
        await _library.updatePlaybackProgress(
          f.id,
          position: f.position,
          duration: _engine.currentDuration,
        );
      }
      final start = await _library.placeRecording([
        for (final f in files) _library.findById(f.id) ?? f,
      ], from);
      if (_loadedBookId == start.id) {
        // Opened just now for its length: it is still at its start.
        _position = start.position;
        await _engine.seek(start.position);
      }
      return openAndPlay(start);
    }
    await openAndPlay(
      representativePart([for (final (i, f) in files.indexed) (i + 1, f)]),
    );
  }

  Future<void> playChapter(Audiobook book, int chapterIndex) async {
    if (chapterIndex < 0 || chapterIndex >= book.chapters.length) return;
    await openBook(book, autoPlay: false);
    if (_loadedBookId != book.id) return;
    // The saved copy knows where chapters were left, once it has them.
    final saved = _library.findById(book.id);
    await _goToChapter(
      saved != null && saved.chapters.length == book.chapters.length
          ? saved
          : book,
      chapterIndex,
    );
    if (!_isPlaying) {
      await togglePlayPause();
    }
  }

  /// Goes to a chapter of the current book, where it was left. The chapter
  /// already playing just carries on.
  Future<void> goToChapter(int index) async {
    final book = currentBook;
    if (book != null) await _goToChapter(book, index);
  }

  Future<void> _goToChapter(Audiobook book, int index) async {
    if (index < 0 || index >= book.chapters.length) return;
    if (book.chapterIndexAt(_position) == index) return;
    await seekTo(book.chapterResumeAt(index));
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
    final left = _position;
    _position = clamped;
    await _keepPlaceBeforeJump(from: left, to: clamped);
    final book = currentBook;
    if (book != null && book.chapters.isNotEmpty) {
      final index = book.chapterIndexAt(clamped);
      _playingChapterIndex = index;
      // Leaving a chapter, or going back to its start on the way out of it.
      if (_loadedBookId == book.id &&
          (book.chapterIndexAt(left) != index ||
              clamped == book.chapters[index].start)) {
        await _library.updateBook(
          book.withChapterStop(
            left,
            total: maxDur,
            leaving: book.chapterIndexAt(left) != index,
          ),
          persist: false,
        );
      }
    }
    _syncNotificationChapterState();
    notifyListeners();
    await _engine.seek(clamped);
    await _persistNow();
  }

  /// The files of the open book, in order, and how long each is; null when it
  /// is one file, or a length isn't known.
  (List<Audiobook>, List<Duration>)? _filesOfBook() {
    final book = currentBook;
    if (book == null) return null;
    final files = [
      for (final (_, f) in audioPartsOf(book, _library.allBooks)) f,
    ];
    if (files.length < 2) return null;
    final lengths = <Duration>[];
    for (final (i, length) in partLengths(files).indexed) {
      final own = files[i].id == book.id ? _duration ?? length : length;
      if (own == null || own <= Duration.zero) return null;
      lengths.add(own);
    }
    return (files, lengths);
  }

  /// Where the open file starts in the whole book, and how long that is, for
  /// a book in several files; null for one in a single file.
  ({Duration start, Duration length})? get placeInBook {
    final all = _filesOfBook();
    if (all == null) return null;
    final (files, lengths) = all;
    var start = Duration.zero;
    var length = Duration.zero;
    for (final (i, f) in files.indexed) {
      if (f.id == _currentBookId) start = length;
      length += lengths[i];
    }
    return (start: start, length: length);
  }

  /// [seekTo], where a [target] before this file or past its end is in the
  /// book's file before or after it, which is opened there.
  Future<void> seekAcross(Duration target) async {
    final all = _filesOfBook();
    if (all == null) return seekTo(target);
    final (files, lengths) = all;
    final own = files.indexWhere((f) => f.id == _currentBookId);
    var i = own;
    var at = target;
    while (at.isNegative && i > 0) {
      at += lengths[--i];
    }
    // The last second of a file is its end, where the next one begins.
    while (i < files.length - 1 &&
        at >= lengths[i] - const Duration(seconds: 1)) {
      at -= lengths[i++];
      if (at.isNegative) at = Duration.zero;
    }
    if (i == own) return seekTo(at);
    final wasPlaying = _isPlaying;
    var file = files[i].copyWith(playbackSpeed: _speed);
    if (file.isCompleted && !files.every((f) => f.isCompleted)) {
      // Going back into a finished file doesn't undo what was heard of it.
      file = file.copyWith(
        isCompleted: false,
        completedChapters: List.generate(file.chapters.length, (c) => c),
      );
      await _library.updateBook(file);
    }
    await openBook(file);
    if (_loadedBookId != file.id) return;
    await seekTo(at);
    if (wasPlaying && _currentBookId == file.id) await openAndPlay(file);
  }

  /// How long to listen after a jump before it counts as the place reached.
  static const _settledAfter = Duration(minutes: 5);
  Duration _heardSinceJump = Duration.zero;

  /// A long jump in a book without chapters may only be a look: the place it
  /// was made from is kept until [_settleAfterJump]. With chapters, the
  /// finished ones already tell what was heard ([Audiobook.heardAt]).
  Future<void> _keepPlaceBeforeJump({
    required Duration from,
    required Duration to,
  }) async {
    final book = currentBook;
    if (book == null || _loadedBookId != book.id) return;
    final place = book.placeBeforeJump ?? from;
    final distance = (to - place).abs();
    // Reading mode in Chapter decides the place itself.
    final jumped =
        !_managedByExternalReadingMode &&
        book.chapters.isEmpty &&
        distance > const Duration(minutes: 10);
    if (jumped == (book.placeBeforeJump != null)) return;
    _heardSinceJump = Duration.zero;
    await _library.updateBook(
      book.copyWith(placeBeforeJump: place, clearPlaceBeforeJump: !jumped),
      persist: false,
    );
  }

  /// Counts what is heard after a jump; past [_settledAfter] this is where
  /// the listener is. Seeks don't count, only playing on.
  void _settleAfterJump({required Duration from, required Duration to}) {
    final heard = to - from;
    if (heard <= Duration.zero || heard > const Duration(seconds: 10)) return;
    final book = currentBook;
    if (book?.placeBeforeJump == null || !_isPlaying) return;
    _heardSinceJump += heard;
    if (_heardSinceJump < _settledAfter) return;
    // What was skipped was not listened to in this session.
    final start = to - _heardSinceJump;
    _sessionStartPosition = start.isNegative ? Duration.zero : start;
    _heardSinceJump = Duration.zero;
    unawaited(_library.updateBook(book!.copyWith(clearPlaceBeforeJump: true)));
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
      await goToChapter(idx - 1);
    }
  }

  Future<void> nextChapter() async {
    final book = currentBook;
    if (book == null || book.chapters.isEmpty) return;
    final idx = currentChapterIndex;
    if (idx + 1 < book.chapters.length) {
      await goToChapter(idx + 1);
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
          ? book.chapterResumeAt(idx + 1)
          : null;
    } else {
      target =
          (pos - book.chapters[idx].start) > const Duration(seconds: 4) ||
              idx == 0
          ? book.chapters[idx].start
          : book.chapterResumeAt(idx - 1);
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
    await seekAcross(_position - Duration(seconds: step));
  }

  Future<void> skipForward([int? seconds]) async {
    final step = seconds ?? _library.settings.skipForwardSeconds;
    await seekAcross(_position + Duration(seconds: step));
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
      // The speed is the book's, whichever of its files is playing.
      final book = _library.findById(bookId);
      if (book == null) return;
      for (final (_, f) in audioPartsOf(book, _library.allBooks)) {
        if (f.id == bookId || f.playbackSpeed == clamped) continue;
        await _library.updateBook(f.copyWith(playbackSpeed: clamped));
      }
    }
  }

  /// Marks the book that is open finished, here and in Chapter.
  Future<void> markCompleted() async {
    final book = currentBook;
    if (book != null) await markBookFinished(book);
  }

  Future<void> markBookFinished(Audiobook book) async {
    final isCurrentBook = _currentBookId == book.id;
    if (isCurrentBook) {
      await _engine.pause();
      // What was heard so far goes to Chapter before the finish.
      unawaited(_flushDirectSessionIfNeeded(isCompleted: false));
      _resetSessionTracking();
    }
    await _library.markBookFinished(book.id);
    if (isCurrentBook) notifyListeners();
  }

  /// [markBookFinished] for every file of the book [book] belongs to.
  Future<void> markWholeBookFinished(Audiobook book) async {
    final parts = audioPartsOf(book, _library.allBooks);
    if (parts.length < 2) return markBookFinished(book);
    if (parts.any((p) => p.$2.id == _currentBookId)) await _engine.pause();
    // Told once, with the last file marked: then the whole book is finished.
    final files = [for (final (_, part) in parts.reversed) part];
    for (final (i, part) in files.indexed) {
      final workId = part.chapterMatch?.workId;
      await _library.markBookFinished(
        part.id,
        tellChapter:
            workId != null &&
            !files.skip(i + 1).any((p) => p.chapterMatch?.workId == workId),
      );
    }
    notifyListeners();
  }

  /// [markBookNotStarted] for every file of the book [book] belongs to, of
  /// every recording; or just [files] of them.
  Future<void> markWholeBookNotStarted(
    Audiobook book, {
    bool tellChapter = true,
    List<Audiobook>? files,
  }) async {
    files ??= [
      for (final (i, r) in recordingsOf(book, _library.allBooks).indexed)
        if (i == 0 || r.any((f) => f.hasStarted)) ...r,
    ];
    for (final file in files) {
      await markBookNotStarted(file, tellChapter: tellChapter);
    }
  }

  /// Deletes the latest read of [book], here and in Chapter: its dates, its
  /// place and its finished chapters. A recording finished in an earlier read
  /// stays finished.
  Future<void> deleteRead(Audiobook book) async {
    await markWholeBookNotStarted(
      book,
      tellChapter: false,
      files: _library.filesInRead(book),
    );
    await _library.deleteReadInChapter(book);
  }

  Future<void> markBookNotStarted(
    Audiobook book, {
    bool tellChapter = true,
  }) async {
    if (_currentBookId == book.id) {
      await _engine.pause();
      // What was heard so far belongs to the listen being put away: queue it
      // for Chapter before the reset, not after.
      unawaited(_flushDirectSessionIfNeeded(isCompleted: false));
      _resetSessionTracking();
      if (_loadedBookId == book.id) {
        await _engine.seek(Duration.zero);
      }
      _position = Duration.zero;
      _playingChapterIndex = book.chapters.isEmpty ? null : 0;
    }
    await _library.markBookNotStarted(book.id, tellChapter: tellChapter);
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
    // Chapters can arrive while the book plays (a refresh after the file was
    // given some). Follow them from the saved position, a few seconds behind
    // the live one, so a chapter ending in between is still marked finished.
    final book = currentBook;
    if (book != null &&
        book.chapters.isNotEmpty &&
        _playingChapterIndex == null) {
      final saved = book.position < _position ? book.position : _position;
      _playingChapterIndex = book.chapterIndexAt(saved);
    }
    _syncNotificationChapterState();
  }

  void _syncNotificationChapterState() {
    final book = currentBook;
    if (book == null) return;
    final place = placeInBook;
    _engine.updateNotificationState(
      bookStart: place?.start ?? Duration.zero,
      bookLength: place?.length ?? Duration.zero,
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
          // Only listening counts as played, not the seek of a reset.
          lastPlayedAt: _isPlaying ? now : null,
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
      _sessionId = newUuidV7(now: now);
      _placeSentAt = null;
      _placeSent = null;
      _sessionStartPosition = _heardOf(currentBook);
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

  /// How much of [book], the one playing, has been heard: what Chapter gets.
  Duration _heardOf(Audiobook? book) =>
      book?.heardAt(_position, total: duration) ?? _position;

  void _resetSessionTracking() {
    _sessionBookId = null;
    _sessionStartedAt = null;
    _sessionId = null;
    _placeSentAt = null;
    _placeSent = null;
    _sessionStartPosition = Duration.zero;
    _activeSegmentStartedAt = null;
    _accumulatedActiveMs = 0;
  }

  void _maybeSendPlace() {
    final started = _sessionStartedAt;
    if (!_isPlaying || started == null) return;
    final sent = _placeSentAt;
    final due = sent == null
        ? started.add(_firstPlaceAfter)
        : sent.add(_nextPlaceAfter);
    if (!_clock().isBefore(due)) unawaited(sendPlace());
  }

  /// Tells Chapter how far the book playing is, without ending the session:
  /// Chapter shows it as being read, and where, before it is paused. Also
  /// when Prologue is left, as the reader may be on the way to Chapter.
  Future<void> sendPlace() async {
    final startedAt = _sessionStartedAt;
    final bookId = _sessionBookId;
    if (_managedByExternalReadingMode ||
        !_isPlaying ||
        startedAt == null ||
        bookId == null ||
        bookId != _currentBookId) {
      return;
    }
    final now = _clock();
    final active =
        _accumulatedActiveMs +
        (_activeSegmentStartedAt == null
            ? 0
            : now.difference(_activeSegmentStartedAt!).inMilliseconds);
    if (active < 10000) return;
    final book = _library.findById(bookId);
    if (book == null) return;
    final heard = _heardOf(book);
    if (_placeSent == heard) return;
    _placeSentAt = now;
    _placeSent = heard;
    await _library.recordDirectSessionToChapter(
      sessionId: _sessionId,
      stillListening: true,
      book: book,
      startedAt: startedAt,
      endedAt: now,
      activeDurationSec: (active / 1000).round(),
      startPosition: _sessionStartPosition,
      endPosition: heard,
      isCompleted: false,
    );
  }

  Future<void> _flushDirectSessionIfNeeded({required bool isCompleted}) async {
    if (_managedByExternalReadingMode) return;
    _onPlaybackPaused();
    final bookId = _sessionBookId ?? _currentBookId;
    final startedAt = _sessionStartedAt;
    if (bookId == null || startedAt == null) return;
    final book = _library.findById(bookId);
    if (book == null) {
      if (isCompleted) _resetSessionTracking();
      return;
    }

    final activeSec = (_accumulatedActiveMs / 1000).round();
    if (!isCompleted && activeSec < 10) return;

    final endedAt = _clock();
    final sessionId = _sessionId;
    final startPos = _sessionStartPosition;
    final endPos = isCompleted ? (duration ?? _position) : _heardOf(book);

    // Reset before network call so concurrent triggers don't double-submit.
    _resetSessionTracking();

    await _library.recordDirectSessionToChapter(
      sessionId: sessionId,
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
      final latest = (_library.findById(next.id) ?? next).copyWith(
        playbackSpeed: _speed,
      );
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
