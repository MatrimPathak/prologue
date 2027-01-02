import 'audiobook.dart';

/// One book split across several audiobook files: "Binding 13: Part One:
/// Boys of Tommen, Book 1" and "...Part Two...". Prologue keeps each file but
/// shows the book once.

const _partWords = {
  'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, //
  'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10,
  'first': 1, 'second': 2, 'third': 3, 'fourth': 4,
  'i': 1, 'ii': 2, 'iii': 3, 'iv': 4, 'v': 5, //
  'vi': 6, 'vii': 7, 'viii': 8, 'ix': 9, 'x': 10,
};

final _partPattern = RegExp(
  r'[\s,:;\-–—(\[]*\b(?:part|pt\.?)\s*'
  r'(\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten'
  r'|first|second|third|fourth|i{1,3}|iv|vi{0,3}|ix|x)\b'
  r'(?:\s*of\s*\w+)?\s*[)\]]?',
  caseSensitive: false,
);

/// The title before its part, and the part number: "Binding 13: Part One:
/// Boys of Tommen" is ("Binding 13", 1); a title with no part is (title, null).
(String, int?) splitAudioPart(String title) {
  for (final m in _partPattern.allMatches(title)) {
    if (m.start == 0) continue;
    final raw = m.group(1)!.toLowerCase();
    final n = int.tryParse(raw) ?? _partWords[raw];
    if (n == null || n < 1) continue;
    final base = title
        .substring(0, m.start)
        .replaceAll(RegExp(r'[\s,:;\-–—(\[]+$'), '')
        .trim();
    if (base.isEmpty) continue;
    return (base, n);
  }
  return (title.trim(), null);
}

String _fileStem(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return dot > 0 ? fileName.substring(0, dot) : fileName;
}

/// Which audio part [b] is: Chapter's part number when it is matched to one
/// of a book's published parts, else the part in its title or file name.
int? audioPartNumber(Audiobook b) =>
    b.chapterMatch?.partNumber ??
    splitAudioPart(b.title).$2 ??
    splitAudioPart(_fileStem(b.fileName)).$2 ??
    splitAudioPart(b.displayTitle).$2;

String _key(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

Set<String> _titleKeys(Audiobook b) => {
  // Every streamed file has the same stand-in file name, which says nothing.
  for (final t in [
    b.title,
    if (!b.isDrive) _fileStem(b.fileName),
    b.displayTitle,
  ])
    _key(splitAudioPart(t).$1),
};

String? _workOf(Audiobook b) =>
    b.chapterMatch?.partOfId ?? b.chapterMatch?.workId;

/// The files [book] is split across, in part order and [book] among them;
/// just [book] when it is whole. Files are parts of one book when each has a
/// part number and they match the same Chapter book, or share a title and
/// author once the part is taken off; streamed files only by their Chapter
/// book. Another recording of the book is never
/// a part of this one.
List<(int, Audiobook)> audioPartsOf(Audiobook book, Iterable<Audiobook> all) {
  final own = audioPartNumber(book);
  if (own == null) return [(1, book)];
  final work = _workOf(book);
  final titles = _titleKeys(book);
  final author = _key(book.displayAuthor);
  final parts = <int, Audiobook>{own: book};
  final otherReaders = <int, Audiobook>{};
  for (final b in all) {
    if (b.id == book.id || _isOtherRecording(b, book)) continue;
    final n = audioPartNumber(b);
    if (n == null || parts.containsKey(n)) continue;
    final sameWork = work != null && _workOf(b) == work;
    // Streamed files belong to the book they are linked to in Chapter's admin
    // site, and to no other, whatever they are called.
    final sameTitle =
        !(b.isDrive && book.isDrive) &&
        _titleKeys(b).any(titles.contains) &&
        _key(b.displayAuthor) == author;
    if (!sameWork && !sameTitle) continue;
    // Parts published as books of their own can each have several
    // recordings: the one by the same reader goes with this part.
    if (b.chapterMatch?.recordingId != null &&
        book.chapterMatch?.recordingId != null &&
        b.chapterMatch?.workId != book.chapterMatch?.workId &&
        b.chapterMatch?.narrator != book.chapterMatch?.narrator) {
      otherReaders.putIfAbsent(n, () => b);
    } else {
      parts[n] = b;
    }
  }
  otherReaders.forEach((n, b) => parts.putIfAbsent(n, () => b));
  return [for (final n in parts.keys.toList()..sort()) (n, parts[n]!)];
}

/// Whether [a] and [b] are different recordings of the same book.
bool _isOtherRecording(Audiobook a, Audiobook b) =>
    a.chapterMatch != null &&
    a.chapterMatch!.workId == b.chapterMatch?.workId &&
    a.chapterMatch!.recordingId != b.chapterMatch!.recordingId;

/// The files of [book]'s whole book by recording, [book]'s own first; just
/// its own when the book has one recording here.
List<List<Audiobook>> recordingsOf(Audiobook book, Iterable<Audiobook> all) {
  List<Audiobook> files(Audiobook b) => [
    for (final (_, p) in audioPartsOf(b, all)) p,
  ];
  final out = [files(book)];
  final work = _workOf(book);
  if (book.chapterMatch?.recordingId == null || work == null) return out;
  final seen = {for (final p in out.first) p.id};
  for (final b in all) {
    if (seen.contains(b.id) ||
        b.chapterMatch?.recordingId == null ||
        _workOf(b) != work) {
      continue;
    }
    final parts = files(b);
    seen.addAll(parts.map((p) => p.id));
    out.add(parts);
  }
  return out;
}

/// Playing counts from its first second, before a place is saved.
bool _started(List<Audiobook> files) =>
    files.any((f) => f.hasStarted || f.lastPlayedAt != null);
bool _finished(List<Audiobook> files) => files.every((f) => f.isCompleted);

DateTime _lastPlayed(List<Audiobook> files) {
  final match = files.first.chapterMatch;
  final times = [for (final f in files) ?f.lastPlayedAt ?? f.finishedAt]
    ..sort();
  if (times.isNotEmpty) return times.last;
  // Finished in Chapter, never played here.
  final read = match?.readingStatus == 'read' && _finished(files);
  return (read ? match!.finishedAt ?? match.statusChangedAt : null) ??
      DateTime(0);
}

/// The [recordings] in the current read of their book: those listened to
/// since it was last finished; for a finished book, all that were started.
/// So finishing one recording finishes the book, and playing another after
/// that is a new read.
List<List<Audiobook>> recordingsInRead(List<List<Audiobook>> recordings) {
  final started = recordings.where(_started).toList();
  final finishes = started.where(_finished).map(_lastPlayed).toList()..sort();
  if (finishes.isEmpty) return started;
  final live = [
    for (final r in started)
      if (!_finished(r) && _lastPlayed(r).isAfter(finishes.last)) r,
  ];
  return live.isEmpty ? started : live;
}

/// The recording of [recordings] last listened to in the current read; the
/// finished one of a finished book; else the first.
List<Audiobook> recordingInUse(List<List<Audiobook>> recordings) {
  final read = recordingsInRead(recordings);
  if (read.isEmpty) return recordings.first;
  final done = read.where(_finished).toList();
  return (done.isEmpty ? read : done).reduce(
    (a, b) => _lastPlayed(b).isAfter(_lastPlayed(a)) ? b : a,
  );
}

/// [books] with only the files of one recording of each book: the one in
/// use ([recordingInUse]).
List<Audiobook> withOneRecording(List<Audiobook> books) {
  final hidden = <String>{};
  final seen = <String>{};
  for (final b in books) {
    if (b.chapterMatch?.recordingId == null || seen.contains(b.id)) continue;
    // In the order they are listed, so the main recording comes first.
    final recordings = recordingsOf(b, books);
    seen.addAll(recordings.expand((r) => r).map((f) => f.id));
    if (recordings.length < 2) continue;
    final keep = recordingInUse(recordings);
    for (final r in recordings) {
      if (!identical(r, keep)) hidden.addAll(r.map((f) => f.id));
    }
  }
  return hidden.isEmpty
      ? books
      : [
          for (final b in books)
            if (!hidden.contains(b.id)) b,
        ];
}

/// How far through [book] the reader is, on whichever recording of the
/// current read is furthest. Its length is left out when another recording is
/// the one in use, whose time left would be a different one. [liveFraction]
/// is as in [progressAcrossParts].
BookProgress progressOfBook(
  Audiobook book,
  Iterable<Audiobook> all, {
  double? liveFraction,
}) {
  final recordings = recordingsOf(book, all);
  BookProgress of(List<Audiobook> r) => r.any((f) => f.id == book.id)
      ? progressAcrossParts(book, all, liveFraction: liveFraction)
      : progressAcrossParts(r.first, all);
  final read = recordings.length < 2
      ? const <List<Audiobook>>[]
      : recordingsInRead(recordings);
  if (read.isEmpty) return of(recordings.first);
  final inUse = of(recordingInUse(recordings));
  final furthest = read
      .map(of)
      .reduce((a, b) => b.fraction > a.fraction ? b : a);
  if (furthest.fraction <= inUse.fraction) return inUse;
  return BookProgress(
    fraction: furthest.fraction,
    isCompleted: furthest.isCompleted,
    hasStarted: true,
  );
}

/// The length of each of [files], the parts of one book. A streamed part's
/// own length is known once it was opened; until then it's an even share of
/// what the others leave of the recording.
List<Duration?> partLengths(List<Audiobook> files) {
  final unknown = files.where((f) => f.duration == null).length;
  if (files.length < 2 || unknown == 0 || files.any((f) => !f.isDrive)) {
    return [for (final f in files) f.effectiveDuration];
  }
  final match = files.first.chapterMatch;
  final whole =
      match?.audioDurationSec != null &&
          files.every((f) => f.chapterMatch?.workId == match!.workId)
      ? Duration(seconds: match!.audioDurationSec!)
      : null;
  if (whole == null) return [for (final f in files) f.effectiveDuration];
  final known = files.fold(
    Duration.zero,
    (sum, f) => sum + (f.duration ?? Duration.zero),
  );
  final share = whole > known ? (whole - known) ~/ unknown : null;
  return [
    for (final f in files)
      f.duration ?? (share == null ? null : f.atLeastItsChapters(share)),
  ];
}

/// Where [fraction] of the way through the book is in [files], the parts of
/// one recording: which file, and the place in it. Null without a length.
(int, Duration)? placeAtFraction(List<Audiobook> files, double fraction) {
  final lengths = partLengths(files);
  if (lengths.any((l) => l == null || l <= Duration.zero)) return null;
  final total = lengths.fold(Duration.zero, (sum, l) => sum + l!);
  var left = total * fraction.clamp(0.0, 1.0);
  for (final (i, length) in lengths.indexed) {
    if (left < length! || i == files.length - 1) return (i, left);
    left -= length;
  }
  return null;
}

/// The part that stands for the whole book in lists: the unfinished one last
/// listened to, else the first unfinished, else the last.
Audiobook representativePart(List<(int, Audiobook)> parts) {
  Audiobook? last;
  for (final (_, b) in parts) {
    if (!b.isInProgress && (b.isCompleted || b.lastPlayedAt == null)) continue;
    final played = b.lastPlayedAt;
    if (last == null ||
        played != null &&
            (last.lastPlayedAt == null || played.isAfter(last.lastPlayedAt!))) {
      last = b;
    }
  }
  if (last != null) return last;
  for (final (_, b) in parts) {
    if (!b.isCompleted) return b;
  }
  return parts.last.$2;
}

/// [books] with each split book shown once, by its [representativePart], and
/// a book with several recordings by the one in use.
List<Audiobook> collapseAudioParts(List<Audiobook> all) {
  final books = withOneRecording(all);
  final hidden = <String>{};
  for (final b in books) {
    if (hidden.contains(b.id) || audioPartNumber(b) == null) continue;
    final parts = audioPartsOf(b, books);
    if (parts.length < 2) continue;
    final keep = representativePart(parts);
    for (final (_, p) in parts) {
      if (p.id != keep.id) hidden.add(p.id);
    }
  }
  if (hidden.isEmpty) return books;
  return [
    for (final b in books)
      if (!hidden.contains(b.id)) b,
  ];
}

/// How far through a book, counting every part it is split across.
class BookProgress {
  const BookProgress({
    required this.fraction,
    required this.isCompleted,
    required this.hasStarted,
    this.total,
  });

  final double fraction;
  final bool isCompleted;
  final bool hasStarted;
  final Duration? total;

  Duration? get remaining => total == null
      ? null
      : Duration(
          milliseconds: (total!.inMilliseconds * (1 - fraction)).round(),
        );
}

/// [book]'s progress; for a split book, across all its parts, each weighted
/// by its length. [liveFraction] replaces [book]'s own saved progress, for
/// the part that is playing.
BookProgress progressAcrossParts(
  Audiobook book,
  Iterable<Audiobook> all, {
  double? liveFraction,
}) {
  final parts = audioPartsOf(book, all);
  if (parts.length < 2) {
    return BookProgress(
      fraction: book.isCompleted ? 1 : liveFraction ?? book.progress,
      isCompleted: book.isCompleted,
      hasStarted: book.hasStarted,
      total: book.effectiveDuration,
    );
  }
  var totalMs = 0;
  var heardMs = 0.0;
  var known = true;
  double own(Audiobook p) => p.isCompleted
      ? 1.0
      : p.id == book.id && liveFraction != null
      ? liveFraction
      : p.progress;
  final lengths = partLengths([for (final (_, p) in parts) p]);
  for (final (i, (_, p)) in parts.indexed) {
    final ms = lengths[i]?.inMilliseconds ?? 0;
    if (ms <= 0) known = false;
    totalMs += ms;
    heardMs += ms * own(p);
  }
  final done = parts.every((e) => e.$2.isCompleted);
  return BookProgress(
    fraction: done
        ? 1
        : known && totalMs > 0
        ? (heardMs / totalMs).clamp(0.0, 1.0)
        : parts.fold<double>(0, (s, e) => s + own(e.$2)) / parts.length,
    isCompleted: done,
    hasStarted: parts.any((e) => e.$2.hasStarted),
    total: known ? Duration(milliseconds: totalMs) : null,
  );
}

/// Where [book] sits in the Chapter book its file is part of: the files
/// matched to that same book, the length of those before it, how much was
/// heard in the others, and the length of all. A whole book is just itself.
class PlaceInWholeBook {
  PlaceInWholeBook(Audiobook book, Iterable<Audiobook> all) {
    final files = [
      for (final (_, p) in audioPartsOf(book, all))
        if (p.id == book.id ||
            p.chapterMatch?.workId == book.chapterMatch?.workId)
          p,
    ];
    final own = files.indexWhere((p) => p.id == book.id);
    var sum = Duration.zero;
    var known = true;
    final lengths = partLengths(files);
    for (final (i, p) in files.indexed) {
      final length = lengths[i];
      if (length == null) known = false;
      sum += length ?? Duration.zero;
      if (i < own) before += length ?? Duration.zero;
      if (i == own) continue;
      heardElsewhere += p.isCompleted
          ? length ?? Duration.zero
          : p.heardAt(p.position);
      othersFinished = othersFinished && p.isCompleted;
    }
    total = known ? sum : null;
    isLast = own == files.length - 1;
  }

  Duration before = Duration.zero;
  Duration heardElsewhere = Duration.zero;
  late final Duration? total;
  bool othersFinished = true;
  late final bool isLast;
}
