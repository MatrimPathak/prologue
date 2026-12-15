import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_settings.dart';
import '../models/audiobook.dart';
import '../services/library_scanner_service.dart';
import '../state/library_controller.dart';
import '../state/player_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';
import '../utils/duration_format.dart';
import '../widgets/book_cover.dart';
import '../widgets/mini_player_bar.dart';
import '../widgets/status_menu_button.dart';
import 'book_detail_screen.dart';
import 'settings_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final player = context.watch<PlayerController>();
    final books = library.visibleBooks;
    final resumeBook = library.mostRecentInProgress;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Prologue',
          style: Theme.of(context).textTheme.headlineLarge
              ?.copyWith(fontFamily: ChapterTypography.serif),
        ),
        actions: [
          PopupMenuButton<LibrarySortOrder>(
            tooltip: 'Sort (${_sortLabel(library.sortOrder)})',
            initialValue: library.sortOrder,
            onSelected: library.setSortOrder,
            icon: const Icon(Icons.sort_rounded),
            itemBuilder: (menuContext) {
              final colors = menuContext.chapterColors;
              return LibrarySortOrder.values.map((order) {
                final selected = library.sortOrder == order;
                return PopupMenuItem<LibrarySortOrder>(
                  value: order,
                  child: Row(
                    children: [
                      Icon(
                        selected ? Icons.check_rounded : Icons.sort_rounded,
                        size: 18,
                        color: selected ? colors.accent : Colors.transparent,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _sortLabel(order),
                        style: selected
                            ? TextStyle(
                                color: colors.accent,
                                fontWeight: FontWeight.w600,
                              )
                            : null,
                      ),
                    ],
                  ),
                );
              }).toList();
            },
          ),
          IconButton(
            tooltip: library.settings.gridView ? 'List View' : 'Grid View',
            onPressed: library.toggleGridView,
            icon: Icon(
              library.settings.gridView
                  ? Icons.view_list_rounded
                  : Icons.grid_view_rounded,
            ),
          ),
          IconButton(
            tooltip: 'Scan Audiobooks Folder',
            onPressed: library.isScanning
                ? null
                : () => library.scanLibrary(requestPermission: true),
            icon: library.isScanning
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              );
            },
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search title, author, series, or file...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: library.searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _searchController.clear();
                          library.setSearchQuery('');
                        },
                      )
                    : null,
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                isDense: true,
              ),
              onChanged: library.setSearchQuery,
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                ...LibraryFilter.values.map((f) {
                  final label = switch (f) {
                    LibraryFilter.all => 'All (${library.allBooks.length})',
                    LibraryFilter.listening => 'Listening',
                    LibraryFilter.unstarted => 'Unstarted',
                    LibraryFilter.completed => 'Completed',
                  };
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(label),
                      selected: library.filter == f,
                      onSelected: (_) => library.setFilter(f),
                    ),
                  );
                }),
              ],
            ),
          ),
          Expanded(child: _buildBody(context, library, player, books)),
        ],
      ),
      bottomNavigationBar: MiniPlayerBar(resumeBook: resumeBook),
    );
  }

  Widget _buildBody(
    BuildContext context,
    LibraryController library,
    PlayerController player,
    List<Audiobook> books,
  ) {
    if (!library.initialized) {
      return const Center(child: CircularProgressIndicator());
    }

    if (library.allBooks.isEmpty) {
      return _EmptyLibraryView(library: library);
    }

    if (books.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.search_off_rounded, size: 48),
              const SizedBox(height: 12),
              const Text('No audiobooks match your search or filter.'),
              const SizedBox(height: 10),
              TextButton(
                onPressed: () {
                  _searchController.clear();
                  library.setSearchQuery('');
                  library.setFilter(LibraryFilter.all);
                },
                child: const Text('Clear filters'),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => library.scanLibrary(requestPermission: true),
      child: CustomScrollView(
        slivers: [
          if (library.settings.gridView)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _BookGridCard(
                    book: books[index],
                    isActive: player.currentBookId == books[index].id,
                    isPlaying:
                        player.currentBookId == books[index].id &&
                        player.isPlaying,
                    onTap: () => _openBookDetails(context, books[index]),
                    onPlay: () => _togglePlayFromCard(player, books[index]),
                    onMarkFinished: () => player.markBookFinished(books[index]),
                    onMarkNotStarted: () =>
                        player.markBookNotStarted(books[index]),
                  ),
                  childCount: books.length,
                ),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.72,
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverList.separated(
                itemCount: books.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final book = books[index];
                  return _BookListTile(
                    book: book,
                    isActive: player.currentBookId == book.id,
                    isPlaying:
                        player.currentBookId == book.id && player.isPlaying,
                    onTap: () => _openBookDetails(context, book),
                    onPlay: () => _togglePlayFromCard(player, book),
                    onMarkFinished: () => player.markBookFinished(book),
                    onMarkNotStarted: () => player.markBookNotStarted(book),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openBookDetails(BuildContext context, Audiobook book) =>
      BookDetailScreen.open(context, bookId: book.id);

  Future<void> _togglePlayFromCard(
    PlayerController player,
    Audiobook book,
  ) async {
    if (player.currentBookId == book.id) {
      await player.togglePlayPause();
    } else {
      await player.openAndPlay(book);
    }
  }

  String _sortLabel(LibrarySortOrder order) => switch (order) {
    LibrarySortOrder.recent => 'Recently Played',
    LibrarySortOrder.series => 'Series Order',
    LibrarySortOrder.title => 'Title',
    LibrarySortOrder.author => 'Author',
    LibrarySortOrder.progress => 'Progress',
    LibrarySortOrder.duration => 'Length',
  };
}

class _BookListTile extends StatelessWidget {
  const _BookListTile({
    required this.book,
    required this.isActive,
    required this.isPlaying,
    required this.onTap,
    required this.onPlay,
    required this.onMarkFinished,
    required this.onMarkNotStarted,
  });

  final Audiobook book;
  final bool isActive;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback onPlay;
  final VoidCallback onMarkFinished;
  final VoidCallback onMarkNotStarted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    final duration = book.effectiveDuration;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ChapterRadius.lg),
        side: BorderSide(
          color: isActive ? colors.accent : colors.line.withValues(alpha: 0.5),
          width: isActive ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(ChapterRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 64,
                  child: Center(
                    child: BookCover(
                      book: book,
                      size: 64,
                      maxHeight: 76,
                      borderRadius: ChapterRadius.cover,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        book.displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontFamily: ChapterTypography.serif,
                          fontSize: 17,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        book.displayAuthor,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.inkMuted,
                        ),
                      ),
                      if (book.displaySeries != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          book.displaySeries!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      if (duration != null)
                        Text(
                          book.isCompleted
                              ? 'Finished • ${formatHumanDuration(duration)}'
                              : book.position > Duration.zero
                              ? '${formatHumanDuration(book.remaining!)} left'
                              : formatHumanDuration(duration),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.inkMuted,
                            letterSpacing: 0.2,
                          ),
                        )
                      else
                        Text(
                          book.fileExtension,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.inkMuted,
                          ),
                        ),
                      if (book.progress > 0) ...[
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(
                            ChapterRadius.pill,
                          ),
                          child: LinearProgressIndicator(
                            value: book.progress,
                            minHeight: 4,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    StatusMenuButton(
                      menuKey: ValueKey('book-card-menu-${book.id}'),
                      isFinished: book.isCompleted,
                      isNotStarted:
                          !book.isCompleted && book.position == Duration.zero,
                      badgeSurface: false,
                      onMarkFinished: onMarkFinished,
                      onMarkNotStarted: onMarkNotStarted,
                    ),
                    const SizedBox(height: 8),
                    _CardPlayButton(
                      book: book,
                      isActive: isActive,
                      isPlaying: isPlaying,
                      onPressed: onPlay,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BookGridCard extends StatelessWidget {
  const _BookGridCard({
    required this.book,
    required this.isActive,
    required this.isPlaying,
    required this.onTap,
    required this.onPlay,
    required this.onMarkFinished,
    required this.onMarkNotStarted,
  });

  final Audiobook book;
  final bool isActive;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback onPlay;
  final VoidCallback onMarkFinished;
  final VoidCallback onMarkNotStarted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.chapterColors;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: isActive
            ? BorderSide(color: colors.accent, width: 1.5)
            : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) => Stack(
                    children: [
                      Center(
                        child: BookCover(
                          book: book,
                          size: c.biggest.width,
                          maxWidth: c.biggest.width,
                          maxHeight: c.biggest.height,
                          borderRadius: ChapterRadius.cover,
                        ),
                      ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: StatusMenuButton(
                          menuKey: ValueKey('book-card-menu-${book.id}'),
                          isFinished: book.isCompleted,
                          isNotStarted:
                              !book.isCompleted &&
                              book.position == Duration.zero,
                          badgeSurface: true,
                          onMarkFinished: onMarkFinished,
                          onMarkNotStarted: onMarkNotStarted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          book.displayTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontFamily: ChapterTypography.serif,
                            fontSize: 15,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          book.displayAuthor,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (book.displaySeries != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            book.displaySeries!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  _CardPlayButton(
                    book: book,
                    isActive: isActive,
                    isPlaying: isPlaying,
                    onPressed: onPlay,
                  ),
                ],
              ),
              if (book.progress > 0) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: book.progress,
                    minHeight: 4,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CardPlayButton extends StatelessWidget {
  const _CardPlayButton({
    required this.book,
    required this.isActive,
    required this.isPlaying,
    required this.onPressed,
  });

  final Audiobook book;
  final bool isActive;
  final bool isPlaying;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    return SizedBox(
      width: 36,
      height: 36,
      child: IconButton(
        key: ValueKey('book-card-play-${book.id}'),
        tooltip: isPlaying
            ? 'Pause ${book.displayTitle}'
            : 'Play ${book.displayTitle}',
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          backgroundColor: isActive ? colors.accent : colors.surfaceRaised,
          foregroundColor: isActive ? colors.paper : colors.ink,
          side: BorderSide(
            color: isActive
                ? colors.accent
                : colors.line.withValues(alpha: 0.7),
          ),
        ),
        iconSize: 20,
        onPressed: onPressed,
        icon: Icon(isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
      ),
    );
  }
}

class _EmptyLibraryView extends StatelessWidget {
  const _EmptyLibraryView({required this.library});

  final LibraryController library;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = library.lastScanStatus;
    final folder = library.settings.audiobooksFolderPath ?? '/Audiobooks';

    final title = switch (status) {
      FolderScanStatus.permissionDenied => 'Storage permission needed',
      FolderScanStatus.folderNotFound => 'Audiobooks folder not found',
      _ => 'No audiobooks found yet',
    };

    final subtitle = switch (status) {
      FolderScanStatus.permissionDenied =>
        'Allow audio & storage access so the app can scan "$folder" and read your track metadata.',
      FolderScanStatus.folderNotFound =>
        'Could not find "$folder". Create an "audiobooks" folder on your phone storage or pick an existing folder below.',
      _ =>
        'Add audio tracks (.mp3, .m4b, .m4a, .flac, .ogg) into "$folder". Every track becomes its own audiobook with metadata.',
    };

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              status == FolderScanStatus.permissionDenied
                  ? Icons.lock_open_rounded
                  : Icons.library_music_outlined,
              size: 64,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: library.isScanning
                  ? null
                  : () => library.scanLibrary(requestPermission: true),
              icon: const Icon(Icons.folder_open_rounded),
              label: const Text('Scan Audiobooks Folder'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                final pickedUri = await FilePicker.pickDirectory(
                  dialogTitle: 'Choose audiobooks folder',
                );
                final picked = LibraryScannerService.pathFromPickedUri(
                  pickedUri,
                );
                if (picked != null && picked.isNotEmpty) {
                  await library.setAudiobooksFolder(picked);
                }
              },
              icon: const Icon(Icons.create_new_folder_outlined),
              label: const Text('Choose Different Folder'),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SettingsScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.cloud_sync_outlined),
              label: const Text('Connect Chapter App (Firestore)'),
            ),
          ],
        ),
      ),
    );
  }
}
