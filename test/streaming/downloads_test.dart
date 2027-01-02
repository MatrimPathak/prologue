import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/services/library_scanner_service.dart';
import 'package:prologue/services/storage_service.dart';
import 'package:prologue/state/library_controller.dart';

import '../support/audio_files.dart';
import '../support/fakes.dart';

const _a = '1AbCdEfGhIjKlMnOpQrStUvWxYz012345';

ChapterBookDetails _dune({List<String> files = const [_a]}) =>
    ChapterBookDetails(
      workId: 'w_dune',
      title: 'Dune',
      authors: const ['Frank Herbert'],
      driveFileIds: files,
    );

/// Streamed books in the library: listed, downloaded, removed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late LibraryController library;
  late FakeChapterDataSource chapter;
  late HttpServer server;
  var body = <int>[];
  var contentType = ContentType.binary;
  var status = HttpStatus.ok;

  setUp(() async {
    body = [];
    contentType = ContentType.binary;
    status = HttpStatus.ok;
    tempDir = await Directory.systemTemp.createTemp('drive_test_');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      req.response.statusCode = status;
      req.response.headers.contentType = contentType;
      req.response.contentLength = body.length;
      req.response.add(body);
      req.response.close();
    });
    final storage = LocalStorageService(baseDirProvider: () async => tempDir);
    await storage.saveSettings(
      const AppSettings(chapterMode: ChapterConnectionMode.production),
    );
    chapter = FakeChapterDataSource()..books = [_dune()];
    library = LibraryController(
      storage: storage,
      scanner: LibraryScannerService(
        isAndroidOverride: () => false,
        defaultFolderResolver: () async => tempDir.path,
        permissionRequester: () async => true,
      ),
      chapterSync: ChapterSyncService(dataSource: chapter),
      driveDownloads: DriveDownloadService(
        baseDirProvider: () async => tempDir,
        // Every request goes to the local server instead of Drive.
        // The test binding fakes HttpClient; this one is real.
        clientFactory: () => realHttpClient(),
        // Every download goes to the local server instead of Drive.
        uriFor: (id) => Uri.http('127.0.0.1:${server.port}', '/$id'),
      ),
    );
    await library.init(autoScan: false);
  });

  tearDown(() async {
    await server.close(force: true);
    await tempDir.delete(recursive: true);
  });

  group('Works', () {
    test('a signed-in start fetches Drive books by itself', () async {
      // setUp's init already ran with the start-up sync.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(library.findById(driveBookId(_a))?.displayTitle, 'Dune');
    });

    test('adds Drive books on sync and keeps them through a rescan', () async {
      await library.syncWithChapter();
      expect(library.findById(driveBookId(_a))?.displayTitle, 'Dune');

      await library.scanLibrary(requestPermission: false);
      expect(library.findById(driveBookId(_a)), isNotNull);

      chapter.books = const [];
      await library.syncWithChapter();
      expect(library.findById(driveBookId(_a)), isNull);
    });

    test('downloads a Drive book, then removes the download', () async {
      body = List<int>.generate(4096, (i) => i % 256);
      await library.syncWithChapter();
      final id = driveBookId(_a);

      await library.downloadBook(id);
      final saved = library.findById(id)!;
      expect(library.downloadError, isNull);
      expect(saved.isDownloaded, isTrue);
      expect(await File(saved.filePath).readAsBytes(), body);
      // Unknown type and bytes: saved as .mp3, never a made-up extension.
      expect(saved.filePath, endsWith('$_a.mp3'));
      expect(saved.fileSizeBytes, 4096);
      expect(library.isDownloading(id), isFalse);

      await library.removeDownload(id);
      final streamed = library.findById(id)!;
      expect(streamed.isDownloaded, isFalse);
      expect(streamed.isDrive, isTrue);
      expect(File(saved.filePath).existsSync(), isFalse);
    });

    test('comes from the file name, the type, then the bytes', () async {
      expect(audioExtensionFromName('attachment; filename="Dune.M4B"'), 'm4b');
      expect(
        audioExtensionFromName("attachment; filename*=UTF-8''Dune%20Part.mp3"),
        'mp3',
      );
      expect(audioExtensionFromName('attachment; filename="notes.txt"'), null);
      expect(audioExtensionFromName(null), null);
      expect(audioExtensionFromType('audio/mpeg'), 'mp3');
      expect(audioExtensionFromType('audio/x-m4b'), 'm4b');
      expect(audioExtensionFromType('application/octet-stream'), null);

      final dir = await Directory.systemTemp.createTemp('drive_ext_');
      addTearDown(() => dir.delete(recursive: true));
      Future<String?> sniff(List<int> bytes) async {
        final f = File('${dir.path}/f')..writeAsBytesSync(bytes);
        return audioExtensionFromBytes(f);
      }

      expect(await sniff([0, 0, 0, 32, ...'ftypM4B '.codeUnits]), 'm4b');
      expect(await sniff([...'ID3'.codeUnits, 4, 0]), 'mp3');
      expect(await sniff([0xFF, 0xFB, 0x90]), 'mp3');
      expect(await sniff([0xFF, 0xF1, 0x50]), 'aac');
      expect(await sniff('OggS'.codeUnits), 'ogg');
      expect(await sniff([1, 2, 3]), null);
    });
  });

  group('Offline and errors', () {
    test('refuses a web page instead of audio', () async {
      body = '<html>Sign in</html>'.codeUnits;
      contentType = ContentType.html;
      await library.syncWithChapter();
      final id = driveBookId(_a);

      await library.downloadBook(id);
      expect(library.findById(id)!.isDownloaded, isFalse);
      expect(library.downloadError, contains("isn't shared for listening"));
      contentType = ContentType.binary;
    });

    test('a server error leaves the book streamed and says so', () async {
      status = HttpStatus.internalServerError;
      await library.syncWithChapter();
      await library.downloadBook(driveBookId(_a));
      expect(library.findById(driveBookId(_a))!.isDownloaded, isFalse);
      expect(library.downloadError, isNotNull);
      expect(library.isDownloading(driveBookId(_a)), isFalse);
    });

    test('a download that failed works on the next try', () async {
      status = HttpStatus.internalServerError;
      await library.syncWithChapter();
      await library.downloadBook(driveBookId(_a));
      status = HttpStatus.ok;
      body = List.filled(64, 7);
      await library.downloadBook(driveBookId(_a));
      expect(library.findById(driveBookId(_a))!.isDownloaded, isTrue);
      expect(library.downloadError, isNull);
    });
  });

  group('Edge case', () {
    test('looks for a streamed book\'s chapters once', () async {
      await library.syncWithChapter();
      final id = driveBookId(_a);
      // The test server sends whole files, not ranges: nothing is read.
      await library.readChaptersOf(id);
      expect(library.findById(id)!.chapters, isEmpty);
      expect(library.chaptersPending(id), isFalse);
    });

    test('a downloaded book is still downloaded after a sync', () async {
      body = List.filled(64, 7);
      await library.syncWithChapter();
      await library.downloadBook(driveBookId(_a));
      await library.syncWithChapter();
      expect(library.findById(driveBookId(_a))!.isDownloaded, isTrue);
    });
  });

  group('Nothing there', () {
    test('downloading a book that is not listed does nothing', () async {
      await library.downloadBook('drive_none');
      expect(library.downloadError, isNull);
      expect(library.isDownloading('drive_none'), isFalse);
    });
  });
}
