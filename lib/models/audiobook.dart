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

/// One audiobook edition of a book that has several: the 10th anniversary
/// recording by one narrator, or the dramatised one with a full cast.
class BookRecording {
  const BookRecording({
    required this.id,
    this.title,
    this.subtitle,
    this.narrators = const [],
    this.publisher,
    this.coverUrl,
    this.durationSec,
    this.driveFileIds = const [],
    this.editionId,
    this.isMain = false,
    this.progressSec,
    this.progressRecordedAt,
  });

  /// The edition's id in Chapter's catalogue.
  final String id;

  /// The edition's own title, when it isn't the book's.
  final String? title;
  final String? subtitle;
  final List<String> narrators;
  final String? publisher;
  final String? coverUrl;
  final int? durationSec;

  /// Its audio on Google Drive, in playing order; empty when none is linked.
  final List<String> driveFileIds;

  /// The reader's edition in Chapter that listening to it is logged on.
  final String? editionId;

  /// The one Chapter's reader chose, else the first with audio: listening
  /// logged on no known recording counts as this one.
  final bool isMain;

  /// The latest place logged on this recording in Chapter.
  final int? progressSec;
  final DateTime? progressRecordedAt;

  bool get isAvailable => driveFileIds.isNotEmpty;

  /// Who reads it: "Elizabeth Evans", or "Full cast".
  String? get narratorsLabel => narrators.isEmpty
      ? null
      : narrators.length > 3
      ? 'Full cast'
      : narrators.join(', ');

  /// What tells it apart from the book's other recordings.
  String get label => narratorsLabel ?? title ?? publisher ?? 'Audiobook';

  BookRecording withProgress(({int sec, DateTime recordedAt})? place) =>
      BookRecording(
        id: id,
        title: title,
        subtitle: subtitle,
        narrators: narrators,
        publisher: publisher,
        coverUrl: coverUrl,
        durationSec: durationSec,
        driveFileIds: driveFileIds,
        editionId: editionId,
        isMain: isMain,
        progressSec: place?.sec,
        progressRecordedAt: place?.recordedAt,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'narrators': narrators,
    'publisher': publisher,
    'coverUrl': coverUrl,
    'durationSec': durationSec,
    'driveFileIds': driveFileIds,
    'editionId': editionId,
    'isMain': isMain,
    'progressSec': progressSec,
    'progressRecordedAt': progressRecordedAt?.toIso8601String(),
  };

  factory BookRecording.fromJson(Map<String, dynamic> json) => BookRecording(
    id: (json['id'] as String?) ?? '',
    title: json['title'] as String?,
    subtitle: json['subtitle'] as String?,
    narrators: ChapterBookDetails._titles(json['narrators']),
    publisher: json['publisher'] as String?,
    coverUrl: json['coverUrl'] as String?,
    durationSec: (json['durationSec'] as num?)?.toInt(),
    driveFileIds: ChapterBookDetails._titles(json['driveFileIds']),
    editionId: json['editionId'] as String?,
    isMain: json['isMain'] == true,
    progressSec: (json['progressSec'] as num?)?.toInt(),
    progressRecordedAt: DateTime.tryParse('${json['progressRecordedAt']}'),
  );
}

/// The latest audio place logged in Chapter on each edition, by edition id.
typedef PlacesByEdition = Map<String, ({int sec, DateTime recordedAt})>;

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
    this.statusChangedAt,
    this.startedAt,
    this.finishedAt,
    this.driveFileIds = const [],
    this.partTitles = const [],
    this.containedTitles = const [],
    this.collectedInTitles = const [],
    this.recordings = const [],
    this.recordingId,
    this.isMainRecording = true,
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

  /// When [readingStatus] last changed in Chapter.
  final DateTime? statusChangedAt;

  /// The dates of the reader's current (else latest) read of this book.
  final DateTime? startedAt;
  final DateTime? finishedAt;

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

  /// The book's audiobook editions, the main one first, when it has more
  /// than one. Empty on the details of one recording ([forRecording]).
  final List<BookRecording> recordings;

  /// Which recording these are the details of (narrator, publisher, cover,
  /// length, files and place); null for a book with only one.
  final String? recordingId;
  final bool isMainRecording;

  /// This book as one of its [recordings]; itself when it has no such one.
  ChapterBookDetails forRecording(String? id) {
    final r = recordings.where((r) => r.id == id).firstOrNull;
    if (r == null) return this;
    // A place from before the current read (or, for a finished book, from
    // the read that finished it) isn't where this recording is now.
    final at = r.progressRecordedAt;
    final putAway =
        !r.isMain &&
        at != null &&
        (readingStatus == 'read'
            ? !(statusChangedAt?.isBefore(at) ?? false)
            : startedAt != null &&
                  at.isBefore(startedAt!.subtract(const Duration(days: 1))));
    return ChapterBookDetails.fromJson({
      ...toJson(),
      'recordings': null,
      'recordingId': r.id,
      'isMainRecording': r.isMain,
      'subtitle': r.subtitle,
      'narrator': r.narratorsLabel,
      'publisher': r.publisher,
      'coverUrl': r.coverUrl ?? coverUrl,
      'hasAudiobookCover': r.coverUrl != null,
      'audioDurationSec': r.durationSec,
      'driveFileIds': r.driveFileIds,
      'audiobookEditionId': r.editionId ?? r.id,
      'audioProgressSec': putAway ? null : r.progressSec,
      'audioProgressRecordedAt': putAway ? null : at?.toIso8601String(),
    });
  }

  /// [recordings] with the latest place logged on each. What was logged on
  /// an edition that is none of them counts as the main one.
  static List<BookRecording> placed(
    List<BookRecording> recordings,
    PlacesByEdition places,
  ) {
    final known = {
      for (final r in recordings)
        if (!r.isMain) ...[r.id, ?r.editionId],
    };
    ({int sec, DateTime recordedAt})? latest(bool Function(String id) on) {
      ({int sec, DateTime recordedAt})? best;
      for (final MapEntry(:key, :value) in places.entries) {
        if (!on(key)) continue;
        if (best == null || value.recordedAt.isAfter(best.recordedAt)) {
          best = value;
        }
      }
      return best;
    }

    return [
      for (final r in recordings)
        r.withProgress(
          latest(
            (id) => r.isMain
                ? !known.contains(id)
                : id == r.id || id == r.editionId,
          ),
        ),
    ];
  }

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
    'statusChangedAt': statusChangedAt?.toIso8601String(),
    'startedAt': startedAt?.toIso8601String(),
    'finishedAt': finishedAt?.toIso8601String(),
    'driveFileIds': driveFileIds,
    'partTitles': partTitles,
    'containedTitles': containedTitles,
    'collectedInTitles': collectedInTitles,
    'recordings': [for (final r in recordings) r.toJson()],
    'recordingId': recordingId,
    'isMainRecording': isMainRecording,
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
      statusChangedAt: json['statusChangedAt'] != null
          ? DateTime.tryParse(json['statusChangedAt'] as String)
          : null,
      startedAt: json['startedAt'] != null
          ? DateTime.tryParse(json['startedAt'] as String)
          : null,
      finishedAt: json['finishedAt'] != null
          ? DateTime.tryParse(json['finishedAt'] as String)
          : null,
      driveFileIds: ((json['driveFileIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      partTitles: _titles(json['partTitles']),
      containedTitles: _titles(json['containedTitles']),
      collectedInTitles: _titles(json['collectedInTitles']),
      recordings: [
        if (json['recordings'] case final List all)
          for (final r in all)
            BookRecording.fromJson(Map<String, dynamic>.from(r as Map)),
      ],
      recordingId: json['recordingId'] as String?,
      isMainRecording: json['isMainRecording'] != false,
    );
  }

  /// This book with what the reader did to it in Chapter ([progress]):
  /// status, rating, dates and position. The catalogue details stay.
  ChapterBookDetails withDates(ReadDates dates) => ChapterBookDetails.fromJson({
    ...toJson(),
    'startedAt': dates.started?.toIso8601String(),
    'finishedAt': dates.finished?.toIso8601String(),
  });

  ChapterBookDetails withProgress(ChapterBookProgress progress) =>
      ChapterBookDetails.fromJson({
        ...toJson(),
        'readingStatus': progress.readingStatus,
        'statusChangedAt': progress.statusChangedAt?.toIso8601String(),
        'rating': progress.rating,
        'activeReadThroughId': progress.activeReadThroughId,
        'audioProgressSec': progress.audioProgressSec,
        'audioProgressRecordedAt': progress.audioProgressRecordedAt
            ?.toIso8601String(),
        'startedAt': progress.startedAt?.toIso8601String(),
        'finishedAt': progress.finishedAt?.toIso8601String(),
        'recordings': [
          for (final r in placed(recordings, progress.audioPlaces)) r.toJson(),
        ],
      });

  /// [readingStatus] in Chapter's words; `null` when it has none to show.
  String? get statusLabel => switch (readingStatus?.toLowerCase()) {
    'wanttoread' => 'Want to Read',
    'reading' => 'Reading',
    'read' => 'Read',
    'dnf' => 'Did not finish',
    _ => null,
  };

  ChapterBookDetails withStatus(String status) =>
      ChapterBookDetails.fromJson({...toJson(), 'readingStatus': status});

  static List<String> _titles(Object? raw) => raw is List
      ? raw.whereType<String>().where((t) => t.trim().isNotEmpty).toList()
      : const [];
}

/// When a read began and ended; `null` when not known.
typedef ReadDates = ({DateTime? started, DateTime? finished});

/// The reader's side of a Chapter book, without its catalogue details.
class ChapterBookProgress {
  const ChapterBookProgress({
    this.readingStatus,
    this.statusChangedAt,
    this.rating,
    this.activeReadThroughId,
    this.audioProgressSec,
    this.audioProgressRecordedAt,
    this.audioPlaces = const {},
    this.startedAt,
    this.finishedAt,
  });

  /// The same, for each audiobook edition apart.
  final PlacesByEdition audioPlaces;
  final String? readingStatus;
  final DateTime? statusChangedAt;
  final double? rating;
  final String? activeReadThroughId;
  final int? audioProgressSec;
  final DateTime? audioProgressRecordedAt;
  final DateTime? startedAt;
  final DateTime? finishedAt;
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
    this.resetAt,
    this.startedAt,
    this.finishedAt,
    this.playbackSpeed = 1.0,
    this.isCompleted = false,
    this.completedChapters = const [],
    this.chapterStops = const [],
    this.placeBeforeJump,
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

  /// When the book was last marked not started. Anything Chapter recorded
  /// up to then belongs to the listen that was put away.
  final DateTime? resetAt;

  /// When this listen started and finished on this phone. Chapter's dates
  /// come first when the book is linked.
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final double playbackSpeed;
  final bool isCompleted;
  final List<int> completedChapters;

  /// Where a chapter was left partway for another one, in milliseconds from
  /// the start of the file; at most one per chapter.
  final List<int> chapterStops;

  /// For a book without chapters, which can't tell what was skipped: where
  /// the listener was before a long jump, until they settle where they went.
  final Duration? placeBeforeJump;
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
    if (sec == null || sec <= 0) return null;
    // Chapter's length is the whole recording's: a file of several gets an
    // even share until its own length is read.
    final files = isDrive ? chapterMatch!.driveFileIds.length : 1;
    return files < 2
        ? Duration(seconds: sec)
        : atLeastItsChapters(Duration(seconds: sec) ~/ files);
  }

  /// [estimate] of this file's length, but no shorter than where its last
  /// chapter starts.
  Duration atLeastItsChapters(Duration estimate) =>
      chapters.isNotEmpty && chapters.last.start > estimate
      ? chapters.last.start
      : estimate;

  bool isChapterCompleted(int index) =>
      isCompleted || completedChapters.contains(index);

  int get completedChapterCount => isCompleted
      ? chapters.length
      : completedChapters
            .where((i) => i >= 0 && i < chapters.length)
            .toSet()
            .length;

  /// How far through the book the saved position is (0–1).
  double get progress => progressAt(position);

  /// How much of the book has been heard with playback at [at] (0–1), the
  /// same share Chapter is told. A book whose length isn't known falls back
  /// to its count of finished chapters.
  double progressAt(Duration at, {Duration? total}) {
    if (isCompleted) return 1;
    final length = total != null && total > Duration.zero
        ? total
        : effectiveDuration;
    if (length == null || length <= Duration.zero) {
      return chapters.isEmpty
          ? 0
          : (completedChapterCount / chapters.length).clamp(0.0, 1.0);
    }
    final heard = heardAt(at, total: length);
    return (heard.inMilliseconds / length.inMilliseconds).clamp(0.0, 1.0);
  }

  /// How much has been heard with playback at [at]: every finished chapter,
  /// and the part heard of a chapter that follows a finished one (or is the
  /// first). Chapters jumped over aren't counted, nor is one jumped into
  /// until it is finished. Listened straight through, this is [at] itself.
  Duration heardAt(Duration at, {Duration? total}) {
    if (chapters.isEmpty) return placeBeforeJump ?? at;
    final length = total ?? effectiveDuration;
    final current = chapterIndexAt(at);
    var heard = Duration.zero;
    for (var i = 0; i < chapters.length; i++) {
      final (start, end) = chapterRangeAt(i, length);
      if (isChapterCompleted(i)) {
        if (end > start) heard += end - start;
      } else if (i == 0 || isChapterCompleted(i - 1)) {
        final left = chapterResumeAt(i) - start;
        final now = i == current ? at - start : Duration.zero;
        heard += now > left ? now : left;
      }
    }
    return heard;
  }

  /// This book with [found] as its chapters. When it had none (or others),
  /// the chapters before its position are finished: they were heard before
  /// the file had chapters to tick.
  Audiobook withChapters(List<AudiobookChapter> found) {
    final same =
        found.length == chapters.length &&
        [
          for (var i = 0; i < found.length; i++)
            found[i].start == chapters[i].start,
        ].every((e) => e);
    final updated = copyWith(chapters: found);
    if (same || found.isEmpty) return updated;
    return updated.copyWith(
      completedChapters: List.generate(
        updated.chapterIndexAt(position),
        (i) => i,
      ),
    );
  }

  /// This freshly read file with the listening state of [previous], the same
  /// book as it was saved.
  Audiobook withListeningOf(Audiobook previous) =>
      previous.withChapters(chapters)._listeningOnto(this);

  Audiobook _listeningOnto(Audiobook file) => Audiobook.fromJson({
    ...file.toJson(),
    'positionMs': position.inMilliseconds,
    'lastPlayedAt': lastPlayedAt?.toIso8601String(),
    'resetAt': resetAt?.toIso8601String(),
    'startedAt': startedAt?.toIso8601String(),
    'finishedAt': finishedAt?.toIso8601String(),
    'playbackSpeed': playbackSpeed,
    'isCompleted': isCompleted,
    'completedChapters': completedChapters,
    'chapterStops': chapterStops,
    'placeBeforeJumpMs': placeBeforeJump?.inMilliseconds,
    'bookmarks': bookmarks.map((b) => b.toJson()).toList(),
  });

  /// This book, just changed from [before], with the dates that change means.
  Audiobook datedAfter(Audiobook before, DateTime now) {
    final started = !hasStarted
        ? null
        : before.hasStarted
        ? startedAt
        : startedAt ?? now;
    final finished = !isCompleted
        ? null
        : before.isCompleted
        ? finishedAt
        : now;
    if (started == startedAt && finished == finishedAt) return this;
    return copyWith(clearDates: true, startedAt: started, finishedAt: finished);
  }

  /// Repairs a book whose chapters arrived mid-listen before [withChapters]
  /// existed: its first chapters were never ticked, though every one since
  /// was. A gap further on is a chapter the reader skipped, and stays.
  Audiobook withMissedChaptersFinished() {
    if (!isInProgress || chapters.isEmpty) return this;
    final current = chapterIndexAt(position);
    final done = completedChapters.toSet();
    var first = 0;
    while (first < current && !done.contains(first)) {
      first++;
    }
    if (first == 0) return this;
    for (var i = first; i < current; i++) {
      if (!done.contains(i)) return this;
    }
    return copyWith(
      completedChapters: {...done, for (var i = 0; i < first; i++) i}.toList()
        ..sort(),
    );
  }

  Duration? remainingWith({
    Duration? positionOverride,
    Duration? totalDurationOverride,
  }) {
    final total = totalDurationOverride ?? effectiveDuration;
    if (total == null) return null;
    if (isCompleted) return Duration.zero;
    final rem = total - heardAt(positionOverride ?? position, total: total);
    return rem.isNegative ? Duration.zero : rem;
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

  /// Where chapter [index] plays from: where it was left, else its start.
  Duration chapterResumeAt(int index) {
    for (final ms in chapterStops) {
      final stop = Duration(milliseconds: ms);
      if (chapterIndexAt(stop) == index) return stop;
    }
    return chapters[index].start;
  }

  /// How far into chapter [index] the listener is, with playback at [at]:
  /// where it plays now, or where it was left.
  Duration chapterPlaceAt(int index, Duration at, {Duration? total}) {
    final (start, end) = chapterRangeAt(index, total ?? effectiveDuration);
    final place =
        (index == chapterIndexAt(at) ? at : chapterResumeAt(index)) - start;
    if (place.isNegative) return Duration.zero;
    return end > start && place > end - start ? end - start : place;
  }

  /// This book, leaving [position] for another chapter. The first seconds of
  /// a chapter don't replace an earlier stop, and its last ones are its end:
  /// left there for another chapter ([leaving]), it is finished.
  Audiobook withChapterStop(
    Duration position, {
    Duration? total,
    bool leaving = false,
  }) {
    if (chapters.isEmpty) return this;
    final index = chapterIndexAt(position);
    final (start, end) = chapterRangeAt(index, total ?? effectiveDuration);
    if (position - start < const Duration(seconds: 5)) return this;
    final atEnd = end > start && end - position < const Duration(seconds: 15);
    return copyWith(
      chapterStops: [
        ...withoutChapterStops([index]).chapterStops,
        if (!atEnd) position.inMilliseconds,
      ],
      completedChapters: atEnd && leaving && !isChapterCompleted(index)
          ? ([...completedChapters, index]..sort())
          : null,
    );
  }

  Audiobook withoutChapterStops(Iterable<int> indexes) => copyWith(
    chapterStops: [
      for (final ms in chapterStops)
        if (!indexes.contains(chapterIndexAt(Duration(milliseconds: ms)))) ms,
    ],
  );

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
    DateTime? resetAt,
    DateTime? startedAt,
    DateTime? finishedAt,
    bool clearDates = false,
    double? playbackSpeed,
    bool? isCompleted,
    List<int>? completedChapters,
    List<int>? chapterStops,
    Duration? placeBeforeJump,
    bool clearPlaceBeforeJump = false,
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
      resetAt: resetAt ?? this.resetAt,
      startedAt: startedAt ?? (clearDates ? null : this.startedAt),
      finishedAt: finishedAt ?? (clearDates ? null : this.finishedAt),
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      isCompleted: isCompleted ?? this.isCompleted,
      completedChapters: completedChapters ?? this.completedChapters,
      chapterStops: chapterStops ?? this.chapterStops,
      placeBeforeJump: clearPlaceBeforeJump
          ? null
          : (placeBeforeJump ?? this.placeBeforeJump),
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
    'resetAt': resetAt?.toIso8601String(),
    'startedAt': startedAt?.toIso8601String(),
    'finishedAt': finishedAt?.toIso8601String(),
    'playbackSpeed': playbackSpeed,
    'isCompleted': isCompleted,
    'completedChapters': completedChapters,
    'chapterStops': chapterStops,
    'placeBeforeJumpMs': placeBeforeJump?.inMilliseconds,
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
    resetAt: json['resetAt'] != null
        ? DateTime.tryParse(json['resetAt'] as String)
        : null,
    startedAt: json['startedAt'] != null
        ? DateTime.tryParse(json['startedAt'] as String)
        : null,
    finishedAt: json['finishedAt'] != null
        ? DateTime.tryParse(json['finishedAt'] as String)
        : null,
    playbackSpeed: (json['playbackSpeed'] as num?)?.toDouble() ?? 1.0,
    isCompleted: (json['isCompleted'] as bool?) ?? false,
    placeBeforeJump: json['placeBeforeJumpMs'] is num
        ? Duration(milliseconds: (json['placeBeforeJumpMs'] as num).toInt())
        : null,
    chapterStops: ((json['chapterStops'] as List?) ?? const [])
        .whereType<num>()
        .map((ms) => ms.toInt())
        .toList(),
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
