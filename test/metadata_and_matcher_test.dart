import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/library_scanner_service.dart';
import 'package:prologue/services/metadata_service.dart';
import 'package:prologue/utils/duration_format.dart';
import 'package:prologue/widgets/book_cover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Builds a minimal valid ID3v2.3 file with TIT2, TPE1, TALB, TYER frames
/// followed by a short dummy MPEG frame header.
Uint8List _buildSyntheticMp3({
  required String title,
  required String artist,
  required String album,
  required String year,
}) {
  final frames = BytesBuilder();

  void addTextFrame(String id, String value) {
    final textBytes = utf8.encode(value);
    final payloadSize = 1 + textBytes.length; // 0x03 UTF-8 encoding byte
    frames.add(ascii.encode(id));
    frames.add([
      (payloadSize >> 24) & 0xFF,
      (payloadSize >> 16) & 0xFF,
      (payloadSize >> 8) & 0xFF,
      payloadSize & 0xFF,
    ]);
    frames.add([0x00, 0x00]); // flags
    frames.add([0x03]); // UTF-8
    frames.add(textBytes);
  }

  addTextFrame('TIT2', title);
  addTextFrame('TPE1', artist);
  addTextFrame('TALB', album);
  addTextFrame('TYER', year);

  final frameBytes = frames.toBytes();
  final size = frameBytes.length;
  // Syncsafe integer for ID3v2.3 header
  final header = <int>[
    0x49, 0x44, 0x33, // "ID3"
    0x03, 0x00, // v2.3.0
    0x00, // flags
    (size >> 21) & 0x7F,
    (size >> 14) & 0x7F,
    (size >> 7) & 0x7F,
    size & 0x7F,
  ];

  // Minimal MPEG1 Layer III frame header (0xFFFB9000) + padding
  final mpeg = Uint8List(417);
  mpeg[0] = 0xFF;
  mpeg[1] = 0xFB;
  mpeg[2] = 0x90;
  mpeg[3] = 0x00;

  final out = BytesBuilder()
    ..add(header)
    ..add(frameBytes)
    ..add(mpeg);
  return out.toBytes();
}

void main() {
  group('AudiobookMetadataService', () {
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

    test('extracts ID3 metadata from local track file', () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_meta_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final mp3File = File(p.join(tempDir.path, 'track01.mp3'));
      await mp3File.writeAsBytes(
        _buildSyntheticMp3(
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
  });

  group('LibraryScannerService', () {
    test(
      'treats each track as its own audiobook and respects subfolder toggle',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('ab_scan_test_');
        addTearDown(() => tempDir.delete(recursive: true));

        final topBook = File(p.join(tempDir.path, 'foundation.mp3'));
        await topBook.writeAsBytes(
          _buildSyntheticMp3(
            title: 'Foundation',
            artist: 'Isaac Asimov',
            album: 'Foundation',
            year: '1951',
          ),
        );

        final nestedDir = Directory(p.join(tempDir.path, 'nested'));
        await nestedDir.create();
        final nestedBook = File(p.join(nestedDir.path, 'neuromancer.m4b'));
        await nestedBook.writeAsBytes([1, 2, 3, 4]);

        final ignoredTxt = File(p.join(tempDir.path, 'readme.txt'));
        await ignoredTxt.writeAsString('ignore');

        final scanner = LibraryScannerService(
          metadataExtractor: AudiobookMetadataService(
            coverCacheDirProvider: () async =>
                Directory(p.join(tempDir.path, 'covers')),
          ),
          isAndroidOverride: () => false,
        );

        final topOnly = await scanner.scanFolder(
          folderPath: tempDir.path,
          includeSubfolders: false,
        );
        expect(topOnly.status, FolderScanStatus.success);
        expect(topOnly.books.length, 1);
        expect(topOnly.books.first.title, 'Foundation');

        // Simulate existing progress & bookmarks before rescan with subfolders.
        final withProgress = topOnly.books.first.copyWith(
          position: const Duration(minutes: 12),
          playbackSpeed: 1.5,
        );

        final withSubfolders = await scanner.scanFolder(
          folderPath: tempDir.path,
          includeSubfolders: true,
          existingBooks: [withProgress],
        );
        expect(withSubfolders.books.length, 2);
        final rescannedFoundation = withSubfolders.books.firstWhere(
          (b) => b.fileName == 'foundation.mp3',
        );
        expect(rescannedFoundation.position, const Duration(minutes: 12));
        expect(rescannedFoundation.playbackSpeed, 1.5);
      },
    );

    test('returns permissionDenied when permission requester denies', () async {
      final scanner = LibraryScannerService(
        isAndroidOverride: () => true,
        permissionRequester: () async => false,
      );
      final res = await scanner.scanFolder(
        folderPath: '/storage/emulated/0/Audiobooks',
      );
      expect(res.status, FolderScanStatus.permissionDenied);
    });
  });

  group('ChapterBookMatcher', () {
    test('matches local audiobook to Chapter Firestore record and preserves manual links', () {
      const chapterBooks = [
        ChapterBookDetails(
          workId: 'w1',
          title: 'The Way of Kings',
          authors: ['Brandon Sanderson'],
          seriesName: 'The Stormlight Archive',
          seriesPosition: 1,
          description: 'Epic fantasy on Roshar.',
          genres: ['Fantasy'],
        ),
        ChapterBookDetails(
          workId: 'w2',
          title: 'Project Hail Mary',
          authors: ['Andy Weir'],
          description: 'Ryland Grace wakes up alone.',
        ),
      ];

      const localBook = Audiobook(
        id: 'b1',
        filePath: '/Audiobooks/way_of_kings_unabridged.m4b',
        fileName: 'way_of_kings_unabridged.m4b',
        fileSizeBytes: 1000,
        title: 'The Way of Kings (Unabridged)',
        author: 'Brandon Sanderson',
      );

      const manualBook = Audiobook(
        id: 'b2',
        filePath: '/Audiobooks/track2.mp3',
        fileName: 'track2.mp3',
        fileSizeBytes: 500,
        title: 'Track 2',
        chapterMatch: ChapterBookDetails(
          workId: 'w2',
          title: 'Project Hail Mary',
        ),
        chapterMatchManual: true,
      );

      final matched = ChapterBookMatcher.applyMatches([
        localBook,
        manualBook,
      ], chapterBooks);

      expect(matched[0].chapterMatch?.workId, 'w1');
      expect(matched[0].displaySeries, 'The Stormlight Archive #1');
      expect(matched[0].displayDescription, 'Epic fantasy on Roshar.');

      // Manual match refreshes from latest Chapter data without being overwritten.
      expect(matched[1].chapterMatch?.workId, 'w2');
      expect(
        matched[1].chapterMatch?.description,
        'Ryland Grace wakes up alone.',
      );
    });

    test(
      'prioritizes Chapter title, author, series, and cover over embedded tags',
      () {
        const chapterBooks = [
          ChapterBookDetails(
            workId: 'w_crown',
            title: 'Crown of Midnight',
            authors: ['Sarah J. Maas'],
            seriesName: 'Throne of Glass',
            seriesPosition: 2,
            coverUrl: 'https://assets.hardcover.app/edition/crown.jpg',
            genres: ['Fantasy', 'Young Adult'],
            firstPublishedYear: 2013,
          ),
        ];

        const localBook = Audiobook(
          id: 'b_crown',
          filePath: '/Audiobooks/Crown_of_Midnight___40_TOG_Book_2__41_.mp3',
          fileName: 'Crown_of_Midnight___40_TOG_Book_2__41_.mp3',
          fileSizeBytes: 357906044,
          title: 'Throne of Glass, Book 2',
          author: 'Sarah J Maas',
          album: 'Crown of Midnight',
          genre: 'Audiobook',
          hasEmbeddedTitle: true,
        );

        final matched = ChapterBookMatcher.applyMatches([
          localBook,
        ], chapterBooks).first;

        expect(matched.chapterMatch?.workId, 'w_crown');
        expect(matched.displayTitle, 'Crown of Midnight');
        expect(matched.displayAuthor, 'Sarah J. Maas');
        expect(matched.displaySeries, 'Throne of Glass #2');
        expect(
          matched.displayCoverUrl,
          'https://assets.hardcover.app/edition/crown.jpg',
        );
        expect(matched.displayGenres, ['Fantasy', 'Young Adult']);
        expect(matched.displayYear, 2013);
      },
    );
  });

  group('ChapterBookRecordBuilder', () {
    test('uses chapter_works data and prefers audiobook edition cover over work cover', () {
      final details = ChapterBookRecordBuilder.buildBookDetails(
        workId: 'cw1',
        libraryData: {
          'title': 'Stale Library Title',
          'coverUrl': 'https://example.com/print-cover.jpg',
          'activeEditionId': 'ed_print',
          'status': 'reading',
          'rating': 4.5,
        },
        chapterWorkData: {
          'title': 'Crown of Midnight',
          'authors': [
            {'id': 'a1', 'name': 'Sarah J. Maas'},
          ],
          'series': [
            {
              'seriesId': 's1',
              'name': 'Throne of Glass',
              'position': 2,
              'isPrimary': true,
            },
          ],
          'firstPublishedDate': '2013-08-27',
          'coverUrl': 'https://example.com/chapter-work-cover.jpg',
          'editions': [
            {
              'id': 'ed_print',
              'format': 'hardcover',
              'coverUrl': 'https://example.com/hardcover.jpg',
            },
            {
              'id': 'ed_audio',
              'format': 'audiobook',
              'coverUrl': 'https://example.com/audiobook-edition.jpg',
              'publisher': 'Bloomsbury Audio',
              'audioDurationSec': 44713,
              'contributors': [
                {'name': 'Elizabeth Evans', 'role': 'narrator'},
              ],
            },
          ],
        },
        userEditionsById: {
          'ed_print': {
            'workId': 'cw1',
            'format': 'hardcover',
            'coverUrl': 'https://example.com/user-print.jpg',
          },
        },
      );

      expect(details, isNotNull);
      expect(details!.title, 'Crown of Midnight');
      expect(details.authors, ['Sarah J. Maas']);
      expect(details.seriesName, 'Throne of Glass');
      expect(details.seriesPosition, 2);
      expect(details.firstPublishedYear, 2013);
      expect(details.coverUrl, 'https://example.com/audiobook-edition.jpg');
      expect(details.narrator, 'Elizabeth Evans');
      expect(details.publisher, 'Bloomsbury Audio');
      expect(details.audioDurationSec, 44713);
      expect(details.hasAudiobookCover, isTrue);
    });

    test(
      'prefers user audiobook userEdition cover over catalog audiobook cover',
      () {
        final details = ChapterBookRecordBuilder.buildBookDetails(
          workId: 'cw2',
          libraryData: {
            'title': 'Dune',
            'coverUrl': 'https://example.com/print.jpg',
          },
          chapterWorkData: {
            'title': 'Dune',
            'coverUrl': 'https://example.com/work.jpg',
            'editions': [
              {
                'id': 'ed_cat_audio',
                'format': 'audiobook',
                'coverUrl': 'https://example.com/cat-audio.jpg',
              },
            ],
          },
          userEditionsById: {
            'ed_user_audio': {
              'workId': 'cw2',
              'format': 'audible',
              'coverUrl': 'https://example.com/user-audible.jpg',
              'audioDurationOverride': 75000,
            },
          },
        );

        expect(details, isNotNull);
        expect(details!.coverUrl, 'https://example.com/user-audible.jpg');
        expect(details.audioDurationSec, 75000);
        expect(details.hasAudiobookCover, isTrue);
      },
    );

    test('marks print fallback cover with hasAudiobookCover=false and preserves local cover', () {
      final details = ChapterBookRecordBuilder.buildBookDetails(
        workId: 'cw3',
        libraryData: {
          'title': 'Heir of Fire',
          'coverUrl': 'https://assets.hardcover.app/print.jpg',
          'activeEditionId': 'ed_print',
        },
        chapterWorkData: null,
        userEditionsById: {
          'ed_print': {
            'workId': 'cw3',
            'format': 'hardcover',
            'coverUrl': 'https://assets.hardcover.app/print.jpg',
          },
        },
      );

      expect(details, isNotNull);
      expect(details!.hasAudiobookCover, isFalse);

      final bookWithLocal = Audiobook(
        id: 'b_local',
        filePath: '/Audiobooks/Heir_of_Fire.mp3',
        fileName: 'Heir_of_Fire.mp3',
        fileSizeBytes: 1000,
        title: 'Heir of Fire',
        coverPath: '/cache/heir.jpg',
        chapterMatch: details,
      );
      expect(bookWithLocal.displayCoverUrl, isNull);
      expect(bookWithLocal.defaultCoverAspectRatio, 1.0);

      final bookWithoutLocal = bookWithLocal.copyWith(clearCoverPath: true);
      expect(
        bookWithoutLocal.displayCoverUrl,
        'https://assets.hardcover.app/print.jpg',
      );
      expect(bookWithoutLocal.defaultCoverAspectRatio, closeTo(2 / 3, 0.001));
    });

    test(
      'ChapterBookDetails.fromJson infers hasAudiobookCover from legacy cache',
      () {
        final legacyAudio = ChapterBookDetails.fromJson({
          'workId': 'w1',
          'title': 'Crown of Midnight',
          'coverUrl': 'https://m.media-amazon.com/audible.jpg',
          'audioDurationSec': 45780,
        });
        final legacyPrint = ChapterBookDetails.fromJson({
          'workId': 'w2',
          'title': 'Heir of Fire',
          'coverUrl': 'https://assets.hardcover.app/print.jpg',
        });
        expect(legacyAudio.hasAudiobookCover, isTrue);
        expect(legacyPrint.hasAudiobookCover, isFalse);
      },
    );
  });

  group('BookCover sizing math', () {
    test('computes 1:1 square and 2:3 portrait dimensions within bounds', () {
      expect(
        BookCover.computeCoverSize(
          aspectRatio: 1.0,
          maxWidth: 200,
          maxHeight: 240,
        ),
        const Size(200, 200),
      );
      final portrait = BookCover.computeCoverSize(
        aspectRatio: 2 / 3,
        maxWidth: 200,
        maxHeight: 240,
      );
      expect(portrait.width, closeTo(160, 0.01));
      expect(portrait.height, closeTo(240, 0.01));
      expect(BookCover.normalizeAspectRatio(1490 / 1500), 1.0);
    });
  });

  group('Duration formatting', () {
    test('formats long remaining duration with hrs and mins', () {
      expect(
        formatLongRemainingDuration(const Duration(hours: 12, minutes: 20)),
        '12hrs 20mins left',
      );
      expect(
        formatLongRemainingDuration(const Duration(hours: 1, minutes: 1)),
        '1hr 1min left',
      );
      expect(
        formatLongRemainingDuration(const Duration(minutes: 45)),
        '45mins left',
      );
    });

    test('formats chapter durations cleanly for short and long chapters', () {
      expect(formatChapterDuration(const Duration(seconds: 45)), '45s');
      expect(formatChapterDuration(const Duration(minutes: 14)), '14m');
      expect(
        formatChapterDuration(const Duration(minutes: 14, seconds: 20)),
        '14m 20s',
      );
      expect(
        formatChapterDuration(const Duration(hours: 1, minutes: 5)),
        '1h 5m',
      );
      expect(formatChapterDuration(Duration.zero), '0s');
    });
  });
}
