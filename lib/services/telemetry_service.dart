import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

import 'chapter_sync_service.dart';

/// Usage statistics and crash reports, both off until the reader turns them
/// on in Settings. This base does nothing (tests, desktop).
class TelemetryService {
  const TelemetryService();

  Future<void> apply({required bool analytics, required bool crash}) async {}

  /// A coarse event: a name only, never a title, an author or a search.
  void event(String name) {}

  void error(Object error, StackTrace? stack) {}
}

/// An error reduced to its type, as in Chapter: messages can quote book titles
/// and file names.
class ScrubbedError implements Exception {
  ScrubbedError(Object error) : _type = error.runtimeType.toString();

  final String _type;

  @override
  String toString() => _type;
}

class FirebaseTelemetryService extends TelemetryService {
  FirebaseTelemetryService();

  bool _analytics = false;
  bool _crash = false;
  bool _applied = false;

  @override
  Future<void> apply({required bool analytics, required bool crash}) async {
    // Never turned on: the native flags keep both off, so leave Firebase be.
    if (!_applied && !analytics && !crash) return;
    _applied = true;
    _analytics = false;
    _crash = false;
    try {
      await FirestoreChapterDataSource.ensureDefaultApp();
      await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(analytics);
      _analytics = analytics;
      await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(crash);
      _crash = crash;
    } catch (e) {
      debugPrint('[Telemetry] Could not apply the privacy settings: $e');
    }
  }

  @override
  void event(String name) {
    if (!_analytics) return;
    FirebaseAnalytics.instance.logEvent(name: name).ignore();
  }

  @override
  void error(Object error, StackTrace? stack) {
    if (!_crash) return;
    FirebaseCrashlytics.instance
        .recordError(ScrubbedError(error), stack, fatal: true)
        .ignore();
  }
}
