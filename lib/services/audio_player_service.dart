import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../models/audiobook.dart';
import 'drive_audio_service.dart';
import 'drive_stream_cache.dart';

abstract class AudiobookPlayerEngine {
  Stream<Duration> get positionStream;
  Stream<Duration?> get durationStream;
  Stream<bool> get playingStream;
  Stream<bool> get completedStream;
  Stream<double> get speedStream;

  Duration get currentPosition;
  Duration? get currentDuration;
  bool get isPlaying;
  double get currentSpeed;

  void configureNotificationCallbacks({
    Future<void> Function()? onRewind,
    Future<void> Function()? onFastForward,
    Future<void> Function()? onSkipToPrevious,
    Future<void> Function()? onSkipToNext,
    Future<void> Function(Duration target)? onSeekAbsolute,
  });

  void configureBridgeCallbacks({
    Future<void> Function(String mediaId, Map<String, dynamic>? extras)?
    onPlayFromMediaId,
    Future<dynamic> Function(String name, Map<String, dynamic>? extras)?
    onBridgeCommand,
  });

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
  });

  Future<void> init();
  Future<void> load(Audiobook book, {Duration initialPosition = Duration.zero});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setSpeed(double speed);
  Future<void> dispose();
}

/// Custom [AudioHandler] backed by `just_audio` that reflects chapter-wise
/// playback (chapter title, chapter duration, chapter-relative scrubber, and
/// Previous/Next Chapter + Rewind/FastForward controls) in the notification
/// and lock-screen media player.
class AudiobookAudioHandler extends BaseAudioHandler with SeekHandler {
  AudiobookAudioHandler({AudioPlayer? player})
    : _player = player ?? AudioPlayer() {
    _bindPlayerStreams();
  }

  final AudioPlayer _player;

  Future<void> Function()? onRewind;
  Future<void> Function()? onFastForward;
  Future<void> Function()? onSkipToPrevious;
  Future<void> Function()? onSkipToNext;
  Future<void> Function(Duration target)? onSeekAbsolute;
  Future<void> Function(String mediaId, Map<String, dynamic>? extras)?
  onPlayFromMediaId;
  Future<dynamic> Function(String name, Map<String, dynamic>? extras)?
  onBridgeCommand;

  bool _hasChapters = false;
  bool _chapterModeActive = false;
  Duration _chapterStart = Duration.zero;
  Duration _chapterEnd = Duration.zero;

  /// For a book in several files: where the open one starts in the whole
  /// book, and how long that is. Zero for a book in one file.
  Duration _bookStart = Duration.zero;
  Duration _bookLength = Duration.zero;
  int _skipBackSeconds = 15;
  int _skipForwardSeconds = 30;
  Audiobook? _activeBook;
  String? _activeChapterTitle;
  int _activeChapterIndex = -1;
  int _activeChapterCount = 0;
  final List<StreamSubscription<dynamic>> _subs = [];

  AudioPlayer get player => _player;

  Duration get _chapterDuration {
    final diff = _chapterEnd - _chapterStart;
    return diff.isNegative ? Duration.zero : diff;
  }

  Duration _toNotificationPosition(Duration absolutePos) {
    if (!_chapterModeActive || _chapterDuration <= Duration.zero) {
      return (absolutePos.isNegative ? Duration.zero : absolutePos) +
          _bookStart;
    }
    final rel = absolutePos - _chapterStart;
    if (rel.isNegative) return Duration.zero;
    return rel > _chapterDuration ? _chapterDuration : rel;
  }

  void _bindPlayerStreams() {
    _subs.add(_player.playbackEventStream.listen((_) => _broadcastState()));
    _subs.add(_player.playingStream.listen((_) => _broadcastState()));
    _subs.add(_player.speedStream.listen((_) => _broadcastState()));
    _subs.add(
      _player.durationStream.listen((dur) {
        final current = mediaItem.valueOrNull;
        if (current == null || dur == null || dur <= Duration.zero) return;
        if (_chapterModeActive && _chapterDuration > Duration.zero) {
          mediaItem.add(current.copyWith(duration: _chapterDuration));
        } else {
          mediaItem.add(
            current.copyWith(
              duration: _bookLength > Duration.zero ? _bookLength : dur,
            ),
          );
        }
        _broadcastState();
      }),
    );
  }

  void setMetadata({
    required Audiobook book,
    String? chapterTitle,
    int chapterIndex = -1,
    int chapterCount = 0,
    bool hasChapters = false,
    bool chapterModeActive = false,
    Duration chapterStart = Duration.zero,
    Duration chapterEnd = Duration.zero,
    int? skipBackSeconds,
    int? skipForwardSeconds,
    Duration bookStart = Duration.zero,
    Duration bookLength = Duration.zero,
  }) {
    _activeBook = book;
    _activeChapterTitle = chapterTitle;
    _activeChapterIndex = chapterIndex;
    _activeChapterCount = chapterCount;
    _hasChapters = hasChapters;
    _chapterModeActive = chapterModeActive && hasChapters;
    _chapterStart = chapterStart;
    _chapterEnd = chapterEnd;
    _bookStart = bookStart;
    _bookLength = bookLength;
    if (skipBackSeconds != null) _skipBackSeconds = skipBackSeconds;
    if (skipForwardSeconds != null) _skipForwardSeconds = skipForwardSeconds;

    Uri? artUri;
    if (book.displayCoverUrl != null && book.displayCoverUrl!.isNotEmpty) {
      artUri = Uri.tryParse(book.displayCoverUrl!);
    } else if (book.coverPath != null && book.coverPath!.isNotEmpty) {
      artUri = Uri.file(book.coverPath!);
    }

    final hasNamedChapter =
        chapterTitle != null && chapterTitle.trim().isNotEmpty;
    final chapterLabel = hasNamedChapter
        ? chapterTitle.trim()
        : (chapterIndex >= 0 ? 'Chapter ${chapterIndex + 1}' : null);

    final notifTitle = (_chapterModeActive && chapterLabel != null)
        ? chapterLabel
        : book.displayTitle;
    final notifArtist = (_chapterModeActive && chapterLabel != null)
        ? '${book.displayTitle} • ${book.displayAuthor}'
        : (chapterLabel != null
              ? '${book.displayAuthor} • $chapterLabel'
              : book.displayAuthor);

    final effectiveDuration =
        (_chapterModeActive && _chapterDuration > Duration.zero)
        ? _chapterDuration
        : _bookLength > Duration.zero
        ? _bookLength
        : (_player.duration ?? book.effectiveDuration);
    final totalDuration = _player.duration ?? book.effectiveDuration;

    mediaItem.add(
      MediaItem(
        id: book.id,
        title: notifTitle,
        artist: notifArtist,
        album: book.displaySeries ?? book.displayTitle,
        duration: effectiveDuration,
        artUri: artUri,
        extras: {
          'bookId': book.id,
          'workId': book.chapterMatch?.workId ?? '',
          'bookTitle': book.displayTitle,
          'bookAuthor': book.displayAuthor,
          'bookDurationMs': totalDuration?.inMilliseconds ?? 0,
          'bookPositionMs': _player.position.inMilliseconds,
          'chapterIndex': _activeChapterIndex,
          'chapterCount': _activeChapterCount,
          'chapterTitle': chapterLabel ?? '',
          'chapterStartMs': _chapterStart.inMilliseconds,
          'chapterEndMs': _chapterEnd.inMilliseconds,
          'chapterModeActive': _chapterModeActive,
          'playbackSpeed': _player.speed,
        },
      ),
    );
    _broadcastState();
  }

  void refreshChapterMetadata({
    Audiobook? book,
    String? chapterTitle,
    int chapterIndex = -1,
    int chapterCount = 0,
    required bool hasChapters,
    bool chapterModeActive = false,
    Duration chapterStart = Duration.zero,
    Duration chapterEnd = Duration.zero,
    int skipBackSeconds = 15,
    int skipForwardSeconds = 30,
    Duration bookStart = Duration.zero,
    Duration bookLength = Duration.zero,
  }) {
    final target = book ?? _activeBook;
    if (target == null) return;
    if (_activeChapterTitle == chapterTitle &&
        _activeChapterIndex == chapterIndex &&
        _activeChapterCount == chapterCount &&
        _hasChapters == hasChapters &&
        _chapterModeActive == (chapterModeActive && hasChapters) &&
        _chapterStart == chapterStart &&
        _chapterEnd == chapterEnd &&
        _bookStart == bookStart &&
        _bookLength == bookLength &&
        _skipBackSeconds == skipBackSeconds &&
        _skipForwardSeconds == skipForwardSeconds &&
        _activeBook?.id == target.id) {
      return;
    }
    setMetadata(
      book: target,
      chapterTitle: chapterTitle,
      chapterIndex: chapterIndex,
      chapterCount: chapterCount,
      hasChapters: hasChapters,
      chapterModeActive: chapterModeActive,
      chapterStart: chapterStart,
      chapterEnd: chapterEnd,
      skipBackSeconds: skipBackSeconds,
      skipForwardSeconds: skipForwardSeconds,
      bookStart: bookStart,
      bookLength: bookLength,
    );
  }

  static String _rewindDrawableFor(int seconds) => switch (seconds) {
    10 => 'drawable/ic_replay_10',
    30 => 'drawable/ic_replay_30',
    _ => 'drawable/ic_replay_15',
  };

  static String _forwardDrawableFor(int seconds) => switch (seconds) {
    10 => 'drawable/ic_forward_10',
    15 => 'drawable/ic_forward_15',
    45 => 'drawable/ic_forward_45',
    60 => 'drawable/ic_forward_60',
    _ => 'drawable/ic_forward_30',
  };

  void _broadcastState() {
    final playing = _player.playing;
    final proc = _player.processingState;

    final rewindControl = MediaControl(
      androidIcon: _rewindDrawableFor(_skipBackSeconds),
      label: 'Rewind ${_skipBackSeconds}s',
      action: MediaAction.rewind,
    );
    final forwardControl = MediaControl(
      androidIcon: _forwardDrawableFor(_skipForwardSeconds),
      label: 'Forward ${_skipForwardSeconds}s',
      action: MediaAction.fastForward,
    );
    final previousChapterControl = MediaControl.custom(
      androidIcon: 'drawable/audio_service_skip_previous',
      label: 'Previous chapter',
      name: 'previous_chapter',
    );
    final nextChapterControl = MediaControl.custom(
      androidIcon: 'drawable/audio_service_skip_next',
      label: 'Next chapter',
      name: 'next_chapter',
    );

    // Order Android 13+ / One UI custom actions so Rewind & Forward occupy the
    // inner prev/next slots around Play/Pause and Previous/Next chapter sit on
    // the outer left/right slots: [Prev Ch, Rewind, Play/Pause, Forward, Next Ch].
    final controls = <MediaControl>[
      rewindControl,
      forwardControl,
      if (playing) MediaControl.pause else MediaControl.play,
      if (_hasChapters) previousChapterControl,
      if (_hasChapters) nextChapterControl,
    ];

    final compactIndices = const [0, 1, 2];

    final systemActions = <MediaAction>{
      MediaAction.seek,
      MediaAction.rewind,
      MediaAction.fastForward,
      MediaAction.seekBackward,
      MediaAction.seekForward,
    };

    playbackState.add(
      playbackState.value.copyWith(
        controls: controls,
        systemActions: systemActions,
        androidCompactActionIndices: compactIndices,
        processingState: switch (proc) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _toNotificationPosition(_player.position),
        bufferedPosition: _toNotificationPosition(_player.bufferedPosition),
        speed: _player.speed,
      ),
    );

    final active = _activeBook;
    if (active != null) {
      final totalDur = _player.duration ?? active.effectiveDuration;
      customEvent.add({
        'event': 'prologue_state',
        'bookId': active.id,
        'workId': active.chapterMatch?.workId ?? '',
        'bookTitle': active.displayTitle,
        'bookAuthor': active.displayAuthor,
        'bookPositionMs': _player.position.inMilliseconds,
        'bookDurationMs': totalDur?.inMilliseconds ?? 0,
        'chapterIndex': _activeChapterIndex,
        'chapterCount': _activeChapterCount,
        'chapterTitle': _activeChapterTitle ?? '',
        'chapterStartMs': _chapterStart.inMilliseconds,
        'chapterEndMs': _chapterEnd.inMilliseconds,
        'playbackSpeed': _player.speed,
        'isPlaying': playing,
      });
    }
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) async {
    Duration target;
    if (_chapterModeActive && _chapterDuration > Duration.zero) {
      final rel = position.isNegative ? Duration.zero : position;
      final clampedRel = rel > _chapterDuration ? _chapterDuration : rel;
      target = _chapterStart + clampedRel;
    } else {
      // Before this file or past its end, in a book of several files, is in
      // another of them: [onSeekAbsolute] opens it.
      target = (position.isNegative ? Duration.zero : position) - _bookStart;
    }

    if (onSeekAbsolute != null) {
      await onSeekAbsolute!(target);
    } else {
      await seekAbsolute(target);
    }
  }

  Future<void> seekAbsolute(Duration position) async {
    final safePos = position.isNegative ? Duration.zero : position;
    await _player.seek(safePos);
  }

  @override
  Future<void> setSpeed(double speed) =>
      _player.setSpeed(speed.clamp(0.5, 2.5));

  @override
  Future<void> rewind() async {
    if (onRewind != null) {
      await onRewind!();
    } else {
      await seekAbsolute(_player.position - const Duration(seconds: 15));
    }
  }

  @override
  Future<void> fastForward() async {
    if (onFastForward != null) {
      await onFastForward!();
    } else {
      await seekAbsolute(_player.position + const Duration(seconds: 30));
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (onSkipToPrevious != null) {
      await onSkipToPrevious!();
    } else {
      await rewind();
    }
  }

  @override
  Future<void> skipToNext() async {
    if (onSkipToNext != null) {
      await onSkipToNext!();
    } else {
      await fastForward();
    }
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    if (onPlayFromMediaId != null) {
      await onPlayFromMediaId!(mediaId, extras);
    }
  }

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    switch (name) {
      case 'previous_chapter':
        await skipToPrevious();
      case 'next_chapter':
        await skipToNext();
      default:
        if (onBridgeCommand != null) {
          return onBridgeCommand!(name, extras);
        }
    }
    return null;
  }

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  Future<void> dispose() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _player.dispose();
  }
}

class JustAudioPlayerEngine implements AudiobookPlayerEngine {
  JustAudioPlayerEngine({
    AudiobookAudioHandler? handler,
    DriveStreamCache? streamCache,
  }) : _handler = handler ?? AudiobookAudioHandler(),
       _ownsHandler = handler == null,
       _streamCache = streamCache ?? DriveStreamCache();

  final DriveStreamCache _streamCache;

  final AudiobookAudioHandler _handler;
  final bool _ownsHandler;
  bool _initialized = false;

  AudioPlayer get _player => _handler.player;

  @override
  Stream<Duration> get positionStream => _player.positionStream;

  @override
  Stream<Duration?> get durationStream => _player.durationStream;

  @override
  Stream<bool> get playingStream => _player.playingStream;

  @override
  Stream<bool> get completedStream => _player.processingStateStream
      .map((state) => state == ProcessingState.completed)
      .distinct();

  @override
  Stream<double> get speedStream => _player.speedStream;

  @override
  Duration get currentPosition => _player.position;

  @override
  Duration? get currentDuration => _player.duration;

  @override
  bool get isPlaying => _player.playing;

  @override
  double get currentSpeed => _player.speed;

  @override
  void configureNotificationCallbacks({
    Future<void> Function()? onRewind,
    Future<void> Function()? onFastForward,
    Future<void> Function()? onSkipToPrevious,
    Future<void> Function()? onSkipToNext,
    Future<void> Function(Duration target)? onSeekAbsolute,
  }) {
    _handler.onRewind = onRewind;
    _handler.onFastForward = onFastForward;
    _handler.onSkipToPrevious = onSkipToPrevious;
    _handler.onSkipToNext = onSkipToNext;
    _handler.onSeekAbsolute = onSeekAbsolute;
  }

  @override
  void configureBridgeCallbacks({
    Future<void> Function(String mediaId, Map<String, dynamic>? extras)?
    onPlayFromMediaId,
    Future<dynamic> Function(String name, Map<String, dynamic>? extras)?
    onBridgeCommand,
  }) {
    _handler.onPlayFromMediaId = onPlayFromMediaId;
    _handler.onBridgeCommand = onBridgeCommand;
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
    _handler.refreshChapterMetadata(
      book: book,
      chapterTitle: chapterTitle,
      chapterIndex: chapterIndex,
      chapterCount: chapterCount,
      hasChapters: hasChapters,
      chapterModeActive: chapterModeActive,
      chapterStart: chapterStart,
      chapterEnd: chapterEnd,
      skipBackSeconds: skipBackSeconds,
      skipForwardSeconds: skipForwardSeconds,
      bookStart: bookStart,
      bookLength: bookLength,
    );
  }

  @override
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    // Once per app start: keeps the kept stream parts within their limit.
    unawaited(_streamCache.trim().catchError((Object _) {}));
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.speech());
  }

  @override
  Future<void> load(
    Audiobook book, {
    Duration initialPosition = Duration.zero,
  }) async {
    await init();

    final idx = book.chapterIndexAt(initialPosition);
    final chapterTitle = idx >= 0 && idx < book.chapters.length
        ? book.chapters[idx].title
        : null;
    final (chStart, chEnd) = book.chapterRangeAt(idx, book.effectiveDuration);

    _handler.setMetadata(
      book: book,
      chapterTitle: chapterTitle,
      chapterIndex: idx,
      chapterCount: book.chapters.length,
      hasChapters: book.chapters.isNotEmpty,
      chapterModeActive: book.chapters.isNotEmpty,
      chapterStart: chStart,
      chapterEnd: chEnd,
    );

    if (book.isDrive && !book.isDownloaded) {
      // Reaches the file first, so one that can't be played says why
      // instead of the player's bare "Source error".
      await _streamCache.sizeOf(book.driveFileId!);
    }
    await _player.setAudioSource(
      audioSourceFor(book, cache: _streamCache),
      initialPosition: initialPosition > Duration.zero
          ? initialPosition
          : Duration.zero,
    );
    await _player.setSpeed(book.playbackSpeed);
  }

  @override
  Future<void> play() => _handler.play();

  @override
  Future<void> pause() => _handler.pause();

  @override
  Future<void> seek(Duration position) => _handler.seekAbsolute(position);

  @override
  Future<void> setSpeed(double speed) => _handler.setSpeed(speed);

  @override
  Future<void> dispose() async {
    if (_ownsHandler) {
      await _handler.dispose();
    }
  }
}

/// Where [book] plays from: its file, or for a streamed book not
/// downloaded, a stream, through [cache] when given so the parts already
/// fetched are read from the phone.
AudioSource audioSourceFor(Audiobook book, {DriveStreamCache? cache}) {
  if (book.isDrive && !book.isDownloaded) {
    if (cache != null) return CachedDriveAudioSource(book.driveFileId!, cache);
    return AudioSource.uri(driveStreamUri(book.driveFileId!));
  }
  return AudioSource.file(book.filePath);
}
