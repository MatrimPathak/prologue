import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_settings.dart';
import '../services/library_scanner_service.dart';
import '../state/library_controller.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _hostController;

  @override
  void initState() {
    super.initState();
    final settings = context.read<LibraryController>().settings;
    _hostController = TextEditingController(text: settings.chapterEmulatorHost);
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
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SectionTitle('Local Audiobooks Library'),
          Card(
            child: Column(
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
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => library.resetToDefaultFolder(),
                          icon: const Icon(Icons.restore_rounded),
                          label: const Text('Reset Default'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: library.isScanning
                              ? null
                              : () => library.scanLibrary(
                                  requestPermission: true,
                                ),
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
          ),
          const SizedBox(height: 20),
          _SectionTitle('Appearance'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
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
          ),
          const SizedBox(height: 20),
          _SectionTitle('Playback Controls'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.replay_10_rounded),
                  title: const Text('Skip Backward'),
                  trailing: DropdownButton<int>(
                    value: settings.skipBackSeconds,
                    underline: const SizedBox.shrink(),
                    items: const [10, 15, 30]
                        .map(
                          (s) =>
                              DropdownMenuItem(value: s, child: Text('${s}s')),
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
                          (s) =>
                              DropdownMenuItem(value: s, child: Text('${s}s')),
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
              ],
            ),
          ),
          const SizedBox(height: 20),
          _SectionTitle('Chapter App Integration (Firestore)'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Pull book descriptions, series info, genres, ratings, and cover art from your Chapter app Firestore library.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<ChapterConnectionMode>(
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
                  if (settings.chapterMode ==
                      ChapterConnectionMode.devEmulator) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _hostController,
                      decoration: const InputDecoration(
                        labelText: 'Firebase Emulator Host',
                        helperText: 'Use 10.0.2.2 for Android Emulator, or your Mac LAN IP on a physical phone',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onSubmitted: (value) => library.updateSettings(
                        settings.copyWith(chapterEmulatorHost: value.trim()),
                      ),
                    ),
                    const SizedBox(height: 8),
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
                  if (settings.chapterMode !=
                      ChapterConnectionMode.disabled) ...[
                    const SizedBox(height: 10),
                    if (library.chapterSession != null ||
                        settings.chapterUserId != null) ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.verified_user_outlined),
                        title: Text(
                          library.chapterSession?.email ??
                              settings.chapterUserEmail ??
                              'Signed in',
                        ),
                        subtitle: Text(
                          '${library.chapterBooks.length} Chapter books • ${library.matchedChapterCount} matched',
                        ),
                        trailing: TextButton(
                          onPressed: library.signOutChapter,
                          child: const Text('Sign out'),
                        ),
                      ),
                      const SizedBox(height: 6),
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
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () =>
                                  _showChapterBooksPreview(context, library),
                              child: const Text('Browse'),
                            ),
                          ],
                        ],
                      ),
                    ] else ...[
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: library.isSyncingChapter
                              ? null
                              : () async {
                                  await library.updateSettings(
                                    settings.copyWith(
                                      chapterEmulatorHost: _hostController.text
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
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SelectableText(
                        library.chapterError!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                  if (library.chapterWarning != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SelectableText(
                        library.chapterWarning!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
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
                padding: const EdgeInsets.all(16),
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

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
