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
  for (final t in [b.title, _fileStem(b.fileName), b.displayTitle])
    _key(splitAudioPart(t).$1),
};

String? _workOf(Audiobook b) =>
    b.chapterMatch?.partOfId ?? b.chapterMatch?.workId;

/// The files [book] is split across, in part order and [book] among them;
/// just [book] when it is whole. Files are parts of one book when each has a
/// part number and they match the same Chapter book, or share a title and
/// author once the part is taken off.
List<(int, Audiobook)> audioPartsOf(Audiobook book, Iterable<Audiobook> all) {
  final own = audioPartNumber(book);
  if (own == null) return [(1, book)];
  final work = _workOf(book);
  final titles = _titleKeys(book);
  final author = _key(book.displayAuthor);
  final parts = <int, Audiobook>{own: book};
  for (final b in all) {
    if (b.id == book.id) continue;
    final n = audioPartNumber(b);
    if (n == null || parts.containsKey(n)) continue;
    final sameWork = work != null && _workOf(b) == work;
    final sameTitle =
        _titleKeys(b).any(titles.contains) && _key(b.displayAuthor) == author;
    if (sameWork || sameTitle) parts[n] = b;
  }
  return [for (final n in parts.keys.toList()..sort()) (n, parts[n]!)];
}

/// The part that stands for the whole book in lists: the one being listened
/// to, else the first unfinished, else the last.
Audiobook representativePart(List<(int, Audiobook)> parts) {
  for (final (_, b) in parts) {
    if (b.isInProgress) return b;
  }
  for (final (_, b) in parts) {
    if (!b.isCompleted) return b;
  }
  return parts.last.$2;
}

/// [books] with each split book shown once, by its [representativePart].
List<Audiobook> collapseAudioParts(List<Audiobook> books) {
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
  for (final (_, p) in parts) {
    final ms = p.effectiveDuration?.inMilliseconds ?? 0;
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
