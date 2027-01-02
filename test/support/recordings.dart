import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/drive_audio_service.dart';

/// A Court of Thorns and Roses as Elizabeth Evans reads it (10 h, one file
/// unless said otherwise) and with a full cast (8 h, two files).
ChapterBookDetails acotar({
  List<String> evans = const ['e1'],
  List<String> cast = const ['c1', 'c2'],
  String? status = 'reading',
  DateTime? statusChangedAt,
  DateTime? startedAt,
  DateTime? finishedAt,
  PlacesByEdition places = const {},
}) => ChapterBookDetails(
  workId: 'w',
  title: 'A Court of Thorns and Roses',
  authors: const ['Sarah J. Maas'],
  seriesName: 'A Court of Thorns and Roses',
  seriesPosition: 1,
  readingStatus: status,
  statusChangedAt: statusChangedAt,
  startedAt: startedAt,
  finishedAt: finishedAt,
  driveFileIds: evans,
  recordings: ChapterBookDetails.placed([
    BookRecording(
      id: 'evans',
      narrators: const ['Elizabeth Evans'],
      publisher: 'Recorded Books',
      durationSec: 36000,
      driveFileIds: evans,
      isMain: true,
    ),
    BookRecording(
      id: 'cast',
      narrators: const ['Ann', 'Ben', 'Cat', 'Dev'],
      publisher: 'Graphic Audio LLC',
      durationSec: 28800,
      driveFileIds: cast,
    ),
  ], places),
);

/// Its files, [evansAt] and [castAt] into the first of each. The full cast
/// was listened to a day later.
List<Audiobook> acotarFiles(
  ChapterBookDetails book, {
  Duration evansAt = Duration.zero,
  Duration castAt = Duration.zero,
  bool evansFinished = false,
  DateTime? playedAt,
}) => [
  for (final b in reconcileDriveBooks(
    chapterBooks: [book],
    existing: const [],
  ).books)
    if (b.chapterMatch!.recordingId == 'evans')
      b.copyWith(
        duration: const Duration(hours: 10) ~/ book.driveFileIds.length,
        position: evansFinished ? const Duration(hours: 10) : evansAt,
        isCompleted: evansFinished,
        lastPlayedAt: evansFinished || evansAt > Duration.zero
            ? playedAt ?? DateTime(2026, 12, 1)
            : null,
      )
    else
      b.copyWith(
        duration: const Duration(hours: 4),
        position: b.id == 'drive_c1' ? castAt : Duration.zero,
        lastPlayedAt: b.id == 'drive_c1' && castAt > Duration.zero
            ? DateTime(2026, 12, 2)
            : null,
      ),
];

/// The rest of the series, as linked in the admin site: each book with one
/// file by Elizabeth Evans and one to three of the full cast.
List<ChapterBookDetails> restOfSeries() => [
  for (final (key, title, position, cast) in const [
    ('acomaf', 'A Court of Mist and Fury', 2, 2),
    ('acowar', 'A Court of Wings and Ruin', 3, 3),
    ('acofas', 'A Court of Frost and Starlight', 4, 1),
    ('acosf', 'A Court of Silver Flames', 5, 2),
  ])
    ChapterBookDetails(
      workId: key,
      title: title,
      authors: const ['Sarah J. Maas'],
      seriesName: 'A Court of Thorns and Roses',
      seriesPosition: position.toDouble(),
      driveFileIds: ['${key}_e1'],
      recordings: ChapterBookDetails.placed([
        BookRecording(
          id: '${key}_evans',
          narrators: const ['Elizabeth Evans'],
          publisher: 'Recorded Books',
          durationSec: 72000,
          driveFileIds: ['${key}_e1'],
          isMain: true,
        ),
        BookRecording(
          id: '${key}_cast',
          narrators: const ['Ann', 'Ben', 'Cat', 'Dev'],
          publisher: 'Graphic Audio LLC',
          durationSec: 64800,
          driveFileIds: [for (var i = 1; i <= cast; i++) '${key}_c$i'],
        ),
      ], const {}),
    ),
];

/// Its files, none listened to.
List<Audiobook> restOfSeriesFiles() =>
    reconcileDriveBooks(chapterBooks: restOfSeries(), existing: const []).books;

/// Those of [all] that are in [restOfSeriesFiles] and were listened to,
/// finished or dated: none, unless one book's files got into another's.
List<String> touchedInSeries(Iterable<Audiobook> all) {
  final others = {for (final b in restOfSeriesFiles()) b.id};
  return [
    for (final b in all)
      if (others.contains(b.id) &&
          (b.hasStarted ||
              b.isCompleted ||
              b.lastPlayedAt != null ||
              b.startedAt != null ||
              b.finishedAt != null))
        b.id,
  ];
}
