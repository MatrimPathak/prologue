import 'dart:convert';

class AudiobookChapter {
  const AudiobookChapter({required this.start, required this.title});

  final Duration start;
  final String title;

  Map<String, dynamic> toJson() => {
    'startMs': start.inMilliseconds,
    'title': title,
  };

  factory AudiobookChapter.fromJson(Map<String, dynamic> json) =>
      AudiobookChapter(
        start: Duration(milliseconds: (json['startMs'] as num?)?.toInt() ?? 0),
        title: (json['title'] as String?) ?? 'Chapter',
      );
}

class AudiobookBookmark {
  const AudiobookBookmark({
    required this.id,
    required this.position,
    required this.note,
    required this.createdAt,
  });

  final String id;
  final Duration position;
  final String note;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'positionMs': position.inMilliseconds,
    'note': note,
    'createdAt': createdAt.toIso8601String(),
  };

  factory AudiobookBookmark.fromJson(Map<String, dynamic> json) =>
      AudiobookBookmark(
        id: (json['id'] as String?) ?? '',
        position: Duration(
          milliseconds: (json['positionMs'] as num?)?.toInt() ?? 0,
        ),
        note: (json['note'] as String?) ?? '',
        createdAt:
            DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
            DateTime.now(),
      );
}

/// Book metadata fetched from the companion Chapter app's Firestore database.
class ChapterBookDetails {
  const ChapterBookDetails({
    required this.workId,
    required this.title,
    this.subtitle,
    this.authors = const [],
    this.narrator,
    this.description,
    this.coverUrl,
    this.seriesName,
    this.seriesPosition,
    this.genres = const [],
    this.firstPublishedYear,
    this.rating,
    this.readingStatus,
    this.publisher,
    this.audioDurationSec,
    this.pageCount,
    this.hasAudiobookCover = false,
    this.audiobookEditionId,
    this.partOfId,
    this.partNumber,
    this.partOfTitle,
    this.activeReadThroughId,
    this.audioProgressSec,
    this.audioProgressRecordedAt,
    this.driveFileIds = const [],
    this.partTitles = const [],
    this.containedTitles = const [],
    this.collectedInTitles = const [],
  });

  final String workId;
  final String title;
  final String? subtitle;
  final List<String> authors;
  final String? narrator;
  final String? description;
  final String? coverUrl;
  final String? seriesName;
  final double? seriesPosition;
  final List<String> genres;
  final int? firstPublishedYear;
  final double? rating;
  final String? readingStatus;
  final String? publisher;
  final int? audioDurationSec;
  final int? pageCount;
  final bool hasAudiobookCover;
  final String? audiobookEditionId;

  /// For a part of a book published in parts (A Storm of Swords: Steel and
  /// Snow): the whole book's id in Chapter's catalogue, and which part.
  final String? partOfId;
  final int? partNumber;
  final String? partOfTitle;
  final String? activeReadThroughId;
  final int? audioProgressSec;
  final DateTime? audioProgressRecordedAt;

  /// Google Drive file ids of the audiobook edition's audio, in playing
  /// order, set in Chapter's admin site. Prologue streams them.
  final List<String> driveFileIds;

  /// The titles of the parts a whole book is also published in, in order
  /// (A Storm of Swords: Steel and Snow, Blood and Gold).
  final List<String> partTitles;

  /// On a book that collects others: their titles, in order (Bound and
  /// Unbound holds Bound and Unbound).
  final List<String> containedTitles;

  /// The titles of the books that collect this one.
  final List<String> collectedInTitles;

  String get authorsLabel => authors.join(', ');

  String? get seriesLabel {
    if (seriesName == null || seriesName!.trim().isEmpty) return null;
    if (seriesPosition == null) return seriesName;
    final pos = seriesPosition!;
    final formatted = pos == pos.roundToDouble()
        ? pos.toInt().toString()
        : pos.toString();
    return '$seriesName #$formatted';
  }

  Map<String, dynamic> toJson() => {
    'workId': workId,
    'title': title,
    'subtitle': subtitle,
    'authors': authors,
    'narrator': narrator,
    'description': description,
    'coverUrl': coverUrl,
    'seriesName': seriesName,
    'seriesPosition': seriesPosition,
    'genres': genres,
    'firstPublishedYear': firstPublishedYear,
    'rating': rating,
    'readingStatus': readingStatus,
    'publisher': publisher,
    'audioDurationSec': audioDurationSec,
    'pageCount': pageCount,
    'hasAudiobookCover': hasAudiobookCover,
    'audiobookEditionId': audiobookEditionId,
    'partOfId': partOfId,
    'partNumber': partNumber,
    'partOfTitle': partOfTitle,
    'activeReadThroughId': activeReadThroughId,
    'audioProgressSec': audioProgressSec,
    'audioProgressRecordedAt': audioProgressRecordedAt?.toIso8601String(),
    'driveFileIds': driveFileIds,
    'partTitles': partTitles,
    'containedTitles': containedTitles,
    'collectedInTitles': collectedInTitles,
  };

  factory ChapterBookDetails.fromJson(Map<String, dynamic> json) {
    final audioDurationSec = (json['audioDurationSec'] as num?)?.toInt();
    return ChapterBookDetails(
      workId: (json['workId'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      subtitle: json['subtitle'] as String?,
      authors: ((json['authors'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      narrator: json['narrator'] as String?,
      description: json['description'] as String?,
      coverUrl: json['coverUrl'] as String?,
      seriesName: json['seriesName'] as String?,
      seriesPosition: (json['seriesPosition'] as num?)?.toDouble(),
      genres: ((json['genres'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      firstPublishedYear: (json['firstPublishedYear'] as num?)?.toInt(),
      rating: (json['rating'] as num?)?.toDouble(),
      readingStatus: json['readingStatus'] as String?,
      publisher: json['publisher'] as String?,
      audioDurationSec: audioDurationSec,
      pageCount: (json['pageCount'] as num?)?.toInt(),
      hasAudiobookCover:
          (json['hasAudiobookCover'] as bool?) ??
          (audioDurationSec != null && audioDurationSec > 0),
      audiobookEditionId: json['audiobookEditionId'] as String?,
      partOfId: json['partOfId'] as String?,
      partNumber: (json['partNumber'] as num?)?.toInt(),
      partOfTitle: json['partOfTitle'] as String?,
      activeReadThroughId: json['activeReadThroughId'] as String?,
      audioProgressSec: (json['audioProgressSec'] as num?)?.toInt(),
      audioProgressRecordedAt: json['audioProgressRecordedAt'] != null
          ? DateTime.tryParse(json['audioProgressRecordedAt'] as String)
          : null,
      driveFileIds: ((json['driveFileIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      partTitles: _titles(json['partTitles']),
      containedTitles: _titles(json['containedTitles']),
      collectedInTitles: _titles(json['collectedInTitles']),
    );
  }

  static List<String> _titles(Object? raw) => raw is List
      ? raw.whereType<String>().where((t) => t.trim().isNotEmpty).toList()
      : const [];
}

class Audiobook {
  const Audiobook({
    required this.id,
    required this.filePath,
    required this.fileName,
    required this.fileSizeBytes,
    required this.title,
    this.author,
    this.narrator,
    this.album,
    this.genre,
    this.year,
    this.description,
    this.language,
    this.duration,
    this.bitrate,
    this.sampleRate,
    this.coverPath,
    this.chapters = const [],
    this.chapterMatch,
    this.chapterMatchManual = false,
    this.position = Duration.zero,
    this.lastPlayedAt,
    this.playbackSpeed = 1.0,
    this.isCompleted = false,
    this.completedChapters = const [],
    this.bookmarks = const [],
    this.hasEmbeddedTitle = false,
    this.driveFileId,
  });

  final String id;

  /// A local file's path. For a Drive book ([driveFileId] set): its
  /// downloaded copy, or empty while it is only streamed.
  final String filePath;
  final String fileName;
  final int fileSizeBytes;

  /// Title extracted from file metadata (or cleaned filename fallback).
  final String title;
  final String? author;
  final String? narrator;
  final String? album;
  final String? genre;
  final int? year;
  final String? description;
  final String? language;
  final Duration? duration;
  final int? bitrate;
  final int? sampleRate;
  final String? coverPath;
  final List<AudiobookChapter> chapters;

  /// Enriched metadata linked from Chapter's Firestore library.
  final ChapterBookDetails? chapterMatch;
  final bool chapterMatchManual;

  final Duration position;
  final DateTime? lastPlayedAt;
  final double playbackSpeed;
  final bool isCompleted;
  final List<int> completedChapters;
  final List<AudiobookBookmark> bookmarks;
  final bool hasEmbeddedTitle;

  /// Set for a book streamed from Google Drive (linked in Chapter's admin
  /// site) rather than found in the Audiobooks folder.
  final String? driveFileId;

  bool get isDrive => driveFileId != null;

  /// A Drive book saved on the phone for offline listening.
  bool get isDownloaded => isDrive && filePath.isNotEmpty;

  String get displayTitle {
    if (chapterMatch != null && chapterMatch!.title.trim().isNotEmpty) {
      return chapterMatch!.title;
    }
    return title;
  }

  String? get displaySubtitle => chapterMatch?.subtitle;

  String get displayAuthor {
    if (chapterMatch != null && chapterMatch!.authors.isNotEmpty) {
      return chapterMatch!.authorsLabel;
    }
    if (author != null && author!.trim().isNotEmpty) {
      return author!;
    }
    return 'Unknown Author';
  }

  String? get displayNarrator {
    final candidate =
        (chapterMatch?.narrator != null &&
            chapterMatch!.narrator!.trim().isNotEmpty)
        ? chapterMatch!.narrator
        : narrator;
    if (candidate == null || candidate.trim().isEmpty) return null;
    if (candidate.trim().toLowerCase() == displayAuthor.trim().toLowerCase()) {
      return null;
    }
    return candidate;
  }

  String? get displaySeries => chapterMatch?.seriesLabel ?? album;

  String? get displayDescription {
    if (chapterMatch?.description != null &&
        chapterMatch!.description!.trim().isNotEmpty) {
      return chapterMatch!.description;
    }
    return description;
  }

  List<String> get displayGenres {
    final chapterGenres = chapterMatch?.genres ?? const <String>[];
    if (chapterGenres.isNotEmpty) {
      return chapterGenres.toSet().toList();
    }
    if (genre != null && genre!.trim().isNotEmpty) {
      return [genre!.trim()];
    }
    return const [];
  }

  int? get displayYear => chapterMatch?.firstPublishedYear ?? year;

  bool get hasLocalCover => coverPath != null && coverPath!.isNotEmpty;

  bool get hasChapterAudiobookCover =>
      chapterMatch?.hasAudiobookCover == true &&
      chapterMatch?.coverUrl != null &&
      chapterMatch!.coverUrl!.trim().isNotEmpty;

  /// Cover URL to display:
  /// 1. Chapter audiobook/audible edition cover when available.
  /// 2. Keep local embedded audiobook cover if Chapter only provides a non-audiobook fallback cover.
  /// 3. Otherwise fall back to Chapter's cover URL when no local cover exists.
  String? get displayCoverUrl {
    final chapterUrl = chapterMatch?.coverUrl?.trim();
    if (chapterUrl == null || chapterUrl.isEmpty) return null;
    if (chapterMatch!.hasAudiobookCover || !hasLocalCover) {
      return chapterUrl;
    }
    return null;
  }

  /// Default width/height aspect ratio for the active cover source:
  /// `1.0` (square) for audiobook/embedded covers, `2/3` for print fallback covers.
  double get defaultCoverAspectRatio {
    final url = displayCoverUrl;
    if (url != null) {
      return hasChapterAudiobookCover ? 1.0 : 2 / 3;
    }
    return 1.0;
  }

  double? get displayRating => chapterMatch?.rating;

  String? get displayReadingStatus => chapterMatch?.readingStatus;

  bool get isInProgress =>
      !isCompleted && position > const Duration(seconds: 1);

  /// Listened to at all: finished, a position past the start, or a chapter
  /// marked finished. Books not started show no progress bar or percentage.
  bool get hasStarted =>
      isCompleted ||
      position > const Duration(seconds: 1) ||
      completedChapters.isNotEmpty;

  Duration? get effectiveDuration {
    if (duration != null && duration! > Duration.zero) return duration;
    final sec = chapterMatch?.audioDurationSec;
    if (sec != null && sec > 0) return Duration(seconds: sec);
    return null;
  }

  bool isChapterCompleted(int index) =>
      isCompleted || completedChapters.contains(index);

  int get completedChapterCount => isCompleted
      ? chapters.length
      : completedChapters
            .where((i) => i >= 0 && i < chapters.length)
            .toSet()
            .length;

  double get progress {
    if (isCompleted) return 1;
    if (chapters.isNotEmpty) {
      return (completedChapterCount / chapters.length).clamp(0.0, 1.0);
    }
    final total = effectiveDuration;
    if (total == null || total <= Duration.zero) return 0;
    return (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
  }

  Duration? remainingWith({
    Duration? positionOverride,
    Duration? totalDurationOverride,
  }) {
    final total = totalDurationOverride ?? effectiveDuration;
    if (total == null) return null;
    if (isCompleted) return Duration.zero;
    final activePos = positionOverride ?? position;
    if (chapters.isEmpty) {
      final rem = total - activePos;
      return rem.isNegative ? Duration.zero : rem;
    }

    var unread = Duration.zero;
    final activeIdx = chapterIndexAt(activePos);
    for (var i = 0; i < chapters.length; i++) {
      if (isChapterCompleted(i)) continue;
      final (chStart, chEnd) = chapterRangeAt(i, total);
      final chDur = chEnd > chStart ? chEnd - chStart : Duration.zero;
      if (i == activeIdx && chDur > Duration.zero) {
        final rawElapsed = activePos - chStart;
        final elapsed = rawElapsed.isNegative
            ? Duration.zero
            : (rawElapsed > chDur ? chDur : rawElapsed);
        unread += chDur - elapsed;
      } else {
        unread += chDur;
      }
    }
    return unread.isNegative ? Duration.zero : unread;
  }

  Duration? get remaining => remainingWith();

  String get fileExtension {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toUpperCase();
  }

  /// Returns the zero-based chapter index containing [pos], or `-1` if this
  /// audiobook has no embedded chapters.
  int chapterIndexAt(Duration pos) {
    if (chapters.isEmpty) return -1;
    for (var i = chapters.length - 1; i >= 0; i--) {
      if (pos >= chapters[i].start) return i;
    }
    return 0;
  }

  /// Returns the `(start, end)` timestamp bounds for chapter [index].
  (Duration, Duration) chapterRangeAt(int index, Duration? totalDuration) {
    if (chapters.isEmpty) {
      return (Duration.zero, totalDuration ?? Duration.zero);
    }
    final safeIdx = index.clamp(0, chapters.length - 1);
    final start = chapters[safeIdx].start;
    final rawEnd = safeIdx + 1 < chapters.length
        ? chapters[safeIdx + 1].start
        : (totalDuration ?? start);
    final end = rawEnd < start ? start : rawEnd;
    return (start, end);
  }

  Audiobook copyWith({
    String? id,
    String? filePath,
    String? fileName,
    int? fileSizeBytes,
    String? title,
    String? author,
    String? narrator,
    String? album,
    String? genre,
    int? year,
    String? description,
    String? language,
    Duration? duration,
    int? bitrate,
    int? sampleRate,
    String? coverPath,
    bool clearCoverPath = false,
    List<AudiobookChapter>? chapters,
    ChapterBookDetails? chapterMatch,
    bool clearChapterMatch = false,
    bool? chapterMatchManual,
    Duration? position,
    DateTime? lastPlayedAt,
    bool clearLastPlayedAt = false,
    double? playbackSpeed,
    bool? isCompleted,
    List<int>? completedChapters,
    List<AudiobookBookmark>? bookmarks,
    bool? hasEmbeddedTitle,
    String? driveFileId,
  }) {
    return Audiobook(
      id: id ?? this.id,
      filePath: filePath ?? this.filePath,
      fileName: fileName ?? this.fileName,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      title: title ?? this.title,
      author: author ?? this.author,
      narrator: narrator ?? this.narrator,
      album: album ?? this.album,
      genre: genre ?? this.genre,
      year: year ?? this.year,
      description: description ?? this.description,
      language: language ?? this.language,
      duration: duration ?? this.duration,
      bitrate: bitrate ?? this.bitrate,
      sampleRate: sampleRate ?? this.sampleRate,
      coverPath: clearCoverPath ? null : (coverPath ?? this.coverPath),
      chapters: chapters ?? this.chapters,
      chapterMatch: clearChapterMatch
          ? null
          : (chapterMatch ?? this.chapterMatch),
      chapterMatchManual: chapterMatchManual ?? this.chapterMatchManual,
      position: position ?? this.position,
      lastPlayedAt: clearLastPlayedAt
          ? null
          : (lastPlayedAt ?? this.lastPlayedAt),
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      isCompleted: isCompleted ?? this.isCompleted,
      completedChapters: completedChapters ?? this.completedChapters,
      bookmarks: bookmarks ?? this.bookmarks,
      hasEmbeddedTitle: hasEmbeddedTitle ?? this.hasEmbeddedTitle,
      driveFileId: driveFileId ?? this.driveFileId,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'filePath': filePath,
    'fileName': fileName,
    'fileSizeBytes': fileSizeBytes,
    'title': title,
    'author': author,
    'narrator': narrator,
    'album': album,
    'genre': genre,
    'year': year,
    'description': description,
    'language': language,
    'durationMs': duration?.inMilliseconds,
    'bitrate': bitrate,
    'sampleRate': sampleRate,
    'coverPath': coverPath,
    'chapters': chapters.map((c) => c.toJson()).toList(),
    'chapterMatch': chapterMatch?.toJson(),
    'chapterMatchManual': chapterMatchManual,
    'positionMs': position.inMilliseconds,
    'lastPlayedAt': lastPlayedAt?.toIso8601String(),
    'playbackSpeed': playbackSpeed,
    'isCompleted': isCompleted,
    'completedChapters': completedChapters,
    'bookmarks': bookmarks.map((b) => b.toJson()).toList(),
    'hasEmbeddedTitle': hasEmbeddedTitle,
    'driveFileId': driveFileId,
  };

  factory Audiobook.fromJson(Map<String, dynamic> json) => Audiobook(
    id: (json['id'] as String?) ?? '',
    filePath: (json['filePath'] as String?) ?? '',
    fileName: (json['fileName'] as String?) ?? '',
    fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt() ?? 0,
    title: (json['title'] as String?) ?? 'Untitled Audiobook',
    author: json['author'] as String?,
    narrator: json['narrator'] as String?,
    album: json['album'] as String?,
    genre: json['genre'] as String?,
    year: (json['year'] as num?)?.toInt(),
    description: json['description'] as String?,
    language: json['language'] as String?,
    duration: json['durationMs'] != null
        ? Duration(milliseconds: (json['durationMs'] as num).toInt())
        : null,
    bitrate: (json['bitrate'] as num?)?.toInt(),
    sampleRate: (json['sampleRate'] as num?)?.toInt(),
    coverPath: json['coverPath'] as String?,
    chapters: ((json['chapters'] as List?) ?? const [])
        .map(
          (e) => AudiobookChapter.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList(),
    chapterMatch: json['chapterMatch'] != null
        ? ChapterBookDetails.fromJson(
            Map<String, dynamic>.from(json['chapterMatch'] as Map),
          )
        : null,
    chapterMatchManual: (json['chapterMatchManual'] as bool?) ?? false,
    position: Duration(
      milliseconds: (json['positionMs'] as num?)?.toInt() ?? 0,
    ),
    lastPlayedAt: json['lastPlayedAt'] != null
        ? DateTime.tryParse(json['lastPlayedAt'] as String)
        : null,
    playbackSpeed: (json['playbackSpeed'] as num?)?.toDouble() ?? 1.0,
    isCompleted: (json['isCompleted'] as bool?) ?? false,
    completedChapters: ((json['completedChapters'] as List?) ?? const [])
        .map((e) => (e as num).toInt())
        .toList(),
    bookmarks: ((json['bookmarks'] as List?) ?? const [])
        .map(
          (e) =>
              AudiobookBookmark.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList(),
    hasEmbeddedTitle: (json['hasEmbeddedTitle'] as bool?) ?? false,
    driveFileId: json['driveFileId'] as String?,
  );

  static String encodeList(List<Audiobook> books) =>
      jsonEncode(books.map((b) => b.toJson()).toList());

  static List<Audiobook> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => Audiobook.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }
}
