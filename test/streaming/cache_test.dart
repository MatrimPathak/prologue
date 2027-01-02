import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/audio_player_service.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/services/drive_stream_cache.dart';
import 'package:prologue/state/player_controller.dart';

/// A stand-in for Drive: serves [file] in ranges, counting what it sends.
class _FakeDrive {
  _FakeDrive(this.file);

  final Uint8List file;
  late final HttpServer server;
  var bytesSent = 0;
  var requests = 0;
  var html = false;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      final res = request.response;
      if (html) {
        res.headers.contentType = ContentType.html;
        res.write('<html>Not shared</html>');
        await res.close();
        return;
      }
      final m = RegExp(r'bytes=(\d+)-(\d+)')
          .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
      final from = int.parse(m!.group(1)!);
      final to = (int.parse(m.group(2)!) + 1).clamp(0, file.length);
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $from-${to - 1}/${file.length}',
      );
      res.add(file.sublist(from, to));
      bytesSent += to - from;
      await res.close();
    });
  }

  Uri uri(String id) => Uri.http('127.0.0.1:${server.port}', '/$id');
}

void main() {
  late Directory dir;
  late _FakeDrive drive;
  final file = Uint8List.fromList(
    List<int>.generate(10000, (i) => (i * 7) % 256),
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('stream_cache_test');
    drive = _FakeDrive(file);
    await drive.start();
  });

  tearDown(() async {
    await drive.server.close(force: true);
    await dir.delete(recursive: true);
  });

  DriveStreamCache cache({int maxBytes = 1 << 30}) => DriveStreamCache(
    dirProvider: () async => dir,
    uriFor: drive.uri,
    blockSize: 1024,
    maxRunBlocks: 4,
    maxBytes: maxBytes,
  );

  Future<List<int>> read(DriveStreamCache c, int start, int end) async {
    final out = BytesBuilder();
    await c.read('f', start, end).forEach(out.add);
    return out.takeBytes();
  }

  group('Works', () {
    test('reads any range of the file', () async {
      final c = cache();
      expect(await c.sizeOf('f'), 10000);
      expect(await read(c, 0, 10000), file);
      expect(await read(c, 1500, 4321), file.sublist(1500, 4321));
      expect(await read(c, 9990, 20000), file.sublist(9990));
    });

    test(
      'a part read before is read from the phone, even after a restart',
      () async {
        await read(cache(), 3000, 9000);
        final sent = drive.bytesSent;

        // A new cache over the same folder: as at the next app start.
        final again = cache();
        expect(await read(again, 3000, 9000), file.sublist(3000, 9000));
        expect(drive.bytesSent, sent);

        // Only what wasn't read before is fetched.
        expect(await read(again, 0, 10000), file);
        expect(drive.bytesSent - sent, lessThanOrEqualTo(3072 + 1024));
      },
    );

    test('fetches missing blocks together, not one request each', () async {
      await read(cache(), 0, 8192);
      // Block 0 for the size, then blocks 0-7 in runs of four.
      expect(drive.requests, lessThanOrEqualTo(3));
    });

    test('a streamed book plays through the cache; a saved one, its file', () {
      final c = cache();
      const streamed = Audiobook(
        id: 'drive_f',
        filePath: '',
        fileName: 'Streamed',
        fileSizeBytes: 0,
        title: 'T',
        driveFileId: 'f',
      );
      final source = audioSourceFor(streamed, cache: c);
      expect(source, isA<CachedDriveAudioSource>());
      expect((source as CachedDriveAudioSource).fileId, 'f');
      final saved = streamed.copyWith(filePath: '/data/drive_audio/f.audio');
      expect(
        audioSourceFor(saved, cache: c),
        isNot(isA<CachedDriveAudioSource>()),
      );
    });

    test('tells the format from the first bytes', () async {
      file.setAll(0, 'OggS'.codeUnits);
      expect(await cache().contentTypeOf('f'), 'audio/ogg');
    });
  });

  group('Offline and errors', () {
    test('a file not shared for listening says so', () async {
      drive.html = true;
      expect(cache().sizeOf('f'), throwsA(isA<DriveFileUnavailable>()));
    });

    test(
      'a blocked or unreachable streamed book says why, not "Source error"',
      () {
        const streamed = Audiobook(
          id: 'drive_f',
          filePath: '',
          fileName: 'Streamed',
          fileSizeBytes: 0,
          title: 'T',
          driveFileId: 'f',
        );
        expect(
          playErrorMessage(streamed, const DriveFileUnavailable('Blocked.')),
          'Blocked.',
        );
        expect(
          playErrorMessage(streamed, const SocketException('down')),
          contains('internet connection'),
        );
      },
    );

    test('what was read before still plays with no connection', () async {
      await read(cache(), 0, 3000);
      await drive.server.close(force: true);
      expect(await read(cache(), 0, 3000), file.sublist(0, 3000));
    });
  });

  group('Edge case', () {
    test('keeps at most its limit, removing the least recently used', () async {
      final c = cache(maxBytes: 4096);
      await read(c, 0, 10000);
      await c.trim();
      var kept = 0;
      await for (final f in dir.list(recursive: true)) {
        if (f is File && f.path.endsWith('.part')) kept += await f.length();
      }
      expect(kept, lessThanOrEqualTo(4096));
    });
  });
}
