import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_settings.dart';
import '../services/library_scanner_service.dart';
import '../state/library_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../widgets/chapter_components.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _hostController;

  @override
  void initState() {
    super.initState();
    final library = context.read<LibraryController>();
    _hostController = TextEditingController(
      text: library.settings.chapterEmulatorHost,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        library.refreshChapterAppAvailability();
      }
    });
  }

  @override
  void dispose() {
    _hostController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final settings = library.settings;
    final colors = context.chapterColors;
    final textTheme = Theme.of(context).textTheme;

    final totalCount = library.allBooks.length;
    final listeningCount = library.countForFilter(LibraryFilter.listening);
    final finishedCount = library.countForFilter(LibraryFilter.completed);

    final email = library.chapterSession?.email ?? settings.chapterUserEmail;
    final hasChapterSession =
        library.chapterSession != null || settings.chapterUserId != null;
    final initial = (email != null && email.isNotEmpty)
        ? email[0].toUpperCase()
        : 'P';

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          ChapterSpacing.gutter,
          ChapterSpacing.md,
          ChapterSpacing.gutter,
          ChapterSpacing.xxxl,
        ),
        children: [
          Center(
            child: Column(
              children: [
                CircleAvatar(
                  radius: 42,
                  backgroundColor: colors.accentSoft,
                  child: Text(
                    initial,
                    style: textTheme.headlineMedium?.copyWith(
                      color: colors.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: ChapterSpacing.md),
                Text(
                  hasChapterSession ? 'Chapter Reader' : 'Prologue Library',
                  style: textTheme.headlineSmall,
                ),
                if (email != null && email.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    email,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                ],
                const SizedBox(height: ChapterSpacing.sm),
                ChapterPill(
                  icon: hasChapterSession
                      ? Icons.cloud_done_rounded
                      : Icons.headphones_rounded,
                  label: hasChapterSession
                      ? '${library.matchedChapterCount} linked to Chapter'
                      : '${library.allBooks.length} local audiobooks',
                ),
              ],
            ),
          ),
          const SizedBox(height: ChapterSpacing.xl),
          ChapterCard(
            child: Row(
              children: [
                Expanded(
                  child: ChapterStatTile(
                    value: '$totalCount',
                    label: 'In library',
                  ),
                ),
                const SizedBox(width: ChapterSpacing.sm),
                Expanded(
                  child: ChapterStatTile(
                    value: '$listeningCount',
                    label: 'Listening',
                  ),
                ),
                const SizedBox(width: ChapterSpacing.sm),
                Expanded(
                  child: ChapterStatTile(
                    value: '$finishedCount',
                    label: 'Finished',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: ChapterSpacing.xxl),
          const _SectionHeader('Appearance'),
          _SettingsGroup(
            children: [
              Padding(
                padding: const EdgeInsets.all(ChapterSpacing.md),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ThemePreference>(
                    key: const Key('settings-theme-segmented'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ThemePreference.system,
                        label: Text('System'),
                      ),
                      ButtonSegment(
                        value: ThemePreference.light,
                        label: Text('Light'),
                      ),
                      ButtonSegment(
                        value: ThemePreference.dark,
                        label: Text('Dark'),
                      ),
                    ],
                    selected: {settings.themePreference},
                    onSelectionChanged: (selection) async {
                      await library.updateSettings(
                        settings.copyWith(themePreference: selection.first),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: ChapterSpacing.xl),
          const _SectionHeader('CHAPTER APP'),
          _SettingsGroup(
            children: [
              Padding(
                padding: const EdgeInsets.all(ChapterSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pull book descriptions, series info, genres, ratings, and cover art from your Chapter app library.',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.inkMuted,
                      ),
                    ),
                    const SizedBox(height: ChapterSpacing.md),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ChapterConnectionMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: ChapterConnectionMode.disabled,
                            label: Text('Off'),
                          ),
                          ButtonSegment(
                            value: ChapterConnectionMode.devEmulator,
                            label: Text('Emulator'),
                          ),
                          ButtonSegment(
                            value: ChapterConnectionMode.production,
                            label: Text('Cloud'),
                          ),
                        ],
                        selected: {settings.chapterMode},
                        onSelectionChanged: (selection) async {
                          await library.updateSettings(
                            settings.copyWith(chapterMode: selection.first),
                          );
                        },
                      ),
                    ),
                    if (settings.chapterMode ==
                        ChapterConnectionMode.devEmulator) ...[
                      const SizedBox(height: ChapterSpacing.md),
                      TextField(
                        controller: _hostController,
                        decoration: const InputDecoration(
                          labelText: 'Firebase Emulator Host',
                          helperText: 'Use 10.0.2.2 for Android Emulator, or your Mac LAN IP on a physical phone',
                        ),
                        onSubmitted: (value) => library.updateSettings(
                          settings.copyWith(chapterEmulatorHost: value.trim()),
                        ),
                      ),
                      const SizedBox(height: ChapterSpacing.sm),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => library.updateSettings(
                            settings.copyWith(
                              chapterEmulatorHost: _hostController.text.trim(),
                            ),
                          ),
                          child: const Text('Save Host'),
                        ),
                      ),
                    ],
                    if (settings.chapterMode ==
                            ChapterConnectionMode.disabled &&
                        library.hasChapterApp) ...[
                      const SizedBox(height: ChapterSpacing.md),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: library.isSyncingChapter
                              ? null
                              : library.connectWithChapter,
                          icon: const Icon(Icons.link_rounded),
                          label: const Text('Connect with Chapter'),
                        ),
                      ),
                    ],
                    if (settings.chapterMode !=
                        ChapterConnectionMode.disabled) ...[
                      const SizedBox(height: ChapterSpacing.md),
                      if (hasChapterSession) ...[
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.verified_user_outlined,
                            color: colors.accent,
                          ),
                          title: Text(email ?? 'Signed in'),
                          subtitle: Text(
                            '${library.chapterBooks.length} Chapter books • ${library.matchedChapterCount} matched',
                          ),
                          trailing: TextButton(
                            onPressed: library.signOutChapter,
                            child: const Text('Sign out'),
                          ),
                        ),
                        const SizedBox(height: ChapterSpacing.sm),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: library.isSyncingChapter
                                    ? null
                                    : () async {
                                        await library.syncWithChapter();
                                        if (!context.mounted) return;
                                        if (library.chapterError == null) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                'Synced ${library.chapterBooks.length} Chapter books (${library.matchedChapterCount} matched)',
                                              ),
                                            ),
                                          );
                                        }
                                      },
                                icon: const Icon(Icons.sync_rounded),
                                label: Text(
                                  library.isSyncingChapter
                                      ? 'Syncing...'
                                      : 'Sync Books',
                                ),
                              ),
                            ),
                            if (library.chapterBooks.isNotEmpty) ...[
                              const SizedBox(width: ChapterSpacing.sm),
                              OutlinedButton(
                                onPressed: () =>
                                    _showChapterBooksPreview(context, library),
                                child: const Text('Browse'),
                              ),
                            ],
                          ],
                        ),
                      ] else ...[
                        if (library.hasChapterApp) ...[
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: library.isSyncingChapter
                                  ? null
                                  : library.connectWithChapter,
                              icon: const Icon(Icons.link_rounded),
                              label: const Text('Connect with Chapter'),
                            ),
                          ),
                          const SizedBox(height: ChapterSpacing.sm),
                        ],
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: library.isSyncingChapter
                                ? null
                                : () async {
                                    await library.updateSettings(
                                      settings.copyWith(
                                        chapterEmulatorHost: _hostController
                                            .text
                                            .trim(),
                                      ),
                                    );
                                    if (settings.chapterMode ==
                                        ChapterConnectionMode.devEmulator) {
                                      await library.signInChapterEmulator();
                                    } else {
                                      await library.signInChapterGoogle();
                                    }
                                  },
                            icon: const Icon(Icons.login_rounded),
                            label: Text(
                              settings.chapterMode ==
                                      ChapterConnectionMode.devEmulator
                                  ? 'Connect Chapter Test Reader'
                                  : 'Sign in with Google',
                            ),
                          ),
                        ),
                      ],
                    ],
                    if (library.chapterError != null) ...[
                      const SizedBox(height: ChapterSpacing.md),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(ChapterSpacing.md),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(ChapterRadius.md),
                        ),
                        child: SelectableText(
                          library.chapterError!,
                          style: textTheme.bodySmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                    if (library.chapterWarning != null) ...[
                      const SizedBox(height: ChapterSpacing.md),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(ChapterSpacing.md),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .secondaryContainer,
                          borderRadius: BorderRadius.circular(ChapterRadius.md),
                        ),
                        child: SelectableText(
                          library.chapterWarning!,
                          style: textTheme.bodySmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: ChapterSpacing.xl),
          const _SectionHeader('LOCAL LIBRARY'),
          _SettingsGroup(
            children: [
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: const Text('Audiobooks Folder'),
                subtitle: Text(
                  settings.audiobooksFolderPath ?? 'Default /Audiobooks',
                ),
                trailing: FilledButton.tonal(
                  onPressed: () => _pickFolder(context, library),
                  child: const Text('Choose'),
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.account_tree_outlined),
                title: const Text('Include subfolders'),
                subtitle: const Text(
                  'Every audio file is still treated as its own audiobook',
                ),
                value: settings.includeSubfolders,
                onChanged: (value) async {
                  await library.updateSettings(
                    settings.copyWith(includeSubfolders: value),
                  );
                  await library.scanLibrary(requestPermission: true);
                },
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(ChapterSpacing.md),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: library.resetToDefaultFolder,
                        icon: const Icon(Icons.restore_rounded),
                        label: const Text('Reset Default'),
                      ),
                    ),
                    const SizedBox(width: ChapterSpacing.sm),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: library.isScanning
                            ? null
                            : () =>
                                  library.scanLibrary(requestPermission: true),
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(
                          library.isScanning ? 'Scanning...' : 'Scan Now',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: ChapterSpacing.xl),
          const _SectionHeader('PLAYBACK CONTROLS'),
          _SettingsGroup(
            children: [
              ListTile(
                leading: const Icon(Icons.replay_10_rounded),
                title: const Text('Skip Backward'),
                trailing: DropdownButton<int>(
                  value: settings.skipBackSeconds,
                  underline: const SizedBox.shrink(),
                  items: const [10, 15, 30]
                      .map(
                        (s) => DropdownMenuItem(value: s, child: Text('${s}s')),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      library.updateSettings(
                        settings.copyWith(skipBackSeconds: value),
                      );
                    }
                  },
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.forward_30_rounded),
                title: const Text('Skip Forward'),
                trailing: DropdownButton<int>(
                  value: settings.skipForwardSeconds,
                  underline: const SizedBox.shrink(),
                  items: const [15, 30, 45, 60]
                      .map(
                        (s) => DropdownMenuItem(value: s, child: Text('${s}s')),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      library.updateSettings(
                        settings.copyWith(skipForwardSeconds: value),
                      );
                    }
                  },
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.speed_rounded),
                title: const Text('Default Speed'),
                trailing: DropdownButton<double>(
                  value: settings.defaultPlaybackSpeed,
                  underline: const SizedBox.shrink(),
                  items: const [0.75, 1.0, 1.15, 1.25, 1.5, 1.75, 2.0]
                      .map(
                        (s) => DropdownMenuItem(value: s, child: Text('${s}x')),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      library.updateSettings(
                        settings.copyWith(defaultPlaybackSpeed: value),
                      );
                    }
                  },
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.view_agenda_outlined),
                title: const Text('Chapter Timeline View'),
                subtitle: const Text(
                  'Show elapsed and remaining time per chapter in the player',
                ),
                value: settings.chapterViewEnabled,
                onChanged: (value) => library.updateSettings(
                  settings.copyWith(chapterViewEnabled: value),
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.pause_circle_outline_rounded),
                title: const Text('Pause After Chapter'),
                subtitle: const Text(
                  'Automatically pause playback at each chapter boundary',
                ),
                value: settings.pauseAfterChapter,
                onChanged: (value) => library.updateSettings(
                  settings.copyWith(pauseAfterChapter: value),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _pickFolder(
    BuildContext context,
    LibraryController library,
  ) async {
    final selectedUri = await FilePicker.pickDirectory(
      dialogTitle: 'Select your audiobooks folder',
    );
    final selected = LibraryScannerService.pathFromPickedUri(selectedUri);
    if (selected != null && selected.isNotEmpty) {
      await library.setAudiobooksFolder(selected);
    }
  }

  Future<void> _showChapterBooksPreview(
    BuildContext context,
    LibraryController library,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: 460,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(ChapterSpacing.lg),
                child: Text(
                  'Chapter Library (${library.chapterBooks.length} books)',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: library.chapterBooks.length,
                  itemBuilder: (context, idx) {
                    final book = library.chapterBooks[idx];
                    return ListTile(
                      leading: const Icon(Icons.menu_book_rounded),
                      title: Text(book.title),
                      subtitle: Text(
                        [
                          if (book.authors.isNotEmpty) book.authorsLabel,
                          if (book.seriesLabel != null) book.seriesLabel!,
                          if (book.readingStatus != null) book.readingStatus!,
                        ].join(' • '),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.chapterColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: ChapterSpacing.sm),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: colors.inkMuted,
          letterSpacing: 0.9,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ChapterCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}
