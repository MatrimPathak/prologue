import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_parts.dart';
import '../models/audiobook.dart';
import '../state/library_controller.dart';
import '../state/player_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../utils/duration_format.dart';
import 'book_cover.dart';
import 'chapter_components.dart';

/// One recording of a book, with its files here (none when no audio is
/// linked yet).
typedef RecordingFiles = (BookRecording, List<Audiobook>);

/// The Play button of [book] in lists: pauses it when it plays, carries on
/// with the recording under way, else asks which one to play.
Future<void> togglePlayFromList(BuildContext context, Audiobook book) async {
  final library = context.read<LibraryController>();
  final player = context.read<PlayerController>();
  final isCurrent = player.currentBookId == book.id;
  if (!(isCurrent && player.isPlaying) && library.asksForRecording(book)) {
    final chosen = await askForRecording(context, book);
    if (chosen == null || !context.mounted) return;
    await playRecordingAsking(context, book, chosen);
    return;
  }
  if (isCurrent) {
    await player.togglePlayPause();
  } else {
    await player.openAndPlay(book);
  }
}

/// How far through the recording made of [files], counting where the player
/// is now.
BookProgress _progressOf(
  List<Audiobook> files,
  LibraryController library,
  PlayerController player,
) {
  final current = files.where((f) => f.id == player.currentBookId).firstOrNull;
  return progressAcrossParts(
    current ?? files.first,
    library.allBooks,
    liveFraction: current?.progressAt(player.position, total: player.duration),
  );
}

/// The recordings of [book] under way in its current read, for Home's card.
/// Empty with fewer than two: the card's own bar says it all.
List<EditionProgress> recordingsUnderWay(
  Audiobook book,
  LibraryController library,
  PlayerController player,
) {
  final read = {for (final f in library.filesInRead(book)) f.id};
  final rows = [
    for (final (recording, files) in library.recordingsFor(book))
      if (files.any((f) => read.contains(f.id)))
        (recording, _progressOf(files, library, player)),
    // One only looked into isn't under way.
  ].where((r) => (r.$2.fraction * 100).round() > 0).toList();
  if (rows.length < 2) return const [];
  String short(Duration d) => formatHumanDuration(d).replaceAll(' ', '');
  return [
    for (final (recording, progress) in rows)
      (
        label:
            recording.publisher != null &&
                rows.where((r) => r.$1.label == recording.label).length > 1
            ? '${recording.label}, ${recording.publisher}'
            : recording.label,
        detail: switch (progress.total) {
          final total? when total > Duration.zero =>
            '${short(total * progress.fraction)}/${short(total)}',
          _ => null,
        },
        fraction: progress.fraction,
      ),
  ];
}

/// Plays one of [book]'s recordings. The first time, with the book under way
/// on another, asks where to start. False when that is closed unanswered.
Future<bool> playRecordingAsking(
  BuildContext context,
  Audiobook book,
  RecordingFiles chosen,
) async {
  final library = context.read<LibraryController>();
  final player = context.read<PlayerController>();
  final (_, files) = chosen;
  if (files.isEmpty) return false;
  double? from;
  if (!files.any((f) => f.hasStarted)) {
    final playing = library
        .filesInRead(book)
        .where((f) => f.id == player.currentBookId)
        .firstOrNull;
    final whole = progressOfBook(
      playing ?? book,
      library.allBooks,
      liveFraction: playing?.progressAt(
        player.position,
        total: player.duration,
      ),
    );
    if (!whole.isCompleted &&
        whole.fraction >= 0.01 &&
        placeAtFraction(files, whole.fraction) != null) {
      final answer = await _askWhereToStart(context, whole.fraction);
      if (answer == null) return false;
      from = answer == 0 ? null : answer;
    }
  }
  await player.playRecording(files, from: from);
  return true;
}

/// Shows the covers of [book]'s recordings to choose one to play; null when
/// closed without choosing.
Future<RecordingFiles?> askForRecording(BuildContext context, Audiobook book) =>
    showModalBottomSheet<RecordingFiles>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: ChapterSpacing.lg),
          child: Column(
            key: const Key('recording-choice'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  ChapterSpacing.gutter,
                  0,
                  ChapterSpacing.gutter,
                  ChapterSpacing.md,
                ),
                child: Text(
                  'Which one do you want to play?',
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
              ),
              RecordingCovers(
                book: book,
                keyPrefix: 'play-recording',
                padding: const EdgeInsets.symmetric(
                  horizontal: ChapterSpacing.gutter,
                ),
                onTap: (chosen) => Navigator.of(sheet).pop(chosen),
              ),
            ],
          ),
        ),
      ),
    );

/// The share of the book to start at, 0 for the beginning; null when closed
/// without choosing.
Future<double?> _askWhereToStart(BuildContext context, double reached) =>
    showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'Where should this recording start?',
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
              ),
              ListTile(
                key: const Key('recording-continue'),
                leading: const Icon(Icons.play_arrow_rounded),
                title: Text('Continue from about ${(reached * 100).round()}%'),
                subtitle: const Text('Where you are in the book'),
                onTap: () => Navigator.of(sheet).pop(reached),
              ),
              ListTile(
                key: const Key('recording-beginning'),
                leading: const Icon(Icons.replay_rounded),
                title: const Text('Start from the beginning'),
                subtitle: const Text(
                  "The book's progress stays where it is until you pass it",
                ),
                onTap: () => Navigator.of(sheet).pop(0.0),
              ),
              const SizedBox(height: ChapterSpacing.sm),
            ],
          ),
        ),
      ),
    );

/// The covers of [book]'s recordings side by side, as Chapter shows a book's
/// editions: who reads it, its publisher, length and progress under each.
/// [selectedId] is the one whose details are shown.
class RecordingCovers extends StatelessWidget {
  const RecordingCovers({
    super.key,
    required this.book,
    required this.onTap,
    required this.keyPrefix,
    this.selectedId,
    this.padding = EdgeInsets.zero,
  });

  final Audiobook book;
  final ValueChanged<RecordingFiles> onTap;
  final String keyPrefix;
  final String? selectedId;
  final EdgeInsets padding;

  static const _width = 124.0;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final player = context.watch<PlayerController>();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, r) in library.recordingsFor(book).indexed) ...[
            if (i > 0) const SizedBox(width: ChapterSpacing.md),
            _cover(context, r, library, player),
          ],
        ],
      ),
    );
  }

  Widget _cover(
    BuildContext context,
    RecordingFiles chosen,
    LibraryController library,
    PlayerController player,
  ) {
    final (recording, files) = chosen;
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final selected = recording.id == selectedId;
    final seconds = recording.durationSec ?? 0;
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.inkMuted);
    // One without files here has no audiobook to take the cover from.
    final shown =
        files.firstOrNull ??
        Audiobook(
          id: recording.id,
          filePath: '',
          fileName: '',
          fileSizeBytes: 0,
          title: book.displayTitle,
          chapterMatch: ChapterBookDetails(
            workId: book.chapterMatch?.workId ?? '',
            title: book.displayTitle,
            coverUrl: recording.coverUrl,
            hasAudiobookCover: recording.coverUrl != null,
          ),
        );
    return Semantics(
      button: files.isNotEmpty,
      selected: selected,
      enabled: files.isNotEmpty,
      child: InkWell(
        key: Key('$keyPrefix-${recording.id}'),
        borderRadius: BorderRadius.circular(ChapterRadius.sm),
        onTap: files.isEmpty ? null : () => onTap(chosen),
        child: Opacity(
          opacity: files.isEmpty ? 0.5 : 1,
          child: SizedBox(
            width: _width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: _width,
                  height: _width,
                  alignment: Alignment.center,
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(ChapterRadius.cover),
                    border: selected
                        ? Border.all(color: colors.accent, width: 3)
                        : null,
                  ),
                  child: BookCover(
                    book: shown,
                    size: _width,
                    maxWidth: _width,
                    maxHeight: _width,
                  ),
                ),
                const SizedBox(height: ChapterSpacing.xs),
                Text(
                  recording.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: selected ? colors.accent : colors.ink,
                  ),
                ),
                if (recording.publisher case final publisher?
                    when publisher != recording.label)
                  Text(
                    publisher,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                if (seconds > 0)
                  Text(
                    formatHumanDuration(Duration(seconds: seconds)),
                    style: muted,
                  ),
                Text(_state(files, library, player), style: muted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _state(
    List<Audiobook> files,
    LibraryController library,
    PlayerController player,
  ) {
    if (files.isEmpty) return 'Not available yet';
    final progress = _progressOf(files, library, player);
    if (progress.isCompleted) return 'Finished';
    final playing =
        player.isPlaying && files.any((f) => f.id == player.currentBookId);
    if (!progress.hasStarted && !playing) {
      return 'Not started';
    }
    return '${(progress.fraction * 100).round()}% completed';
  }
}
