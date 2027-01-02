import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';

class ChapterAuthHandoffResult {
  const ChapterAuthHandoffResult({
    required this.installed,
    required this.approved,
    this.uid,
    this.email,
    this.displayName,
    this.mode,
    this.error,
  });

  final bool installed;
  final bool approved;
  final String? uid;
  final String? email;
  final String? displayName;
  final String? mode;
  final String? error;
}

class PrologueDeepLink {
  const PrologueDeepLink({
    this.workId,
    this.bookId,
    this.title,
    this.position,
    this.autoPlay = false,
  });

  final String? workId;
  final String? bookId;
  final String? title;
  final Duration? position;
  final bool autoPlay;

  static PrologueDeepLink? tryParse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'prologue') return null;
    final qp = uri.queryParameters;
    final pathBookId = uri.pathSegments.isNotEmpty
        ? uri.pathSegments.first
        : null;
    final workId = _nonEmpty(qp['workId']);
    final bookId = _nonEmpty(qp['bookId']) ?? _nonEmpty(pathBookId);
    final title = _nonEmpty(qp['title']);
    final posMs = int.tryParse(qp['positionMs'] ?? '');
    final autoPlay = qp['autoPlay'] == 'true' || qp['autoPlay'] == '1';
    if (workId == null && bookId == null && title == null) return null;
    return PrologueDeepLink(
      workId: workId,
      bookId: bookId,
      title: title,
      position: posMs != null && posMs >= 0
          ? Duration(milliseconds: posMs)
          : null,
      autoPlay: autoPlay,
    );
  }

  static String? _nonEmpty(String? s) {
    if (s == null) return null;
    final trimmed = s.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Bridges Prologue with the companion Chapter Android app via platform channels
/// (auth handoff, deep links, and live IPC snapshots). Safely degrades to
/// no-ops in headless/unit-test environments.
class PrologueBridgeService {
  PrologueBridgeService({
    MethodChannel? methodChannel,
    EventChannel? linksChannel,
    bool Function()? isAndroidOverride,
  }) : _method =
           methodChannel ??
           const MethodChannel('com.chapterreads.prologue/bridge'),
       _links =
           linksChannel ??
           const EventChannel('com.chapterreads.prologue/links'),
       _isAndroid = isAndroidOverride ?? (() => Platform.isAndroid);

  final MethodChannel _method;
  final EventChannel _links;
  final bool Function() _isAndroid;

  Future<String?> getInstalledChapterPackage() async {
    try {
      return await _method.invokeMethod<String>('getInstalledChapterPackage');
    } catch (_) {
      return null;
    }
  }

  Future<bool> openChapter() async {
    try {
      return await _method.invokeMethod<bool>('openChapter') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openInChapter(String workId) async {
    if (workId.trim().isEmpty) return false;
    try {
      final ok = await _method.invokeMethod<bool>('openInChapter', {
        'workId': workId.trim(),
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<ChapterAuthHandoffResult> requestChapterAuth({
    String? packageName,
  }) async {
    try {
      final raw = await _method.invokeMapMethod<String, dynamic>(
        'requestChapterAuth',
        {'packageName': ?packageName},
      );
      if (raw == null) {
        return const ChapterAuthHandoffResult(
          installed: false,
          approved: false,
        );
      }
      return ChapterAuthHandoffResult(
        installed: raw['installed'] == true,
        approved: raw['approved'] == true,
        uid: raw['uid'] as String?,
        email: raw['email'] as String?,
        displayName: raw['displayName'] as String?,
        mode: raw['mode'] as String?,
        error: raw['error'] as String?,
      );
    } on PlatformException catch (e) {
      return ChapterAuthHandoffResult(
        installed: true,
        approved: false,
        error: e.message,
      );
    } catch (_) {
      return const ChapterAuthHandoffResult(installed: false, approved: false);
    }
  }

  Future<PrologueDeepLink?> getInitialDeepLink() async {
    try {
      final raw = await _method.invokeMethod<String>('getInitialLink');
      return PrologueDeepLink.tryParse(raw);
    } catch (_) {
      return null;
    }
  }

  Stream<PrologueDeepLink> get deepLinks {
    if (!_isAndroid()) return const Stream<PrologueDeepLink>.empty();
    try {
      return _links
          .receiveBroadcastStream()
          .map((event) => PrologueDeepLink.tryParse(event?.toString()))
          .where((link) => link != null)
          .cast<PrologueDeepLink>()
          .handleError((_) {});
    } catch (_) {
      return const Stream<PrologueDeepLink>.empty();
    }
  }

  Future<void> updateBridgeSnapshots({
    String? booksJson,
    String? nowPlayingJson,
  }) async {
    try {
      await _method.invokeMethod<void>('updateBridgeSnapshots', {
        'booksJson': ?booksJson,
        'nowPlayingJson': ?nowPlayingJson,
      });
    } catch (_) {
      // Ignore in headless/unit-test environments or transient channel errors.
    }
  }
}
