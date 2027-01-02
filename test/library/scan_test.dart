import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/library_scanner_service.dart';
import 'package:prologue/services/metadata_service.dart';

import '../support/fakes.dart';

const _m = Duration(minutes: 1);

/// Reads a file's name only.
class _Names implements MetadataExtractor {
  @override
  Future<Audiobook> extractFromFile(File file) async => Audiobook(
    id: AudiobookMetadataService.stableIdForPath(file.path),
    filePath: file.path,
    fileName: p.basename(file.path),
    fileSizeBytes: 1,
    title: p.basenameWithoutExtension(file.path),
    duration: _m * 100,
  );
}

class _Broken implements MetadataExtractor {
  @override
  Future<Audiobook> extractFromFile(File file) async =>
      throw const FormatException('bad file');
}

/// Finding audiobooks in the folder.
void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('ab_scan_'));
  tearDown(() => dir.delete(recursive: true));

  LibraryScannerService scanner({
    MetadataExtractor? reader,
    bool allowed = true,
  }) => LibraryScannerService(
    metadataExtractor: reader ?? _Names(),
    isAndroidOverride: () => true,
    permissionRequester: () async => allowed,
  );

  Future<void> put(String name) async {
    final file = File(p.join(dir.path, name));
    await file.create(recursive: true);
  }

  Future<List<String>> found({bool subfolders = false}) async {
    final result = await scanner().scanFolder(
      folderPath: dir.path,
      includeSubfolders: subfolders,
    );
    expect(result.status, FolderScanStatus.success);
    return [for (final b in result.books) b.title];
  }

  group('Works', () {
    test('each audio file is a book, in order of name', () async {
      for (final name in ['b.mp3', 'A.m4b', 'c.opus']) {
        await put(name);
      }
      expect(await found(), ['A', 'b', 'c']);
    });

    test('folders inside are read only when asked', () async {
      await put('top.mp3');
      await put('Series/one.mp3');
      expect(await found(), ['top']);
      expect(await found(subfolders: true), ['one', 'top']);
    });

    test('a scan keeps the place, the ticks and the link', () async {
      await put('book.m4b');
      final path = p.join(dir.path, 'book.m4b');
      final known = (await _Names().extractFromFile(File(path))).copyWith(
        position: _m * 40,
        playbackSpeed: 1.5,
        chapterMatch: const ChapterBookDetails(workId: 'w', title: 'Heir'),
        chapterMatchManual: true,
      );
      final result = await scanner().scanFolder(
        folderPath: dir.path,
        existingBooks: [known],
      );
      final book = result.books.single;
      expect((book.position, book.playbackSpeed), (_m * 40, 1.5));
      expect(book.chapterMatch!.workId, 'w');
      expect(book.chapterMatchManual, isTrue);
    });

    test('a folder picked on the phone becomes its path', () {
      String? path(String uri) =>
          LibraryScannerService.pathFromPickedUri(Uri.parse(uri));
      const tree = 'content://com.android.externalstorage.documents/tree/';
      expect(
        path('${tree}primary%3ABooks%2FAudio'),
        '/storage/emulated/0/Books/Audio',
      );
      expect(path('${tree}primary%3A'), '/storage/emulated/0');
      expect(path('file:///music/books'), '/music/books');
    });
  });

  group('Wrong input', () {
    test('other files and hidden files are left out', () async {
      for (final name in ['cover.jpg', 'notes.txt', '.hidden.mp3', 'x.MP3']) {
        await put(name);
      }
      expect(await found(), ['x']);
    });

    test('no folder picked is no path', () {
      expect(LibraryScannerService.pathFromPickedUri(null), isNull);
    });
  });

  group('Nothing there', () {
    test('an empty folder has no books', () async {
      expect(await found(), isEmpty);
    });

    test('a missing folder says so, and keeps the library', () async {
      final result = await scanner().scanFolder(folderPath: '${dir.path}/gone');
      expect(result.status, FolderScanStatus.folderNotFound);
      expect(result.message, contains('gone'));
    });
  });

  group('Offline and errors', () {
    test('without permission it asks for it', () async {
      final result = await scanner(allowed: false)
          .scanFolder(folderPath: dir.path);
      expect(result.status, FolderScanStatus.permissionDenied);
      expect(result.message, contains('permission'));
    });

    test('without asking for permission it still reads the folder', () async {
      await put('a.mp3');
      final result = await scanner(allowed: false)
          .scanFolder(folderPath: dir.path, requestPermission: false);
      expect(result.books, hasLength(1));
    });

    test('a file that cannot be read is reported', () async {
      await put('a.mp3');
      final result = await scanner(reader: _Broken())
          .scanFolder(folderPath: dir.path);
      expect(result.status, FolderScanStatus.error);
    });
  });

  group('Edge case', () {
    test('a file taken away leaves the library', () async {
      final t = await TestPrologue.start([bookOf('a'), bookOf('b')]);
      t.scanner.found = [bookOf('b')];
      await t.library.scanLibrary();
      expect(t.library.allBooks.map((b) => b.id), ['b']);
    });
  });

  group('Past bug', () {
    test('not started, chosen during a scan, is kept', () async {
      final t = await TestPrologue.start([bookOf('b', position: _m * 40)]);
      t.scanner.during = () => t.library.markBookNotStarted('b');
      await t.library.scanLibrary();
      expect(t.book().position, Duration.zero);
    });
  });
}
