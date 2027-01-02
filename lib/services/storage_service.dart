import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/app_settings.dart';
import '../models/audiobook.dart';
import 'chapter_progress.dart';
import 'listening_stats.dart';

class LocalStorageService {
  LocalStorageService({this._baseDirProvider});

  final Future<Directory> Function()? _baseDirProvider;
  Future<void> _writeQueue = Future.value();
  int _tmpSeq = 0;

  Future<Directory> _resolveDir() async {
    if (_baseDirProvider != null) {
      final dir = await _baseDirProvider();
      if (!dir.existsSync()) await dir.create(recursive: true);
      return dir;
    }
    final dir = await getApplicationSupportDirectory();
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  Future<List<Audiobook>> loadAudiobooks() async {
    try {
      final dir = await _resolveDir();
      final file = File(p.join(dir.path, 'audiobooks.json'));
      if (!file.existsSync()) return [];
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return [];
      return Audiobook.decodeList(raw);
    } catch (_) {
      return [];
    }
  }

  Future<void> saveAudiobooks(List<Audiobook> books) async {
    final dir = await _resolveDir();
    final file = File(p.join(dir.path, 'audiobooks.json'));
    await _atomicWrite(file, Audiobook.encodeList(books));
  }

  Future<AppSettings> loadSettings() async {
    try {
      final dir = await _resolveDir();
      final file = File(p.join(dir.path, 'settings.json'));
      if (!file.existsSync()) return const AppSettings();
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const AppSettings();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return AppSettings.fromJson(decoded);
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> saveSettings(AppSettings settings) async {
    final dir = await _resolveDir();
    final file = File(p.join(dir.path, 'settings.json'));
    await _atomicWrite(file, jsonEncode(settings.toJson()));
  }

  Future<List<ChapterBookDetails>> loadChapterBooks() async {
    try {
      final dir = await _resolveDir();
      final file = File(p.join(dir.path, 'chapter_books.json'));
      if (!file.existsSync()) return [];
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map(
            (e) => ChapterBookDetails.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveChapterBooks(List<ChapterBookDetails> books) async {
    final dir = await _resolveDir();
    final file = File(p.join(dir.path, 'chapter_books.json'));
    await _atomicWrite(file, jsonEncode(books.map((b) => b.toJson()).toList()));
  }

  /// Listening sessions waiting to be written to Chapter (P39).
  Future<List<ListeningSession>> loadListeningOutbox() async {
    try {
      final dir = await _resolveDir();
      final file = File(p.join(dir.path, 'chapter_outbox.json'));
      if (!file.existsSync()) return [];
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return [];
      return (jsonDecode(raw) as List<dynamic>)
          .map(
            (e) =>
                ListeningSession.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveListeningOutbox(List<ListeningSession> sessions) async {
    final dir = await _resolveDir();
    final file = File(p.join(dir.path, 'chapter_outbox.json'));
    await _atomicWrite(
      file,
      jsonEncode(sessions.map((s) => s.toJson()).toList()),
    );
  }

  /// Every listening session recorded on this phone, for Insights.
  Future<List<ListeningSession>> loadListeningHistory() async {
    try {
      final file = File(
        p.join((await _resolveDir()).path, 'listening_history.json'),
      );
      if (!file.existsSync()) return [];
      return [
        for (final e in jsonDecode(await file.readAsString()) as List)
          ListeningSession.fromJson(Map<String, dynamic>.from(e as Map)),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> saveListeningHistory(List<ListeningSession> sessions) async {
    final file = File(
      p.join((await _resolveDir()).path, 'listening_history.json'),
    );
    await _atomicWrite(
      file,
      jsonEncode(sessions.map((s) => s.toJson()).toList()),
    );
  }

  /// Chapter's reading data as last fetched, so Insights opens offline.
  Future<ChapterReadingData?> loadReadingData() async {
    try {
      final file = File(
        p.join((await _resolveDir()).path, 'chapter_reading.json'),
      );
      if (!file.existsSync()) return null;
      return ChapterReadingData.fromJson(
        jsonDecode(await file.readAsString()) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveReadingData(ChapterReadingData data) async {
    final file = File(
      p.join((await _resolveDir()).path, 'chapter_reading.json'),
    );
    await _atomicWrite(file, jsonEncode(data.toJson()));
  }

  Future<void> _atomicWrite(File target, String content) {
    final next = _writeQueue.then((_) async {
      final seq = _tmpSeq++;
      final tmp = File('${target.path}.$seq.tmp');
      await tmp.writeAsString(content, flush: true);
      await tmp.rename(target.path);
    });
    _writeQueue = next.catchError((_) {});
    return next;
  }
}
