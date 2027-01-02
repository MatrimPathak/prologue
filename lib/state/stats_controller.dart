import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/goal.dart';
import '../services/chapter_progress.dart';
import '../services/chapter_sync_service.dart';
import '../services/listening_stats.dart';
import '../services/storage_service.dart';
import 'library_controller.dart';

/// Insights and Goals: Chapter's reading data, last fetched copy first, with
/// the listening recorded on this phone.
class StatsController extends ChangeNotifier {
  StatsController({
    required this._storage,
    required this._chapterSync,
    required this._library,
  }) {
    _library.addListener(_onLibrary);
  }

  final LocalStorageService _storage;
  final ChapterSyncService _chapterSync;
  final LibraryController _library;

  ChapterReadingData? _data;
  bool _loaded = false;
  bool _isRefreshing = false;
  String? _error;
  ListeningStats? _stats;
  Object? _statsKey;
  Future<void>? _loading;

  /// Whose numbers were last asked for since they signed in.
  String? _askedFor;

  bool get isLoaded => _loaded;
  bool get isRefreshing => _isRefreshing;
  String? get error => _error;
  bool get isSignedIn => _library.chapterSession != null;

  /// The signed-in reader, or who was last signed in while offline.
  String? get _uid =>
      _library.chapterSession?.uid ?? _library.settings.chapterUserId;

  /// Another reader's figures are never shown.
  ChapterReadingData? get _chapter => _data?.uid == _uid ? _data : null;

  ListeningStats get stats {
    final chapter = _chapter;
    final history = _library.listeningHistory;
    final finishes = _localFinishes();
    final key = (
      chapter,
      history.length,
      history.lastOrNull?.id,
      finishes.map((f) => '${f.id}${f.day}').join(),
    );
    if (_stats != null && key == _statsKey) return _stats!;
    _statsKey = key;
    return _stats = ListeningStats(
      chapter: chapter,
      local: history.map(SessionRecord.local),
      localFinishes: finishes,
    );
  }

  /// Audiobooks finished here that aren't linked to a Chapter book.
  List<FinishRecord> _localFinishes() => [
    for (final b in _library.allBooks)
      if (b.chapterMatch == null && b.isCompleted && b.finishedAt != null)
        FinishRecord(
          id: 'local-${b.id}',
          workId: '',
          bookId: b.id,
          day: dayKey(b.finishedAt!.toLocal()),
          startedDay: b.startedAt == null
              ? null
              : dayKey(b.startedAt!.toLocal()),
          isAudio: true,
        ),
  ];

  /// Running goals first (daily ones on top), then past ones.
  List<Goal> get goals => [...stats.goals]
    ..sort((a, b) {
      int rank(Goal g) => g.period == GoalPeriod.daily ? 0 : 1;
      final byKind = rank(a).compareTo(rank(b));
      return byKind != 0 ? byKind : b.end.compareTo(a.end);
    });

  void _onLibrary() {
    if (!_loaded) return;
    notifyListeners();
    // Signed in since: Home shows the numbers without a pull.
    final uid = _library.chapterSession?.uid;
    if (uid == null) {
      _askedFor = null;
    } else if (uid != _askedFor) {
      unawaited(refresh());
    }
  }

  Future<void> _load() => _loading ??= () async {
    _data = await _storage.loadReadingData();
    _loaded = true;
    notifyListeners();
  }();

  /// Shows the saved copy at once, then fetches Chapter's.
  Future<void> refresh() async {
    await _load();
    if (!isSignedIn || _isRefreshing) return;
    _askedFor = _library.chapterSession?.uid;
    _isRefreshing = true;
    _error = null;
    notifyListeners();
    try {
      await _library.flushListeningOutbox();
      final data = await _chapterSync
          .fetchReadingData(_library.settings)
          .timeout(const Duration(seconds: 30));
      _data = data;
      await _storage.saveReadingData(data);
    } catch (e) {
      debugPrint('[Stats] Could not read Chapter: $e');
      _error = "Couldn't reach Chapter. These are the last saved numbers.";
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  /// Creates [goal], or saves its new target when it exists. False when
  /// Chapter couldn't be reached: nothing is changed then.
  Future<bool> saveGoal(Goal goal) {
    final existing = _chapter?.goals.any((g) => g.id == goal.id) ?? false;
    return _write(
      goal.id,
      existing
          ? {'target': goal.target}
          : {
              ...goal.toFields(),
              'createdAt': ChapterProgressDocs.iso(DateTime.now()),
            },
      (goals) => [
        for (final g in goals)
          if (g.id != goal.id) g,
        goal,
      ],
    );
  }

  Future<bool> deleteGoal(String id) => _write(id, {
    'deleted': true,
  }, (goals) => goals.where((g) => g.id != id).toList());

  Future<bool> _write(
    String id,
    Map<String, dynamic> fields,
    List<Goal> Function(List<Goal>) change,
  ) async {
    final uid = _library.chapterSession?.uid;
    if (uid == null) return false;
    try {
      await _chapterSync.writeGoal(_library.settings, id, fields);
    } catch (e) {
      debugPrint('[Stats] Goal not saved: $e');
      return false;
    }
    final data = _chapter ?? ChapterReadingData(uid: uid);
    _data = data.withGoals(change(data.goals));
    await _storage.saveReadingData(_data!);
    notifyListeners();
    return true;
  }

  @override
  void dispose() {
    _library.removeListener(_onLibrary);
    super.dispose();
  }
}
