import 'dart:async';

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
import '../widgets/chapter_components.dart';
import '../widgets/status_menu_button.dart';
import 'book_detail_screen.dart';
import 'settings_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, this.onOpenSearch, this.onOpenSettings});

  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenSettings;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    final initialFilter = context.read<LibraryController>().filter;
    _tabController = TabController(
      length: LibraryFilter.values.length,
      vsync: this,
      initialIndex: LibraryFilter.values.indexOf(initialFilter),
    )..addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (_tabController.indexIsChanging) return;
    final filter = LibraryFilter.values[_tabController.index];
    final library = context.read<LibraryController>();
    if (library.filter != filter) {
      library.setFilter(filter);
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final player = context.watch<PlayerController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Library'),
        actions: [
          if (widget.onOpenSearch != null)
            IconButton(
              tooltip: 'Search',
              onPressed: widget.onOpenSearch,
              icon: const Icon(Icons.search_rounded),
            ),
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
          if (widget.onOpenSettings == null && widget.onOpenSearch == null)
            IconButton(
              tooltip: 'Settings',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SettingsScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.settings_outlined),
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(44),
          child: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: const EdgeInsets.fromLTRB(
              ChapterSpacing.gutter,
              0,
              ChapterSpacing.gutter,
              ChapterSpacing.sm,
            ),
            tabs: [
              for (final f in LibraryFilter.values)
                Tab(text: _tabLabel(f, library.countForFilter(f))),
            ],
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          for (final f in LibraryFilter.values)
            _ShelfTabBody(
              filter: f,
              library: library,
              player: player,
              onOpenDetails: (book) => _openBookDetails(context, book),
              onTogglePlay: (book) => _togglePlayFromCard(player, book),
              onOpenSettings: widget.onOpenSettings,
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

  String _tabLabel(LibraryFilter f, int count) => switch (f) {
    LibraryFilter.all => 'All ($count)',
    LibraryFilter.listening => 'Listening ($count)',
    LibraryFilter.unstarted => 'Unstarted ($count)',
    LibraryFilter.completed => 'Completed ($count)',
  };

  String _sortLabel(LibrarySortOrder order) => switch (order) {
    LibrarySortOrder.recent => 'Recently Played',
    LibrarySortOrder.series => 'Series Order',
    LibrarySortOrder.title => 'Title',
    LibrarySortOrder.author => 'Author',
    LibrarySortOrder.progress => 'Progress',
    LibrarySortOrder.duration => 'Length',
  };
}

class _ShelfTabBody extends StatelessWidget {
  const _ShelfTabBody({
    required this.filter,
    required this.library,
    required this.player,
    required this.onOpenDetails,
    required this.onTogglePlay,
    this.onOpenSettings,
  });

  final LibraryFilter filter;
  final LibraryController library;
  final PlayerController player;
  final ValueChanged<Audiobook> onOpenDetails;
  final ValueChanged<Audiobook> onTogglePlay;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    if (!library.initialized) {
      return const Center(child: CircularProgressIndicator());
    }

    if (library.allBooks.isEmpty) {
      return _EmptyLibraryView(
        library: library,
        onOpenSettings: onOpenSettings,
      );
    }

    final books = library.booksForFilter(filter);
    if (books.isEmpty) {
      final (title, body) = switch (filter) {
        LibraryFilter.listening => (
          'Nothing in progress',
          'Start listening to an audiobook and it will appear right here.',
        ),
        LibraryFilter.unstarted => (
          'No unstarted books',
          'Every audiobook on this shelf has already been started or finished.',
        ),
        LibraryFilter.completed => (
          'No finished books yet',
          'Books you finish listening to will be collected on this shelf.',
        ),
        LibraryFilter.all => (
          'Your shelf is empty',
          'Scan your Audiobooks folder to populate your listening library.',
        ),
      };
      return ChapterEmptyState(
        icon: Icons.headphones_rounded,
        title: title,
        body: body,
      );
    }

    return RefreshIndicator(
      onRefresh: () => library.scanLibrary(requestPermission: true),
      child: CustomScrollView(
        slivers: [
          if (library.settings.gridView)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                ChapterSpacing.gutter,
                ChapterSpacing.md,
                ChapterSpacing.gutter,
                ChapterSpacing.xxxl,
              ),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final book = books[index];
                  return _BookGridCard(
                    book: book,
                    isActive: player.currentBookId == book.id,
                    isPlaying:
                        player.currentBookId == book.id && player.isPlaying,
                    onTap: () => onOpenDetails(book),
                    onPlay: () => onTogglePlay(book),
                    onMarkFinished: () => player.markBookFinished(book),
                    onMarkNotStarted: () => player.markBookNotStarted(book),
                  );
                }, childCount: books.length),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: ChapterSpacing.md,
                  crossAxisSpacing: ChapterSpacing.md,
                  childAspectRatio: 0.72,
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                ChapterSpacing.gutter,
                ChapterSpacing.md,
                ChapterSpacing.gutter,
                ChapterSpacing.xxxl,
              ),
              sliver: SliverList.separated(
                itemCount: books.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: ChapterSpacing.md),
                itemBuilder: (context, index) {
                  final book = books[index];
                  return _BookListTile(
                    book: book,
                    isActive: player.currentBookId == book.id,
                    isPlaying:
                        player.currentBookId == book.id && player.isPlaying,
                    onTap: () => onOpenDetails(book),
                    onPlay: () => onTogglePlay(book),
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
    final whole = context.read<LibraryController>().progressOf(book);
    final duration = whole.total ?? book.effectiveDuration;

    return ChapterCard(
      padding: EdgeInsets.zero,
      borderColor: isActive ? colors.accent : null,
      borderWidth: isActive ? 1.5 : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(ChapterRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(ChapterSpacing.md),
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
                const SizedBox(width: ChapterSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        book.displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: ChapterTypography.serif,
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
                            color: colors.accent,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                      const SizedBox(height: ChapterSpacing.sm),
                      if (duration != null)
                        Text(
                          whole.isCompleted
                              ? 'Finished • ${formatHumanDuration(duration)}'
                              : whole.hasStarted && whole.remaining != null
                              ? '${formatHumanDuration(whole.remaining!)} left'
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
                      if (whole.fraction > 0) ...[
                        const SizedBox(height: 6),
                        ChapterProgressBar(fraction: whole.fraction, height: 3),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: ChapterSpacing.sm),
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
                    const SizedBox(height: ChapterSpacing.sm),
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
    final whole = context.read<LibraryController>().progressOf(book);
    return ChapterCard(
      padding: EdgeInsets.zero,
      borderColor: isActive ? colors.accent : null,
      borderWidth: isActive ? 1.5 : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(ChapterRadius.lg),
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
              const SizedBox(height: ChapterSpacing.sm),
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
                              color: colors.accent,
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
              if (whole.fraction > 0) ...[
                const SizedBox(height: 6),
                ChapterProgressBar(fraction: whole.fraction, height: 3),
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
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ChapterRadius.md),
          ),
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
  const _EmptyLibraryView({required this.library, this.onOpenSettings});

  final LibraryController library;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final status = library.lastScanStatus;
    final folder = library.settings.audiobooksFolderPath ?? '/Audiobooks';

    final title = switch (status) {
      FolderScanStatus.permissionDenied => 'Storage permission needed',
      FolderScanStatus.folderNotFound => 'Audiobooks folder not found',
      _ => 'No audiobooks found yet',
    };

    final body = switch (status) {
      FolderScanStatus.permissionDenied =>
        'Allow audio & storage access so Prologue can scan "$folder" and read your track metadata.',
      FolderScanStatus.folderNotFound =>
        'Could not find "$folder". Create an "Audiobooks" folder on your phone storage or pick a folder below.',
      _ =>
        'Add audio tracks (.mp3, .m4b, .opus, .m4a, .flac, .ogg) into "$folder" to populate your shelf.',
    };

    return ChapterEmptyState(
      icon: status == FolderScanStatus.permissionDenied
          ? Icons.lock_open_rounded
          : Icons.headphones_rounded,
      title: title,
      body: body,
      actionLabel: library.isScanning ? 'Scanning…' : 'Scan Audiobooks Folder',
      onAction: library.isScanning
          ? null
          : () => library.scanLibrary(requestPermission: true),
      extraActions: [
        OutlinedButton.icon(
          onPressed: () async {
            final pickedUri = await FilePicker.pickDirectory(
              dialogTitle: 'Choose audiobooks folder',
            );
            final picked = LibraryScannerService.pathFromPickedUri(pickedUri);
            if (picked != null && picked.isNotEmpty) {
              await library.setAudiobooksFolder(picked);
            }
          },
          icon: const Icon(Icons.create_new_folder_outlined),
          label: const Text('Choose Different Folder'),
        ),
        const SizedBox(height: ChapterSpacing.xs),
        TextButton.icon(
          onPressed: () {
            if (onOpenSettings != null) {
              onOpenSettings!();
            } else {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              );
            }
          },
          icon: const Icon(Icons.cloud_sync_outlined),
          label: const Text('Connect Chapter App (Firestore)'),
        ),
      ],
    );
  }
}
