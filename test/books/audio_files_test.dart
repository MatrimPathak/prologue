import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:prologue/services/chapter_extractor.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/services/metadata_service.dart';

import '../support/audio_files.dart';

/// Reading title, author, length and chapters from audio files.
void main() {
  final m4b = m4bWithChapters([
    (0, 'Opening Credits'),
    (17321, 'Chapter 1'),
    (1258125, 'Part I - Chapter 2'),
  ]);

  group('Works', () {
    test('extracts ID3 metadata from local track file', () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_meta_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final mp3File = File(p.join(tempDir.path, 'track01.mp3'));
      await mp3File.writeAsBytes(
        mp3With(
          title: 'Dune',
          artist: 'Frank Herbert',
          album: 'Dune Chronicles',
          year: '1965',
        ),
      );

      final service = AudiobookMetadataService(
        coverCacheDirProvider: () async =>
            Directory(p.join(tempDir.path, 'covers')),
      );

      final book = await service.extractFromFile(mp3File);
      expect(book.title, 'Dune');
      expect(book.author, 'Frank Herbert');
      expect(book.album, 'Dune Chronicles');
      expect(book.year, 1965);
      expect(book.hasEmbeddedTitle, isTrue);
      expect(book.fileExtension, 'MP3');
    });

    test('extracts QuickTime chap track chapters from M4B', () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_m4b_chap_');
      addTearDown(() => tempDir.delete(recursive: true));

      final m4bFile = File(p.join(tempDir.path, 'dcc_book1.m4b'));
      await m4bFile.writeAsBytes(
        m4bWithChapters([
          (0, 'Opening Credits'),
          (17321, 'Chapter 1'),
          (1258125, 'Part I - Chapter 2'),
        ]),
      );

      final service = AudiobookMetadataService(
        coverCacheDirProvider: () async =>
            Directory(p.join(tempDir.path, 'covers')),
      );
      final book = await service.extractFromFile(m4bFile);
      expect(book.title, 'Book One');
      expect(book.chapters, hasLength(3));
      expect(book.chapters[0].title, 'Opening Credits');
      expect(book.chapters[0].start, Duration.zero);
      expect(book.chapters[1].title, 'Chapter 1');
      expect(book.chapters[1].start, const Duration(milliseconds: 17321));
      expect(book.chapters[2].title, 'Part I - Chapter 2');
      expect(book.chapters[2].start, const Duration(milliseconds: 1258125));
    });

    test('extracts Opus VorbisComment chapters and recovers metadata when reader fails', () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_opus_chap_');
      addTearDown(() => tempDir.delete(recursive: true));

      final opusFile = File(p.join(tempDir.path, 'hp_opus.opus'));
      // Multi-page OpusTags + eosHeaderType=0x05 triggers audio_metadata_reader
      // failure, exercising both chapter extraction and OGG fallback recovery.
      await opusFile.writeAsBytes(
        opusWith(
          [
            'TITLE=Half-Blood Prince',
            'ARTIST=J.K. Rowling',
            'ALBUM=Harry Potter',
            'DATE=2026',
            'DESCRIPTION=Long description ${'x' * 300}',
            'CHAPTER000=00:00:00.000',
            'CHAPTER000NAME=Opening Credits',
            'CHAPTER001=00:01:04.166',
            'CHAPTER001NAME=Chapter One: The Other Minister',
            'CHAPTER002=01:03:18.960',
            'CHAPTER002NAME=Chapter Two',
          ],
          splitCommentAcrossPages: true,
          eosHeaderType: 0x05,
        ),
      );

      final service = AudiobookMetadataService(
        coverCacheDirProvider: () async =>
            Directory(p.join(tempDir.path, 'covers')),
      );
      final book = await service.extractFromFile(opusFile);
      expect(book.title, 'Half-Blood Prince');
      expect(book.author, 'J.K. Rowling');
      expect(book.year, 2026);
      expect(book.duration, const Duration(seconds: 10));
      expect(book.chapters, hasLength(3));
      expect(book.chapters[0].title, 'Opening Credits');
      expect(book.chapters[0].start, Duration.zero);
      expect(book.chapters[1].title, 'Chapter One: The Other Minister');
      expect(
        book.chapters[1].start,
        const Duration(minutes: 1, seconds: 4, milliseconds: 166),
      );
      expect(book.chapters[2].title, 'Chapter Two');
      expect(
        book.chapters[2].start,
        const Duration(hours: 1, minutes: 3, seconds: 18, milliseconds: 960),
      );
    });

    test('extracts ID3v2 CHAP frames from MP3', () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_mp3_chap_');
      addTearDown(() => tempDir.delete(recursive: true));

      final mp3File = File(p.join(tempDir.path, 'chapters.mp3'));
      await mp3File.writeAsBytes(
        mp3WithChapters([(0, 'Prologue'), (125000, 'Chapter 1')]),
      );

      final chapters = await ChapterExtractor.extractChapters(mp3File);
      expect(chapters, hasLength(2));
      expect(chapters[0].title, 'Prologue');
      expect(chapters[0].start, Duration.zero);
      expect(chapters[1].title, 'Chapter 1');
      expect(chapters[1].start, const Duration(seconds: 125));
    });

    test(
      'extracts FLAC CUESHEET, Matroska, and sidecar .cue chapters',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('ab_other_chap_');
        addTearDown(() => tempDir.delete(recursive: true));

        final flacFile = File(p.join(tempDir.path, 'book.flac'));
        await flacFile.writeAsBytes(
          flacWithChapters([(1, 0), (2, 44100 * 30)]),
        );
        final flacChapters = await ChapterExtractor.extractChapters(flacFile);
        expect(flacChapters, hasLength(2));
        expect(flacChapters[0].title, 'Chapter 1');
        expect(flacChapters[1].start, const Duration(seconds: 30));

        final mkaFile = File(p.join(tempDir.path, 'book.mka'));
        await mkaFile.writeAsBytes(
          matroskaWithChapters([(0, 'Intro'), (45000, 'Chapter 1')]),
        );
        final mkaChapters = await ChapterExtractor.extractChapters(mkaFile);
        expect(mkaChapters, hasLength(2));
        expect(mkaChapters[0].title, 'Intro');
        expect(mkaChapters[1].title, 'Chapter 1');
        expect(mkaChapters[1].start, const Duration(seconds: 45));

        final wavFile = File(p.join(tempDir.path, 'book.wav'));
        await wavFile.writeAsBytes(Uint8List(32));
        final cueFile = File(p.join(tempDir.path, 'book.cue'));
        await cueFile.writeAsString(
          'TRACK 01 AUDIO\n'
          '  TITLE "Opening"\n'
          '  INDEX 01 00:00:00\n'
          'TRACK 02 AUDIO\n'
          '  TITLE "Part One"\n'
          '  INDEX 01 02:30:00\n',
        );
        final cueChapters = await ChapterExtractor.extractChapters(wavFile);
        expect(cueChapters, hasLength(2));
        expect(cueChapters[0].title, 'Opening');
        expect(cueChapters[1].title, 'Part One');
        expect(cueChapters[1].start, const Duration(minutes: 2, seconds: 30));
      },
    );

    test('match the file\'s, across small blocks', () async {
      final (server, _) = await rangeServer(m4b);
      addTearDown(() => server.close(force: true));
      final http = realHttpClient();
      addTearDown(() => http.close(force: true));
      final chapters = await ChapterExtractor.extractChaptersFrom(
        HttpRangeSource(
          http,
          Uri.http('127.0.0.1:${server.port}', '/f'),
          blockSize: 64,
        ),
      );
      expect(chapters.map((c) => c.title), [
        'Opening Credits',
        'Chapter 1',
        'Part I - Chapter 2',
      ]);
    });

    test('through DriveDownloadService.readChapters', () async {
      final (server, sent) = await rangeServer(m4b);
      addTearDown(() => server.close(force: true));
      final service = DriveDownloadService(
        baseDirProvider: () async => Directory.systemTemp,
        clientFactory: realHttpClient,
        uriFor: (id) => Uri.http('127.0.0.1:${server.port}', '/$id'),
      );
      final chapters = await service.readChapters('x');
      expect(chapters, hasLength(3));
      expect(sent[0], greaterThan(0));
    });
  });

  group('Wrong input', () {
    test('cleans filenames and validates extensions', () {
      expect(AudiobookMetadataService.isSupportedAudioFile('book.mp3'), isTrue);
      expect(AudiobookMetadataService.isSupportedAudioFile('book.M4B'), isTrue);
      expect(
        AudiobookMetadataService.isSupportedAudioFile('notes.txt'),
        isFalse,
      );

      expect(
        AudiobookMetadataService.cleanFileNameAsTitle(
          '/Audiobooks/project_hail_mary_(Unabridged).m4b',
        ),
        'project hail mary',
      );
    });

    test('a damaged file is still listed, by its file name', () async {
      final dir = await Directory.systemTemp.createTemp('ab_damaged_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'mistborn.m4b'));
      await file.writeAsBytes([1, 2, 3, 4]);
      final book = await AudiobookMetadataService(
        coverCacheDirProvider: () async => dir,
      ).extractFromFile(file);
      expect(book.title, 'mistborn');
      expect(book.chapters, isEmpty);
      expect(book.hasEmbeddedTitle, isFalse);
    });
  });

  group('Nothing there', () {
    test('a file with no chapters has none', () async {
      final dir = await Directory.systemTemp.createTemp('ab_nochap_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'plain.mp3'));
      await file.writeAsBytes(
        mp3With(title: 'T', artist: 'A', album: 'B', year: '2020'),
      );
      expect(await ChapterExtractor.extractChapters(file), isEmpty);
    });
  });

  group('Offline and errors', () {
    test('refuse a server that ignores ranges', () async {
      // A plain answer would be the whole book: never read as a range.
      final (server, _) = await rangeServer(m4b, ranges: false);
      addTearDown(() => server.close(force: true));
      final http = realHttpClient();
      addTearDown(() => http.close(force: true));
      final source = HttpRangeSource(
        http,
        Uri.http('127.0.0.1:${server.port}', '/f'),
      );
      await expectLater(source.length(), throwsA(isA<HttpException>()));
      expect(await ChapterExtractor.extractChaptersFrom(source), isEmpty);
    });
  });
}
