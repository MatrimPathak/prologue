import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/audiobook.dart';
import 'chapter_extractor.dart';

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

/// The Drive books [chapterBooks] call for, one per Drive file of each
/// recording, keeping what [existing] knows of each (position, bookmarks, a
/// download).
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
  for (final cb in [
    for (final b in chapterBooks)
      if (b.recordings.isEmpty)
        b
      else
        for (final r in b.recordings) b.forRecording(r.id),
  ]) {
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
              fileName: 'Streamed',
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

  /// The chapters embedded in Drive file [fileId], read without
  /// downloading it: only the parts that hold them are fetched. Empty when
  /// it has none; throws when the file can't be read.
  Future<List<AudiobookChapter>> readChapters(String fileId) async {
    final client = _clientFactory();
    try {
      final source = HttpRangeSource(client, _uriFor(fileId));
      return await ChapterExtractor.extractChaptersFrom(source);
    } finally {
      client.close(force: true);
    }
  }

  /// How long Drive file [fileId] plays, read from its header; null when the
  /// file doesn't say. Throws when it can't be read.
  Future<Duration?> readLength(String fileId) async {
    final client = _clientFactory();
    try {
      return await ChapterExtractor.readMp4Duration(
        HttpRangeSource(client, _uriFor(fileId)),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Where Drive file [fileId] is saved once downloaded, as [extension].
  /// The extension matters: players pick a decoder from it (iOS does).
  Future<String> pathFor(String fileId, String extension) async =>
      p.join((await _dir()).path, '$fileId.$extension');

  /// Downloads Drive file [fileId], calling [onProgress] with the fraction
  /// done (null while the size is unknown). Returns the saved file's path,
  /// or null when [cancel] stopped it.
  Future<String?> download(
    String fileId, {
    void Function(double? fraction)? onProgress,
  }) async {
    _cancelled.remove(fileId);
    final partial = File(await pathFor(fileId, 'part'));
    final client = _clientFactory();
    try {
      final request = await client.getUrl(_uriFor(fileId));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw DriveFileUnavailable(
          "Couldn't download the audiobook (HTTP ${response.statusCode}).",
        );
      }
      final type = response.headers.contentType?.mimeType ?? '';
      if (type == 'text/html') {
        await response.drain<void>();
        throw const DriveFileUnavailable(
          "Couldn't download the audiobook: the audio file isn't shared for "
          'listening. Check its link in Chapter\'s admin site.',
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
      final extension =
          audioExtensionFromName(
            response.headers.value('content-disposition'),
          ) ??
          audioExtensionFromType(type) ??
          await audioExtensionFromBytes(partial) ??
          'mp3';
      final target = await pathFor(fileId, extension);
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

/// Extensions Prologue plays, as the folder scanner knows them.
const _audioExtensions = {
  'mp3', 'm4b', 'm4a', 'aac', 'flac', 'ogg', 'opus', 'wav', //
};

/// The audio extension of the file name in a Content-Disposition header
/// (`attachment; filename="Dune.m4b"`), or null.
String? audioExtensionFromName(String? contentDisposition) {
  if (contentDisposition == null) return null;
  final m = RegExp(
    r"""filename\*?=(?:UTF-8'')?"?([^";]+)"?""",
    caseSensitive: false,
  ).firstMatch(contentDisposition);
  if (m == null) return null;
  final name = Uri.decodeComponent(m.group(1)!.trim());
  final dot = name.lastIndexOf('.');
  if (dot < 0) return null;
  final ext = name.substring(dot + 1).toLowerCase();
  return _audioExtensions.contains(ext) ? ext : null;
}

/// The extension for audio of MIME type [mimeType], or null.
String? audioExtensionFromType(String mimeType) => switch (mimeType) {
  'audio/mpeg' || 'audio/mp3' => 'mp3',
  'audio/mp4' || 'audio/x-m4b' || 'audio/m4b' => 'm4b',
  'audio/x-m4a' || 'audio/m4a' => 'm4a',
  'audio/aac' || 'audio/x-aac' => 'aac',
  'audio/flac' || 'audio/x-flac' => 'flac',
  'audio/ogg' || 'application/ogg' => 'ogg',
  'audio/opus' => 'opus',
  'audio/wav' || 'audio/x-wav' || 'audio/wave' => 'wav',
  _ => null,
};

/// The extension for [file]'s audio from its first bytes, or null.
Future<String?> audioExtensionFromBytes(File file) async {
  final raf = await file.open();
  try {
    final head = await raf.read(12);
    bool at(int offset, String tag) =>
        head.length >= offset + tag.length &&
        String.fromCharCodes(head.sublist(offset, offset + tag.length)) == tag;
    if (at(4, 'ftyp')) return 'm4b';
    if (at(0, 'ID3')) return 'mp3';
    if (at(0, 'fLaC')) return 'flac';
    if (at(0, 'OggS')) return 'ogg';
    if (at(0, 'RIFF') && at(8, 'WAVE')) return 'wav';
    if (head.length >= 2 && head[0] == 0xFF && head[1] & 0xF6 == 0xF0) {
      return 'aac'; // ADTS
    }
    if (head.length >= 2 && head[0] == 0xFF && head[1] & 0xE0 == 0xE0) {
      return 'mp3';
    }
    return null;
  } finally {
    await raf.close();
  }
}

/// A file at [uri] read in ranges (HTTP `Range`), as a [ByteSource]. Reads
/// go by [blockSize] blocks, each fetched once, and stop at [maxBytes] so a
/// file laid out badly can't turn into a whole download.
class HttpRangeSource implements ByteSource {
  HttpRangeSource(
    this._client,
    this._uri, {
    this.blockSize = 64 * 1024,
    this.maxBytes = 16 * 1024 * 1024,
  });

  final HttpClient _client;
  final Uri _uri;
  final int blockSize;
  final int maxBytes;
  final _blocks = <int, Uint8List>{};
  int? _length;
  var _fetched = 0;

  @override
  Future<int> length() async {
    if (_length == null) await _block(0);
    return _length!;
  }

  @override
  Future<Uint8List> read(int offset, int length) async {
    final total = await this.length();
    final end = (offset + length).clamp(0, total);
    if (offset >= end) return Uint8List(0);
    final out = BytesBuilder(copy: false);
    for (var b = offset ~/ blockSize; b * blockSize < end; b++) {
      final block = await _block(b);
      final from = (offset - b * blockSize).clamp(0, block.length);
      final to = (end - b * blockSize).clamp(0, block.length);
      out.add(Uint8List.sublistView(block, from, to));
    }
    return out.takeBytes();
  }

  Future<Uint8List> _block(int index) async {
    final cached = _blocks[index];
    if (cached != null) return cached;
    if (_fetched >= maxBytes) {
      throw StateError('Read more than $maxBytes bytes looking for chapters');
    }
    final start = index * blockSize;
    final request = await _client.getUrl(_uri);
    request.headers.set(
      HttpHeaders.rangeHeader,
      'bytes=$start-${start + blockSize - 1}',
    );
    final response = await request.close();
    if (response.statusCode != HttpStatus.partialContent) {
      await response.drain<void>();
      throw HttpException(
        'Range request answered ${response.statusCode}',
        uri: _uri,
      );
    }
    // "bytes 0-65535/1729958716": the size after the slash.
    final range = response.headers.value(HttpHeaders.contentRangeHeader);
    final size = int.tryParse(range?.split('/').last ?? '');
    if (size == null) {
      await response.drain<void>();
      throw HttpException('No file size in "$range"', uri: _uri);
    }
    _length = size;
    final bytes = BytesBuilder(copy: false);
    await response.forEach(bytes.add);
    final block = bytes.takeBytes();
    _fetched += block.length;
    return _blocks[index] = block;
  }
}
