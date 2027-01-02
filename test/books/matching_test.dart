import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_sync_service.dart';

import '../support/fakes.dart';

const _kings = ChapterBookDetails(
  workId: 'kings',
  title: 'The Way of Kings',
  authors: ['Brandon Sanderson'],
);

String? _found(String title, String author, List<ChapterBookDetails> among) =>
    ChapterBookMatcher.findBestMatch(
      bookOf('b', title: title, author: author),
      among,
    )?.workId;

/// Finding the Chapter book of an audio file, and what it then shows.
void main() {
  group('Works', () {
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

    test('case, punctuation and "unabridged" do not matter', () {
      expect(
        _found('the way of KINGS [Unabridged]', 'brandon sanderson', [_kings]),
        'kings',
      );
    });
  });

  group('Wrong input', () {
    test('another book by the same author is not matched', () {
      expect(_found('Elantris', 'Brandon Sanderson', [_kings]), isNull);
    });

    test('the same title by another author loses to the right one', () {
      const other = ChapterBookDetails(
        workId: 'other',
        title: 'The Way of Kings',
        authors: ['Someone Else'],
      );
      expect(
        _found('The Way of Kings', 'Brandon Sanderson', [other, _kings]),
        'kings',
      );
    });
  });

  group('Nothing there', () {
    test('no Chapter books: no match', () {
      expect(_found('The Way of Kings', 'Brandon Sanderson', const []), isNull);
    });

    test('a Chapter book with no title is never matched', () {
      const blank = ChapterBookDetails(workId: 'x', title: '');
      expect(_found('The Way of Kings', 'Brandon Sanderson', [blank]), isNull);
    });
  });

  group('Edge case', () {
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

    test('a book linked by hand stays when Chapter no longer lists it', () {
      final linked = bookOf('b', title: 'Track 2', match: _kings);
      final after = ChapterBookMatcher.applyMatches([linked], const []).single;
      expect(after.chapterMatch?.workId, 'kings');
    });
  });
}
