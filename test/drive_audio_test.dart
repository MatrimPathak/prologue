import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audio_parts.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/audio_player_service.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/services/library_scanner_service.dart';
import 'package:prologue/services/storage_service.dart';
import 'package:prologue/state/library_controller.dart';

import 'player_and_storage_test.dart' show FakeChapterDataSource;

const _a = '1AbCdEfGhIjKlMnOpQrStUvWxYz012345';
const _b = '1ZyXwVuTsRqPoNmLkJiHgFeDcBa543210';

ChapterBookDetails _dune({List<String> files = const [_a]}) =>
    ChapterBookDetails(
      workId: 'w_dune',
      title: 'Dune',
      authors: const ['Frank Herbert'],
      narrator: 'Scott Brick',
      driveFileIds: files,
    );

class _RealHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Drive addresses', () {
    test('stream from drive.usercontent past the virus-scan page', () {
      final uri = driveStreamUri(_a);
      expect(uri.host, 'drive.usercontent.google.com');
      expect(uri.path, '/download');
      expect(uri.queryParameters, {
        'id': _a,
        'export': 'download',
        'confirm': 't',
      });
      expect(driveBookId(_a), 'drive_$_a');
    });

    test('a Drive book streams until downloaded, then plays its file', () {
      final streamed = reconcileDriveBooks(
        chapterBooks: [_dune()],
        existing: const [],
      ).books.single;
      final source = audioSourceFor(streamed);
      expect(source, isA<UriAudioSource>());
      expect((source as UriAudioSource).uri, driveStreamUri(_a));

      final saved = streamed.copyWith(filePath: '/data/drive_audio/x.audio');
      expect(saved.isDownloaded, isTrue);
      expect(
        (audioSourceFor(saved) as UriAudioSource).uri.toFilePath(),
        '/data/drive_audio/x.audio',
      );
    });
  });

  group('Chapter catalogue', () {
    test('reads the audiobook edition\'s Drive files', () {
      final details = ChapterBookRecordBuilder.buildBookDetails(
        workId: 'w_dune',
        libraryData: null,
        chapterWorkData: {
          'title': 'Dune',
          'editions': [
            {'id': 'e1', 'format': 'paperback'},
            // An audio edition without files doesn't hide one that has them.
            {'id': 'e2', 'format': 'audiobook'},
            {
              'id': 'e3',
              'format': 'audible',
              'driveFileIds': [_a, ' ', _b, _a],
            },
          ],
        },
        userEditionsById: const {},
      );
      expect(details!.driveFileIds, [_a, _b]);
      final again = ChapterBookDetails.fromJson(details.toJson());
      expect(again.driveFileIds, [_a, _b]);
    });

    test('a book without Drive files has none', () {
      final details = ChapterBookRecordBuilder.buildBookDetails(
        workId: 'w',
        libraryData: null,
        chapterWorkData: {
          'title': 'Paper only',
          'editions': [
            {'id': 'e1', 'format': 'paperback'},
          ],
        },
        userEditionsById: const {},
      );
      expect(details!.driveFileIds, isEmpty);
    });
  });

  group('downloaded file extension', () {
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

  group('reconcileDriveBooks', () {
    test('lists one book per file, as parts of one book', () {
      final books = reconcileDriveBooks(
        chapterBooks: [
          _dune(files: [_a, _b]),
          const ChapterBookDetails(workId: 'w_none', title: 'No audio'),
        ],
        existing: const [],
      ).books;
      expect(books.map((b) => b.id), [driveBookId(_a), driveBookId(_b)]);
      expect(books.map((b) => b.title), ['Dune, Part 1', 'Dune, Part 2']);
      expect(books.every((b) => b.chapterMatchManual), isTrue);
      expect(books.first.displayAuthor, 'Frank Herbert');
      expect(collapseAudioParts(books), hasLength(1));
      expect(audioPartNumber(books[1]), 2);
    });

    test('keeps progress and downloads, and drops unlisted files', () {
      final first = reconcileDriveBooks(
        chapterBooks: [
          _dune(files: [_a, _b]),
        ],
        existing: const [],
      ).books;
      final listened = [
        first[0].copyWith(
          position: const Duration(minutes: 7),
          filePath: '/saved/a.audio',
        ),
        first[1],
        const Audiobook(
          id: 'local',
          filePath: '/Audiobooks/x.mp3',
          fileName: 'x.mp3',
          fileSizeBytes: 1,
          title: 'Local',
        ),
      ];
      final next = reconcileDriveBooks(
        chapterBooks: [_dune()],
        existing: listened,
      );
      expect(next.books.single.id, driveBookId(_a));
      expect(next.books.single.title, 'Dune');
      expect(next.books.single.position, const Duration(minutes: 7));
      expect(next.books.single.isDownloaded, isTrue);
      expect(next.removed.single.id, driveBookId(_b));

      // The catalogue unread: nothing is dropped.
      final unread = reconcileDriveBooks(
        chapterBooks: const [],
        existing: listened,
        complete: false,
      );
      expect(unread.books, hasLength(2));
      expect(unread.removed, isEmpty);
    });
  });

  group('LibraryController', () {
    late Directory tempDir;
    late LibraryController library;
    late FakeChapterDataSource chapter;
    late HttpServer server;
    var body = <int>[];
    var contentType = ContentType.binary;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('drive_test_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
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
          clientFactory: () =>
              HttpOverrides.runWithHttpOverrides(HttpClient.new, _RealHttp()),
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

    test('a listen Chapter has at the end counts as finished', () async {
      ChapterBookDetails withProgress(int sec, int day) => ChapterBookDetails(
        workId: 'w_dune',
        title: 'Dune',
        authors: const ['Frank Herbert'],
        driveFileIds: const [_a],
        audioDurationSec: 3600,
        audioProgressSec: sec,
        audioProgressRecordedAt: DateTime(2026, 12, day),
      );

      chapter.books = [withProgress(1800, 1)];
      await library.syncWithChapter();
      var book = library.findById(driveBookId(_a))!;
      expect(book.position, const Duration(minutes: 30));
      expect(book.isCompleted, isFalse);

      chapter.books = [withProgress(3600, 2)];
      await library.syncWithChapter();
      book = library.findById(driveBookId(_a))!;
      expect(book.isCompleted, isTrue);
      expect(library.countForFilter(LibraryFilter.listening), 0);
    });

    test('a book read in Chapter counts as finished', () async {
      chapter.books = [
        ChapterBookDetails(
          workId: 'w_dune',
          title: 'Dune',
          authors: const ['Frank Herbert'],
          driveFileIds: const [_a],
          readingStatus: 'read',
        ),
      ];
      await library.syncWithChapter();
      expect(library.findById(driveBookId(_a))!.isCompleted, isTrue);
      expect(library.countForFilter(LibraryFilter.unstarted), 0);
    });

    test('looks for a streamed book\'s chapters once', () async {
      await library.syncWithChapter();
      final id = driveBookId(_a);
      // The test server sends whole files, not ranges: nothing is read.
      await library.readChaptersOf(id);
      expect(library.findById(id)!.chapters, isEmpty);
      expect(library.chaptersPending(id), isFalse);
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
  });
}
