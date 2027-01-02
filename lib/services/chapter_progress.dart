import 'dart:math' as math;

import '../models/audiobook.dart' show ReadDates;

/// Writing listening progress back to Chapter (P39).
///
/// Prologue writes into the reader's own Chapter data
/// (`users/{uid}/sessions`, `progressEvents`, and when needed `library`,
/// `readThroughs` and `userEditions`). The documents here mirror Chapter's
/// schema exactly (Chapter repository: `docs/03-data-architecture.md` §2.2,
/// `firebase/firestore.rules`, `lww_library_repository.dart`). If Chapter's
/// schema changes, change it here too.

/// Hybrid logical clock, packed exactly like Chapter's `Hlc.pack()`:
/// `<wallMs, 15 digits>:<counter, 5 digits>:<nodeId>`, so string order is
/// clock order.
class ChapterHlc implements Comparable<ChapterHlc> {
  const ChapterHlc(this.wallMs, this.counter, this.nodeId);

  static const nodeIdPrologue = 'prologue';
  static const _maxCounter = 0xFFFF;

  final int wallMs;
  final int counter;
  final String nodeId;

  static ChapterHlc? tryParse(Object? packed) {
    if (packed is! String) return null;
    final parts = packed.split(':');
    if (parts.length != 3) return null;
    final wall = int.tryParse(parts[0]);
    final counter = int.tryParse(parts[1]);
    if (wall == null || counter == null) return null;
    return ChapterHlc(wall, counter, parts[2]);
  }

  /// A clock for a write at [now] that is later than every clock in
  /// [existing] (the saved `fieldClock` values), so it wins Chapter's
  /// per-field last-writer-wins merge even if this phone's clock is behind.
  static ChapterHlc next(
    DateTime now,
    Iterable<Object?> existing, {
    String nodeId = nodeIdPrologue,
  }) {
    var wall = now.millisecondsSinceEpoch;
    var counter = 0;
    for (final raw in existing) {
      final h = tryParse(raw);
      if (h == null) continue;
      if (h.wallMs > wall || (h.wallMs == wall && h.counter >= counter)) {
        wall = h.wallMs;
        counter = h.counter + 1;
      }
    }
    if (counter > _maxCounter) {
      wall += 1;
      counter = 0;
    }
    return ChapterHlc(wall, counter, nodeId);
  }

  String pack() =>
      '${wallMs.toString().padLeft(15, '0')}:'
      '${counter.toString().padLeft(5, '0')}:$nodeId';

  @override
  int compareTo(ChapterHlc other) => pack().compareTo(other.pack());

  @override
  String toString() => pack();
}

/// A UUID v7 (time-ordered), like the ids Chapter gives its sessions and
/// progress events. Chapter breaks ties between events by id.
String newUuidV7({DateTime? now, math.Random? random}) {
  final rnd = random ?? math.Random.secure();
  final ms = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
  for (var i = 0; i < 6; i++) {
    bytes[i] = (ms ~/ math.pow(2, 8 * (5 - i)).toInt()) & 0xff;
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x70; // version 7
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// A pause inside one listening session (Chapter's `PauseInterval`).
class ListeningPause {
  const ListeningPause(this.start, this.end);

  final DateTime start;
  final DateTime end;

  Map<String, dynamic> toJson() => {
    'start': start.toUtc().toIso8601String(),
    'end': end.toUtc().toIso8601String(),
  };

  factory ListeningPause.fromJson(Map<String, dynamic> json) => ListeningPause(
    DateTime.parse(json['start'] as String),
    DateTime.parse(json['end'] as String),
  );
}

/// One finished listening session, waiting to be written to Chapter.
///
/// Ids are fixed when the session is recorded, so a retry after a write
/// whose answer was lost can tell the session is already there.
class ListeningSession {
  const ListeningSession({
    required this.id,
    required this.eventId,
    required this.bookId,
    required this.workId,
    required this.startedAt,
    required this.endedAt,
    required this.activeDurationSec,
    required this.startPositionSec,
    required this.endPositionSec,
    this.editionId,
    this.editionFormat,
    this.editionPublisher,
    this.totalDurationSec,
    this.pauses = const [],
    this.isCompleted = false,
    this.stillListening = false,
    this.markNotStarted = false,
    this.deleteRead = false,
    this.dates,
    this.attempts = 0,
  });

  /// Chapter session document id.
  final String id;

  /// Chapter progress event document id.
  final String eventId;

  /// Prologue's local audiobook id.
  final String bookId;

  /// Chapter library id (`users/{uid}/library/{workId}`).
  final String workId;

  /// The audiobook edition, when Chapter has one for this book.
  final String? editionId;
  final String? editionFormat;
  final String? editionPublisher;

  final DateTime startedAt;
  final DateTime endedAt;
  final int activeDurationSec;
  final int startPositionSec;
  final int endPositionSec;

  /// Length of the local audiobook, for the fraction.
  final int? totalDurationSec;
  final List<ListeningPause> pauses;

  /// Listened to the end: the event is Chapter's `finished` position.
  final bool isCompleted;

  /// Sent while the book is still playing: only how far it is. The session
  /// itself, with the same [id], follows when the listening ends.
  final bool stillListening;

  /// Not a listen: the book was marked not started at [startedAt], and goes
  /// back to Want to Read. Queued with the sessions so it lands after them.
  final bool markNotStarted;

  /// Not a listen: the book's latest read was deleted here.
  final bool deleteRead;

  /// Not a listen: the dates of the latest read, as the reader set them
  /// (`null` removes one).
  final ReadDates? dates;
  final int attempts;

  double? fractionAt(int positionSec) {
    final total = totalDurationSec;
    if (total == null || total <= 0) return null;
    return (positionSec / total).clamp(0.0, 1.0).toDouble();
  }

  ListeningSession withAttempt() => ListeningSession(
    id: id,
    eventId: eventId,
    bookId: bookId,
    workId: workId,
    editionId: editionId,
    editionFormat: editionFormat,
    editionPublisher: editionPublisher,
    startedAt: startedAt,
    endedAt: endedAt,
    activeDurationSec: activeDurationSec,
    startPositionSec: startPositionSec,
    endPositionSec: endPositionSec,
    totalDurationSec: totalDurationSec,
    pauses: pauses,
    isCompleted: isCompleted,
    stillListening: stillListening,
    markNotStarted: markNotStarted,
    deleteRead: deleteRead,
    dates: dates,
    attempts: attempts + 1,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'eventId': eventId,
    'bookId': bookId,
    'workId': workId,
    'editionId': editionId,
    'editionFormat': editionFormat,
    'editionPublisher': editionPublisher,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'endedAt': endedAt.toUtc().toIso8601String(),
    'activeDurationSec': activeDurationSec,
    'startPositionSec': startPositionSec,
    'endPositionSec': endPositionSec,
    'totalDurationSec': totalDurationSec,
    'pauses': pauses.map((p) => p.toJson()).toList(),
    'isCompleted': isCompleted,
    if (stillListening) 'stillListening': true,
    'markNotStarted': markNotStarted,
    'deleteRead': deleteRead,
    if (dates case final dates?)
      'dates': {
        'started': dates.started?.toUtc().toIso8601String(),
        'finished': dates.finished?.toUtc().toIso8601String(),
      },
    'attempts': attempts,
  };

  factory ListeningSession.fromJson(Map<String, dynamic> json) =>
      ListeningSession(
        id: json['id'] as String,
        eventId: json['eventId'] as String,
        bookId: json['bookId'] as String,
        workId: json['workId'] as String,
        editionId: json['editionId'] as String?,
        editionFormat: json['editionFormat'] as String?,
        editionPublisher: json['editionPublisher'] as String?,
        startedAt: DateTime.parse(json['startedAt'] as String),
        endedAt: DateTime.parse(json['endedAt'] as String),
        activeDurationSec: (json['activeDurationSec'] as num).toInt(),
        startPositionSec: (json['startPositionSec'] as num).toInt(),
        endPositionSec: (json['endPositionSec'] as num).toInt(),
        totalDurationSec: (json['totalDurationSec'] as num?)?.toInt(),
        pauses: ((json['pauses'] as List?) ?? const [])
            .map((p) => ListeningPause.fromJson(Map<String, dynamic>.from(p)))
            .toList(),
        isCompleted: json['isCompleted'] == true,
        stillListening: json['stillListening'] == true,
        markNotStarted: json['markNotStarted'] == true,
        deleteRead: json['deleteRead'] == true,
        dates: switch (json['dates']) {
          final Map d => (
            started: DateTime.tryParse('${d['started']}'),
            finished: DateTime.tryParse('${d['finished']}'),
          ),
          _ => null,
        },
        attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      );
}

/// What happened to one queued session.
enum ListeningWriteResult {
  /// Written (or found already written).
  written,

  /// Not on the reader's Chapter shelf (or removed from it): dropped.
  notOnShelf,

  /// Signed out of Chapter: kept for later.
  signedOut,

  /// Network or server failure: kept and retried.
  failed,
}

/// Builds Chapter documents for a [ListeningSession]. Pure, so the exact
/// shapes are unit tested. Server timestamps (`updatedAt`) are added by the
/// writer.
class ChapterProgressDocs {
  static String iso(DateTime t) => t.toUtc().toIso8601String();

  /// `{type: audio, seconds}`, Chapter's `ReadingPosition.audio`.
  static Map<String, dynamic> audioPosition(int seconds) => {
    'type': 'audio',
    'seconds': seconds < 0 ? 0 : seconds,
  };

  static String localDate(DateTime t) {
    final l = t.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year.toString().padLeft(4, '0')}-${two(l.month)}-${two(l.day)}';
  }

  /// `users/{uid}/sessions/{id}` without `updatedAt`.
  static Map<String, dynamic> session(
    ListeningSession s, {
    required String readThroughId,
    String? editionId,
  }) {
    final edition = editionId ?? s.editionId;
    final startFraction = s.fractionAt(s.startPositionSec);
    final endFraction = s.isCompleted ? 1.0 : s.fractionAt(s.endPositionSec);
    return {
      'workId': s.workId,
      'readThroughId': readThroughId,
      'editionId': ?edition,
      'startedAt': iso(s.startedAt),
      'endedAt': iso(s.endedAt),
      'plannedDurationSec': 0, // open-ended, like a session with no timer
      'activeDurationSec': s.activeDurationSec.clamp(0, 86400),
      'pauses': s.pauses.take(50).map((p) => p.toJson()).toList(),
      'startPosition': audioPosition(s.startPositionSec),
      'endPosition': audioPosition(s.endPositionSec),
      'startFraction': ?startFraction,
      'endFraction': ?endFraction,
      'localDate': localDate(s.startedAt),
      'tzOffsetMin': s.startedAt.toLocal().timeZoneOffset.inMinutes.clamp(
        -900,
        900,
      ),
      'completion': 'completed',
      'clockAdjusted': false,
    };
  }

  /// `users/{uid}/progressEvents/{eventId}` without `updatedAt`, or `null`
  /// when the length of the audiobook isn't known (no fraction). A finished
  /// book is Chapter's `{type: finished}` at fraction 1.
  static Map<String, dynamic>? progressEvent(
    ListeningSession s, {
    required String readThroughId,
    String? editionId,
  }) {
    final fraction = s.isCompleted ? 1.0 : s.fractionAt(s.endPositionSec);
    if (fraction == null) return null;
    final edition = editionId ?? s.editionId;
    return {
      'workId': s.workId,
      'readThroughId': readThroughId,
      'editionId': ?edition,
      'position': s.isCompleted
          ? const {'type': 'finished'}
          : audioPosition(s.endPositionSec),
      'fraction': fraction,
      'isApproximate': false,
      'source': 'session',
      'sessionId': s.id,
      'recordedAt': iso(s.endedAt),
    };
  }

  /// Fields and `fieldClock` for a per-field last-writer-wins document
  /// (without `updatedAt`); each field gets [clock].
  static Map<String, dynamic> lww(
    Map<String, dynamic> fields,
    ChapterHlc clock,
  ) => {
    ...fields,
    'fieldClock': {for (final k in fields.keys) k: clock.pack()},
  };

  /// A new open read-through (`users/{uid}/readThroughs/{id}`).
  static Map<String, dynamic> newReadThrough({
    required String workId,
    required int ordinal,
    required DateTime now,
    required ChapterHlc clock,
  }) => lww({
    'workId': workId,
    'ordinal': ordinal,
    'startedAt': iso(now),
    'outcome': 'inProgress',
  }, clock);

  /// The library change that marks a book Reading, as Chapter's
  /// `recordProgress` does. Merged into the saved document.
  static Map<String, dynamic> markReading({
    required DateTime now,
    required ChapterHlc clock,
    String? newReadThroughId,
  }) => lww({
    'status': 'reading',
    'statusChangedAt': iso(now),
    'activeReadThroughId': ?newReadThroughId,
  }, clock);

  /// The library change that marks a book Read, as Chapter does when the
  /// reader marks it read. Merged into the saved document.
  static Map<String, dynamic> markRead({
    required DateTime now,
    required ChapterHlc clock,
    String? newReadThroughId,
  }) => lww({
    'status': 'read',
    'statusChangedAt': iso(now),
    'activeReadThroughId': ?newReadThroughId,
  }, clock);

  /// The library change that puts a book back to Want to Read. As in
  /// Chapter, its read-throughs and sessions are left as they are.
  static Map<String, dynamic> markWantToRead({
    required DateTime now,
    required ChapterHlc clock,
  }) => lww({'status': 'wantToRead', 'statusChangedAt': iso(now)}, clock);

  /// Deletes the latest of a book's [reads] (documents by id), as Chapter's
  /// `deleteRead` does: a read without its book is read by nothing. When it
  /// was the read the shelf stood for, the book goes to Read if another
  /// finished read is left, else to Want to Read. Null without a read.
  static ({
    String readId,
    Map<String, dynamic> read,
    Map<String, dynamic>? library,
  })?
  deleteLatestRead(
    Map<String, Map<String, dynamic>> reads,
    Map<String, dynamic> library, {
    required DateTime now,
  }) {
    int ordinal(String id) => (reads[id]!['ordinal'] as num?)?.toInt() ?? 0;
    final ids = reads.keys.toList()
      ..sort((a, b) => ordinal(a).compareTo(ordinal(b)));
    if (ids.isEmpty) return null;
    final id = ids.removeLast();
    final finished = ids.where((i) => reads[i]!['outcome'] == 'finished');
    final current = library['status'];
    final wasActive = library['activeReadThroughId'] == id;
    final moves =
        current != 'wantToRead' &&
        (wasActive || (current == 'read' && finished.isEmpty));
    final status = finished.isEmpty ? 'wantToRead' : 'read';
    ChapterHlc clockOf(Map<String, dynamic> doc) {
      final clocks = doc['fieldClock'];
      return ChapterHlc.next(now, clocks is Map ? clocks.values : const []);
    }

    final change = {
      if (wasActive) 'activeReadThroughId': finished.lastOrNull,
      if (moves && status != current) ...{
        'status': status,
        'statusChangedAt': iso(now),
      },
    };
    return (
      readId: id,
      read: lww({
        'workId': null,
        'startedAt': null,
        'finishedAt': null,
        'outcome': 'abandoned',
      }, clockOf(reads[id]!)),
      library: change.isEmpty ? null : lww(change, clockOf(library)),
    );
  }

  /// The reader's own dates for a read. An unfinished one has no finish date.
  static Map<String, dynamic> readDates(
    ReadDates dates, {
    required bool finished,
    required ChapterHlc clock,
  }) => lww({
    'startedAt': dates.started == null ? null : iso(dates.started!),
    if (finished)
      'finishedAt': dates.finished == null ? null : iso(dates.finished!),
  }, clock);

  /// Closes a read-through as finished at [finishedAt]. Merged into the
  /// saved read-through.
  static Map<String, dynamic> finishReadThrough({
    required DateTime finishedAt,
    required ChapterHlc clock,
  }) => lww({'finishedAt': iso(finishedAt), 'outcome': 'finished'}, clock);

  /// A user edition for the audiobook edition from Chapter's catalogue,
  /// when the reader has none saved yet.
  static Map<String, dynamic> audioUserEdition({
    required String workId,
    required String format,
    required ChapterHlc clock,
    int? audioDurationSec,
    String? publisher,
  }) => lww({
    'workId': workId,
    'owned': true,
    'format': format,
    if (audioDurationSec != null && audioDurationSec > 0)
      'audioDurationSec': audioDurationSec,
    'publisher': ?publisher,
  }, clock);
}
