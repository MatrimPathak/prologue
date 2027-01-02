import 'dart:math' as math;

import '../models/goal.dart';
import 'chapter_progress.dart';

/// `YYYY-MM-DD` of [t], read as it stands (no zone change).
String dayKey(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)}';
}

DateTime? _utcDay(String day) {
  final d = DateTime.tryParse(day);
  return d == null ? null : DateTime.utc(d.year, d.month, d.day);
}

/// One reading or listening session, on the reader's own calendar.
class SessionRecord {
  const SessionRecord({
    required this.id,
    required this.workId,
    required this.day,
    required this.hour,
    required this.seconds,
    required this.isAudio,
    this.bookId,
  });

  /// A session recorded on this phone.
  factory SessionRecord.local(ListeningSession s) {
    final start = s.startedAt.toLocal();
    return SessionRecord(
      id: s.id,
      workId: s.workId,
      bookId: s.bookId,
      day: dayKey(start),
      hour: start.hour,
      seconds: s.activeDurationSec,
      isAudio: true,
    );
  }

  factory SessionRecord.fromJson(Map<String, dynamic> j) => SessionRecord(
    id: j['id'] as String,
    workId: j['workId'] as String? ?? '',
    day: j['day'] as String,
    hour: (j['hour'] as num).toInt(),
    seconds: (j['seconds'] as num).toInt(),
    isAudio: j['audio'] == true,
  );

  final String id;

  /// Chapter's book, empty for an audiobook that isn't linked to one.
  final String workId;

  /// Prologue's book, for sessions recorded here.
  final String? bookId;
  final String day;
  final int hour;
  final int seconds;
  final bool isAudio;

  Map<String, dynamic> toJson() => {
    'id': id,
    'workId': workId,
    'day': day,
    'hour': hour,
    'seconds': seconds,
    'audio': isAudio,
  };
}

/// One finished read of a book.
class FinishRecord {
  const FinishRecord({
    required this.id,
    required this.workId,
    required this.day,
    required this.isAudio,
    this.startedDay,
    this.bookId,
  });

  factory FinishRecord.fromJson(Map<String, dynamic> j) => FinishRecord(
    id: j['id'] as String,
    workId: j['workId'] as String? ?? '',
    day: j['day'] as String,
    startedDay: j['startedDay'] as String?,
    isAudio: j['audio'] == true,
  );

  final String id;
  final String workId;
  final String? bookId;
  final String day;
  final String? startedDay;
  final bool isAudio;

  /// Days from start to finish, both counted; null when the start isn't known.
  int? get days {
    final from = startedDay == null ? null : _utcDay(startedDay!);
    final to = _utcDay(day);
    if (from == null || to == null || to.isBefore(from)) return null;
    return to.difference(from).inDays + 1;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'workId': workId,
    'day': day,
    'startedDay': startedDay,
    'audio': isAudio,
  };
}

/// What Insights and Goals need of the reader's Chapter data, worked out the
/// way Chapter's own `StatsEngine` does so both apps show the same numbers.
class ChapterReadingData {
  const ChapterReadingData({
    required this.uid,
    this.sessions = const [],
    this.finishes = const [],
    this.pagesByDay = const {},
    this.goals = const [],
    this.deletedSessionIds = const {},
  });

  factory ChapterReadingData.fromJson(Map<String, dynamic> j) =>
      ChapterReadingData(
        uid: j['uid'] as String,
        sessions: [
          for (final s in j['sessions'] as List)
            SessionRecord.fromJson(Map<String, dynamic>.from(s as Map)),
        ],
        finishes: [
          for (final f in j['finishes'] as List)
            FinishRecord.fromJson(Map<String, dynamic>.from(f as Map)),
        ],
        pagesByDay: {
          for (final e in (j['pages'] as Map).entries)
            e.key as String: (e.value as num).toDouble(),
        },
        goals: [
          for (final g in j['goals'] as List)
            ?Goal.fromFields(
              (g as Map)['id'] as String,
              Map<String, dynamic>.from(g),
            ),
        ],
        deletedSessionIds: {
          for (final id in j['deleted'] as List) id as String,
        },
      );

  /// Reads Chapter's documents, each map being `id → fields`.
  factory ChapterReadingData.fromDocs({
    required String uid,
    Map<String, Map<String, dynamic>> sessions = const {},
    Iterable<String> deletedSessionIds = const [],
    Map<String, Map<String, dynamic>> readThroughs = const {},
    Map<String, Map<String, dynamic>> events = const {},
    Map<String, Map<String, dynamic>> editions = const {},
    Map<String, Map<String, dynamic>> library = const {},
    Map<String, Map<String, dynamic>> goals = const {},
  }) {
    final deleted = deletedSessionIds.toSet();
    bool audioEdition(Object? id) =>
        const {'audiobook', 'audible'}.contains(editions[id]?['format']);
    bool audioPosition(Object? p) => p is Map && p['type'] == 'audio';

    final audioReads = <String>{};
    final sessionList = <SessionRecord>[];
    sessions.forEach((id, s) {
      final seconds = _int(s['activeDurationSec']) ?? 0;
      final started = _time(s['startedAt']);
      final workId = s['workId'];
      if (deleted.contains(id) ||
          seconds <= 0 ||
          started == null ||
          workId is! String) {
        return;
      }
      final audio =
          audioPosition(s['endPosition']) ||
          audioPosition(s['startPosition']) ||
          audioEdition(s['editionId']);
      if (audio && s['readThroughId'] is String) {
        audioReads.add(s['readThroughId'] as String);
      }
      final local = started.toUtc().add(
        Duration(minutes: _int(s['tzOffsetMin']) ?? 0),
      );
      sessionList.add(
        SessionRecord(
          id: id,
          workId: workId,
          day: s['localDate'] as String? ?? dayKey(local),
          hour: local.hour,
          seconds: seconds,
          isAudio: audio,
        ),
      );
    });

    final byRead = <String, List<(String, Map<String, dynamic>)>>{};
    events.forEach((id, e) {
      final read = e['readThroughId'];
      if (read is! String) return;
      byRead.putIfAbsent(read, () => []).add((id, e));
      if (audioPosition(e['position']) || audioEdition(e['editionId'])) {
        audioReads.add(read);
      }
    });

    final finishes = <FinishRecord>[];
    readThroughs.forEach((id, r) {
      final at = _time(r['finishedAt']);
      final workId = r['workId'];
      if (r['outcome'] != 'finished' || at == null || workId is! String) {
        return;
      }
      final started = _time(r['startedAt']);
      finishes.add(
        FinishRecord(
          id: id,
          workId: workId,
          day: dayKey(at.toLocal()),
          startedDay: started == null ? null : dayKey(started.toLocal()),
          isAudio: audioReads.contains(id),
        ),
      );
    });

    return ChapterReadingData(
      uid: uid,
      sessions: sessionList,
      finishes: finishes,
      pagesByDay: _pages(byRead, readThroughs, editions, library, deleted),
      goals: [for (final e in goals.entries) ?Goal.fromFields(e.key, e.value)],
      deletedSessionIds: deleted,
    );
  }

  final String uid;
  final List<SessionRecord> sessions;
  final List<FinishRecord> finishes;
  final Map<String, double> pagesByDay;
  final List<Goal> goals;
  final Set<String> deletedSessionIds;

  ChapterReadingData withGoals(List<Goal> goals) => ChapterReadingData(
    uid: uid,
    sessions: sessions,
    finishes: finishes,
    pagesByDay: pagesByDay,
    goals: goals,
    deletedSessionIds: deletedSessionIds,
  );

  Map<String, dynamic> toJson() => {
    'uid': uid,
    'sessions': [for (final s in sessions) s.toJson()],
    'finishes': [for (final f in finishes) f.toJson()],
    'pages': pagesByDay,
    'goals': [
      for (final g in goals) {'id': g.id, ...g.toFields()},
    ],
    'deleted': deletedSessionIds.toList(),
  };

  static int? _int(Object? v) => v is num ? v.toInt() : null;
  static DateTime? _time(Object? v) =>
      v is String ? DateTime.tryParse(v) : null;

  /// Chapter's page count per day (`StatsEngine._buildPages`): forward
  /// movement per read and edition, from that edition's furthest point.
  static Map<String, double> _pages(
    Map<String, List<(String, Map<String, dynamic>)>> byRead,
    Map<String, Map<String, dynamic>> reads,
    Map<String, Map<String, dynamic>> editions,
    Map<String, Map<String, dynamic>> library,
    Set<String> deleted,
  ) {
    final out = <String, double>{};
    byRead.forEach((readId, events) {
      events.sort((a, b) {
        final at = _time(a.$2['recordedAt']) ?? DateTime(0);
        final bt = _time(b.$2['recordedAt']) ?? DateTime(0);
        final byTime = at.compareTo(bt);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
      final high = <Object?, double>{};
      for (final (_, e) in events) {
        final edition = editions[e['editionId']];
        final fraction = _fraction(e, edition);
        if (fraction == null) continue;
        final gained = fraction - (high[e['editionId']] ?? 0);
        if (gained <= 0) continue;
        high[e['editionId']] = fraction;
        if (deleted.contains(e['sessionId'])) continue;
        final position = e['position'];
        final type = position is Map ? position['type'] : null;
        final read = reads[readId];
        final marked = events.length == 1 && type == 'finished';
        // Chapter deletes a read by clearing its book.
        if (marked && read != null && read['workId'] == null) continue;
        final soleFinish = marked && read?['outcome'] == 'finished';
        final at = _time(soleFinish ? read!['finishedAt'] : e['recordedAt']);
        if (at == null || type == 'audio') continue;
        if (const {'audiobook', 'audible'}.contains(edition?['format'])) {
          continue;
        }
        final own =
            _int(edition?['pageCountOverride']) ?? _int(edition?['pageCount']);
        final pages = own != null && own > 0
            ? own
            : _int(library[e['workId']]?['pageCount']);
        if (pages == null || pages <= 0) continue;
        final day = dayKey(at.toLocal());
        out[day] = (out[day] ?? 0) + gained * pages;
      }
    });
    return out;
  }

  /// An event's share of the book, worked out again for a page when the
  /// edition's length is known now.
  static double? _fraction(Map<String, dynamic> e, Map<String, dynamic>? ed) {
    final position = e['position'];
    final saved = e['fraction'];
    final fallback = saved is num && saved.isFinite
        ? saved.toDouble().clamp(0.0, 1.0)
        : null;
    if (position is! Map || position['type'] != 'page' || ed == null) {
      return fallback;
    }
    final page = _int(position['page']);
    final total = _int(ed['pageCountOverride']) ?? _int(ed['pageCount']) ?? 0;
    if (page == null ||
        total <= 0 ||
        const {'audiobook', 'audible'}.contains(ed['format'])) {
      return fallback;
    }
    final start = (_int(ed['contentStartPage']) ?? 0).clamp(0, total);
    final end = (_int(ed['contentEndPage']) ?? total).clamp(start, total);
    if (end <= start) return fallback;
    return ((page - start) / (end - start)).clamp(0.0, 1.0);
  }
}

enum DayPart { morning, afternoon, evening, night }

/// Listening statistics, from every audiobook session in Chapter and the ones
/// recorded on this phone that Chapter doesn't have (yet).
class ListeningStats {
  ListeningStats({
    ChapterReadingData? chapter,
    Iterable<SessionRecord> local = const [],
    Iterable<FinishRecord> localFinishes = const [],
  }) : _chapter = chapter {
    final seen = <String>{};
    for (final s in [...?chapter?.sessions, ...local]) {
      if (s.seconds <= 0 || !seen.add(s.id)) continue;
      if (chapter?.deletedSessionIds.contains(s.id) ?? false) continue;
      // Chapter's goals count what Chapter has, or is about to be sent.
      if (s.workId.isNotEmpty) {
        _allSeconds[s.day] = (_allSeconds[s.day] ?? 0) + s.seconds;
      }
      if (!s.isAudio) continue;
      sessions.add(s);
      _seconds[s.day] = (_seconds[s.day] ?? 0) + s.seconds;
    }
    finishes.addAll([
      ...?chapter?.finishes.where((f) => f.isAudio),
      ...localFinishes,
    ]);
    finishes.sort((a, b) => b.day.compareTo(a.day));
  }

  static const minSessionsForHabits = 7;

  final ChapterReadingData? _chapter;
  final List<SessionRecord> sessions = [];

  /// Newest first.
  final List<FinishRecord> finishes = [];
  final Map<String, int> _seconds = {};
  final Map<String, int> _allSeconds = {};

  bool get isEmpty => sessions.isEmpty && finishes.isEmpty;

  static bool _in(String day, String? from, String? to) =>
      (from == null || day.compareTo(from) >= 0) &&
      (to == null || day.compareTo(to) <= 0);

  int secondsOn(String day) => _seconds[day] ?? 0;

  int seconds({String? from, String? to}) => _seconds.entries
      .where((e) => _in(e.key, from, to))
      .fold(0, (sum, e) => sum + e.value);

  int daysListened({String? from, String? to}) =>
      _seconds.keys.where((d) => _in(d, from, to)).length;

  List<FinishRecord> finishedIn({String? from, String? to}) => [
    for (final f in finishes)
      if (_in(f.day, from, to)) f,
  ];

  Iterable<SessionRecord> _sessionsIn(String? from, String? to) =>
      sessions.where((s) => _in(s.day, from, to));

  Set<int> get years => {
    for (final d in _seconds.keys) int.parse(d.substring(0, 4)),
    for (final f in finishes) int.parse(f.day.substring(0, 4)),
  };

  /// Days in a row ending today, or yesterday while today is still open.
  ({int current, int longest}) streaks(String today) {
    final now = _utcDay(today)!;
    const one = Duration(days: 1);
    final days = {
      for (final d in _seconds.keys)
        if (d.compareTo(today) <= 0) ?_utcDay(d),
    };
    var longest = 0;
    for (final d in days) {
      if (days.contains(d.subtract(one))) continue;
      var length = 1;
      while (days.contains(d.add(one * length))) {
        length++;
      }
      longest = math.max(longest, length);
    }
    var cursor = days.contains(now) ? now : now.subtract(one);
    var current = 0;
    while (days.contains(cursor)) {
      current++;
      cursor = cursor.subtract(one);
    }
    return (current: current, longest: longest);
  }

  /// Seconds in each month of [year], January first.
  List<int> monthlySeconds(int year) => [
    for (var m = 1; m <= 12; m++)
      seconds(from: _month(year, m, 1), to: _month(year, m, 31)),
  ];

  List<int> monthlyFinishes(int year) => [
    for (var m = 1; m <= 12; m++)
      finishedIn(from: _month(year, m, 1), to: _month(year, m, 31)).length,
  ];

  static String _month(int y, int m, int d) =>
      '$y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';

  /// Seconds per weekday, Monday first; null on too little listening.
  List<int>? weekdaySeconds({String? from, String? to}) {
    final list = _sessionsIn(from, to).toList();
    if (list.length < minSessionsForHabits) return null;
    final out = List.filled(7, 0);
    for (final s in list) {
      final d = _utcDay(s.day);
      if (d != null) out[d.weekday - 1] += s.seconds;
    }
    return out;
  }

  /// Seconds per part of the day; null on too little listening.
  Map<DayPart, int>? dayParts({String? from, String? to}) {
    final list = _sessionsIn(from, to).toList();
    if (list.length < minSessionsForHabits) return null;
    final out = {for (final p in DayPart.values) p: 0};
    for (final s in list) {
      final part = switch (s.hour) {
        >= 5 && < 12 => DayPart.morning,
        >= 12 && < 17 => DayPart.afternoon,
        >= 17 && < 22 => DayPart.evening,
        _ => DayPart.night,
      };
      out[part] = out[part]! + s.seconds;
    }
    return out;
  }

  int? averageSessionSeconds({String? from, String? to}) {
    final list = _sessionsIn(from, to).toList();
    if (list.length < 3) return null;
    return list.fold(0, (sum, s) => sum + s.seconds) ~/ list.length;
  }

  /// Average days from start to finish; null under three known reads.
  int? averageDaysToFinish({String? from, String? to}) {
    final days = [for (final f in finishedIn(from: from, to: to)) ?f.days];
    if (days.length < 3) return null;
    return (days.fold(0, (a, b) => a + b) / days.length).round();
  }

  /// Seconds per name, most first. [namesOf] says who a session belongs to.
  List<MapEntry<String, int>> ranked(
    Iterable<String> Function(SessionRecord) namesOf, {
    String? from,
    String? to,
    int limit = 5,
  }) {
    final out = <String, int>{};
    for (final s in _sessionsIn(from, to)) {
      for (final name in namesOf(s).toSet()) {
        out[name] = (out[name] ?? 0) + s.seconds;
      }
    }
    final list = out.entries.toList()
      ..sort((a, b) {
        final byTime = b.value.compareTo(a.value);
        return byTime != 0 ? byTime : a.key.compareTo(b.key);
      });
    return list.take(limit).toList();
  }

  List<Goal> get goals => _chapter?.goals ?? const [];

  /// Counts all reading, in either app, as Chapter does.
  GoalProgress goalProgress(Goal goal, {required String today}) {
    if (goal.period != GoalPeriod.daily) {
      return GoalProgress(
        value: _value(goal.metric, goal.start, goal.end),
        target: goal.target,
      );
    }
    bool met(DateTime d) {
      final day = dayKey(d);
      return _value(goal.metric, day, day) >= goal.target;
    }

    final now = _utcDay(today)!;
    final start = _utcDay(goal.start);
    var cursor = met(now) ? now : now.subtract(const Duration(days: 1));
    var streak = 0;
    while (goal.target > 0 &&
        streak < 3660 &&
        (start == null || !cursor.isBefore(start)) &&
        met(cursor)) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return GoalProgress(
      value: _value(goal.metric, today, today),
      target: goal.target,
      streak: streak,
    );
  }

  int _value(GoalMetric metric, String from, String to) {
    num sum(Map<String, num> byDay) => from == to
        ? byDay[from] ?? 0
        : byDay.entries
              .where((e) => _in(e.key, from, to))
              .fold<num>(0, (a, e) => a + e.value);
    return switch (metric) {
      GoalMetric.books =>
        _chapter?.finishes.where((f) => _in(f.day, from, to)).length ?? 0,
      GoalMetric.pages => sum(_chapter?.pagesByDay ?? const {}).round(),
      GoalMetric.minutes => sum(_allSeconds) ~/ 60,
    };
  }
}
