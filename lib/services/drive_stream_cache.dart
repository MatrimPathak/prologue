// just_audio's StreamAudioSource is marked experimental; it is how a source
// that isn't a URL or a file is played.
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'drive_audio_service.dart';

/// The parts of streamed audiobooks already fetched, kept on the phone.
///
/// Playing a streamed book from where it was left reads the file's index
/// first (an M4B's is often over 20 MB, at the end of the file) and then the
/// audio at that place; an Ogg file is searched for the place instead. On a
/// slow connection that took half a minute at every app start. With the
/// parts kept, the next start reads them from the phone and fetches only
/// what it hasn't had before.
///
/// Files are kept in [blockSize] blocks, one file each, under the app's
/// cache folder (which Android may also clear); past [maxBytes] the least
/// recently used blocks are removed.
class DriveStreamCache {
  DriveStreamCache({
    this._dirProvider,
    HttpClient Function()? clientFactory,
    Uri Function(String fileId)? uriFor,
    this.blockSize = 256 * 1024,
    this.maxRunBlocks = 64,
    this.maxBytes = 400 * 1024 * 1024,
  }) : _clientFactory = clientFactory ?? HttpClient.new,
       _uriFor = uriFor ?? driveStreamUri;

  final Future<Directory> Function()? _dirProvider;
  final HttpClient Function() _clientFactory;
  final Uri Function(String fileId) _uriFor;

  /// The size of each kept part.
  final int blockSize;

  /// The most blocks fetched in one request.
  final int maxRunBlocks;

  /// The most bytes kept for all files together.
  final int maxBytes;

  HttpClient? _client;
  HttpClient get _http => _client ??= _clientFactory();
  Directory? _root;

  Future<Directory> _rootDir() async {
    if (_root != null) return _root!;
    final base = _dirProvider != null
        ? await _dirProvider()
        : await getApplicationCacheDirectory();
    final dir = Directory(p.join(base.path, 'stream_cache'));
    await dir.create(recursive: true);
    return _root = dir;
  }

  Future<Directory> _dirOf(String fileId) async {
    final dir = Directory(p.join((await _rootDir()).path, fileId));
    await dir.create(recursive: true);
    return dir;
  }

  File _blockFile(Directory dir, int index) =>
      File(p.join(dir.path, '$index.part'));

  File _sizeFile(Directory dir) => File(p.join(dir.path, 'size'));

  /// The size of file [fileId] in bytes. The first time, fetches its first
  /// block, which also tells the size.
  Future<int> sizeOf(String fileId) async {
    final dir = await _dirOf(fileId);
    final known = await _readSize(dir);
    if (known != null) return known;
    await _fetchRun(fileId, dir, 0, 0, null).drain<void>();
    final size = await _readSize(dir);
    if (size == null) {
      throw HttpException('No file size', uri: _uriFor(fileId));
    }
    return size;
  }

  Future<int?> _readSize(Directory dir) async {
    final file = _sizeFile(dir);
    if (!await file.exists()) return null;
    return int.tryParse((await file.readAsString()).trim());
  }

  /// The MIME type file [fileId]'s first bytes show.
  Future<String> contentTypeOf(String fileId) async {
    final head = BytesBuilder(copy: false);
    await read(fileId, 0, 12).forEach(head.add);
    final b = head.takeBytes();
    bool at(int offset, String text) =>
        b.length >= offset + text.length &&
        String.fromCharCodes(b.sublist(offset, offset + text.length)) == text;
    if (at(0, 'OggS')) return 'audio/ogg';
    if (at(4, 'ftyp')) return 'audio/mp4';
    if (at(0, 'fLaC')) return 'audio/flac';
    if (at(0, 'RIFF')) return 'audio/wav';
    return 'audio/mpeg';
  }

  /// Bytes [start] (inclusive) to [end] (exclusive) of file [fileId], from
  /// the kept blocks where it has them and from Drive where it doesn't.
  Stream<List<int>> read(String fileId, int start, int end) async* {
    final dir = await _dirOf(fileId);
    final size = await sizeOf(fileId);
    final to = end.clamp(0, size);
    if (start >= to) return;
    var index = start ~/ blockSize;
    final last = (to - 1) ~/ blockSize;
    while (index <= last) {
      final kept = await _keptBlock(dir, index);
      if (kept != null) {
        yield _slice(kept, index, start, to);
        index++;
        continue;
      }
      var runEnd = index;
      while (runEnd < last &&
          runEnd - index + 1 < maxRunBlocks &&
          !await _blockFile(dir, runEnd + 1).exists()) {
        runEnd++;
      }
      await for (final block in _fetchRun(fileId, dir, index, runEnd, size)) {
        yield _slice(block, index, start, to);
        index++;
      }
    }
  }

  List<int> _slice(Uint8List block, int index, int start, int end) {
    final base = index * blockSize;
    final from = (start - base).clamp(0, block.length);
    final to = (end - base).clamp(0, block.length);
    return Uint8List.sublistView(block, from, to);
  }

  Future<Uint8List?> _keptBlock(Directory dir, int index) async {
    final file = _blockFile(dir, index);
    try {
      final bytes = await file.readAsBytes();
      // Marks it used, so it's removed last.
      unawaited(file.setLastModified(DateTime.now()).catchError((_) {}));
      return bytes;
    } on FileSystemException {
      return null;
    }
  }

  /// Fetches blocks [first] to [last] in one request, keeping and yielding
  /// each as it arrives. [size] is null when the file's size isn't known.
  Stream<Uint8List> _fetchRun(
    String fileId,
    Directory dir,
    int first,
    int last,
    int? size,
  ) async* {
    final uri = _uriFor(fileId);
    final from = first * blockSize;
    var to = (last + 1) * blockSize - 1;
    if (size != null && to >= size) to = size - 1;
    final request = await _http.getUrl(uri);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-$to');
    final response = await request.close();
    if (response.statusCode != HttpStatus.partialContent) {
      await response.drain<void>();
      final type = response.headers.contentType?.mimeType ?? '';
      if (type == 'text/html') {
        throw const DriveFileUnavailable(
          "This audiobook can't be played: its file was blocked, removed or "
          "isn't shared for listening. Check its link in Chapter's admin "
          'site.',
        );
      }
      throw HttpException(
        'Range request answered ${response.statusCode}',
        uri: uri,
      );
    }
    // "bytes 0-262143/604389033": the size after the slash.
    final range = response.headers.value(HttpHeaders.contentRangeHeader);
    final total = int.tryParse(range?.split('/').last ?? '');
    if (total == null) {
      await response.drain<void>();
      throw HttpException('No file size in "$range"', uri: uri);
    }
    if (size != null && total != size) {
      // The file was replaced: what was kept is of the old one.
      await response.drain<void>();
      await dir.delete(recursive: true);
      throw HttpException('The file changed while playing', uri: uri);
    }
    if (size == null) await _sizeFile(dir).writeAsString('$total');

    var index = first;
    final pending = BytesBuilder(copy: false);
    await for (final chunk in response) {
      pending.add(chunk);
      while (pending.length >= blockSize) {
        final bytes = pending.takeBytes();
        final block = Uint8List.sublistView(bytes, 0, blockSize);
        if (bytes.length > blockSize) {
          pending.add(Uint8List.sublistView(bytes, blockSize));
        }
        await _keep(dir, index, block);
        yield block;
        index++;
      }
    }
    // The file's last block is shorter than the others.
    if (pending.isNotEmpty) {
      final block = pending.takeBytes();
      if (index * blockSize + block.length == total) {
        await _keep(dir, index, block);
      }
      yield block;
    }
  }

  Future<void> _keep(Directory dir, int index, Uint8List block) async {
    final file = _blockFile(dir, index);
    final temp = File('${file.path}.${identityHashCode(block)}.tmp');
    try {
      await temp.writeAsBytes(block, flush: false);
      await temp.rename(file.path);
    } on FileSystemException {
      // Not kept: it's fetched again next time.
    }
  }

  /// Removes the least recently used blocks until at most [maxBytes] are
  /// kept.
  Future<void> trim() async {
    final root = await _rootDir();
    final blocks = <(File, FileStat)>[];
    var total = 0;
    await for (final entity in root.list(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.part')) continue;
      final stat = await entity.stat();
      blocks.add((entity, stat));
      total += stat.size;
    }
    if (total <= maxBytes) return;
    blocks.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    for (final (file, stat) in blocks) {
      if (total <= maxBytes) break;
      try {
        await file.delete();
        total -= stat.size;
      } on FileSystemException {
        // Already gone.
      }
    }
  }
}

/// A streamed book's audio as the player reads it: through [cache], so the
/// parts read before come from the phone.
class CachedDriveAudioSource extends StreamAudioSource {
  CachedDriveAudioSource(this.fileId, this.cache, {super.tag});

  final String fileId;
  final DriveStreamCache cache;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final size = await cache.sizeOf(fileId);
    final from = (start ?? 0).clamp(0, size);
    final to = (end ?? size).clamp(from, size);
    return StreamAudioResponse(
      sourceLength: size,
      contentLength: to - from,
      offset: from,
      stream: cache.read(fileId, from, to),
      contentType: await cache.contentTypeOf(fileId),
    );
  }
}
