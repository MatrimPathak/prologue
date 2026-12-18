import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/audiobook.dart';

/// Audiobooks streamed from Google Drive.
///
/// An admin pastes each audiobook edition's "Anyone with the link" share
/// links into Chapter's admin site, which stores the Drive file ids on the
/// edition (`chapter_works/{id}.editions[].driveFileIds`). Prologue lists one
/// book per file, streams it, and can save it on the phone for offline use.

/// The address Prologue streams or downloads Drive file [fileId] from.
///
/// `drive.usercontent.google.com/download` serves the file's bytes (with
/// range requests, so seeking works); `confirm=t` skips the "can't scan this
/// file for viruses" page Drive shows for large files.
Uri driveStreamUri(String fileId) => Uri.https(
  'drive.usercontent.google.com',
  '/download',
  {'id': fileId, 'export': 'download', 'confirm': 't'},
);

/// The share link of Drive file [fileId], as the admin site shows it.
String driveShareLink(String fileId) =>
    'https://drive.google.com/file/d/$fileId/view';

/// The library id of the book streamed from Drive file [fileId].
String driveBookId(String fileId) => 'drive_$fileId';

/// The Drive books [chapterBooks] call for, one per Drive file, keeping what
/// [existing] knows of each (position, bookmarks, a download).
///
/// A book in several files gets ", Part n" on its title, so lists show it
/// once, like a local book split into parts. When [complete] is false (the
/// catalogue couldn't be read) Drive books Chapter no longer lists are kept;
/// otherwise they are dropped and returned in `removed`.
({List<Audiobook> books, List<Audiobook> removed}) reconcileDriveBooks({
  required List<ChapterBookDetails> chapterBooks,
  required List<Audiobook> existing,
  bool complete = true,
}) {
  final byId = {
    for (final b in existing)
      if (b.isDrive) b.id: b,
  };
  final books = <Audiobook>[];
  final kept = <String>{};
  for (final cb in chapterBooks) {
    final ids = cb.driveFileIds;
    for (var i = 0; i < ids.length; i++) {
      final fileId = ids[i];
      final id = driveBookId(fileId);
      if (!kept.add(id)) continue; // One file listed twice: once is enough.
      final title = ids.length > 1 ? '${cb.title}, Part ${i + 1}' : cb.title;
      final prior = byId[id];
      books.add(
        prior?.copyWith(
              title: title,
              chapterMatch: cb,
              chapterMatchManual: true,
            ) ??
            Audiobook(
              id: id,
              filePath: '',
              fileName: 'Google Drive',
              fileSizeBytes: 0,
              title: title,
              author: cb.authors.isEmpty ? null : cb.authorsLabel,
              narrator: cb.narrator,
              chapterMatch: cb,
              chapterMatchManual: true,
              hasEmbeddedTitle: true,
              driveFileId: fileId,
            ),
      );
    }
  }
  final removed = <Audiobook>[];
  for (final b in byId.values) {
    if (kept.contains(b.id)) continue;
    if (complete) {
      removed.add(b);
    } else {
      books.add(b);
    }
  }
  return (books: books, removed: removed);
}

/// Thrown when Drive sends a web page instead of the audio: the file isn't
/// shared with "Anyone with the link", was removed, or is over its quota.
class DriveFileUnavailable implements Exception {
  const DriveFileUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Saves Drive books on the phone for offline listening.
class DriveDownloadService {
  DriveDownloadService({
    this._baseDirProvider,
    HttpClient Function()? clientFactory,
    Uri Function(String fileId)? uriFor,
  }) : _clientFactory = clientFactory ?? HttpClient.new,
       _uriFor = uriFor ?? driveStreamUri;

  final Future<Directory> Function()? _baseDirProvider;
  final HttpClient Function() _clientFactory;
  final Uri Function(String fileId) _uriFor;
  final _cancelled = <String>{};

  Future<Directory> _dir() async {
    final base = _baseDirProvider != null
        ? await _baseDirProvider()
        : await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'drive_audio'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Where Drive file [fileId] is saved once downloaded.
  Future<String> pathFor(String fileId) async =>
      p.join((await _dir()).path, '$fileId.audio');

  /// Downloads Drive file [fileId], calling [onProgress] with the fraction
  /// done (null while the size is unknown). Returns the saved file's path,
  /// or null when [cancel] stopped it.
  Future<String?> download(
    String fileId, {
    void Function(double? fraction)? onProgress,
  }) async {
    _cancelled.remove(fileId);
    final target = await pathFor(fileId);
    final partial = File('$target.part');
    final client = _clientFactory();
    try {
      final request = await client.getUrl(_uriFor(fileId));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw DriveFileUnavailable(
          'Google Drive refused the download (HTTP ${response.statusCode}).',
        );
      }
      final type = response.headers.contentType?.mimeType ?? '';
      if (type == 'text/html') {
        await response.drain<void>();
        throw const DriveFileUnavailable(
          "Google Drive didn't send the audio. Check the file is shared with "
          '"Anyone with the link".',
        );
      }
      final total = response.contentLength > 0 ? response.contentLength : null;
      final sink = partial.openWrite();
      var received = 0;
      var stopped = false;
      try {
        await for (final chunk in response) {
          if (_cancelled.contains(fileId)) {
            stopped = true;
            break;
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(total == null ? null : received / total);
        }
      } finally {
        await sink.close();
      }
      if (stopped) {
        if (await partial.exists()) await partial.delete();
        return null;
      }
      await partial.rename(target);
      return target;
    } catch (_) {
      if (await partial.exists()) await partial.delete();
      rethrow;
    } finally {
      _cancelled.remove(fileId);
      client.close(force: true);
    }
  }

  /// Stops the download of [fileId], if one is running.
  void cancel(String fileId) => _cancelled.add(fileId);

  /// Deletes the saved copy at [path], if any.
  Future<void> delete(String path) async {
    if (path.isEmpty) return;
    final file = File(path);
    if (await file.exists()) await file.delete();
  }
}
