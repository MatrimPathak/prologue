import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_settings.dart';
import '../state/library_controller.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../widgets/chapter_components.dart';
import '../widgets/pull_to_refresh.dart';
import 'goals_screen.dart';
import 'insights_screen.dart';

/// Shown in About; a test keeps it the same as pubspec.yaml's.
const prologueVersion = '1.0.0';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    final library = context.read<LibraryController>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        library.refreshChapterAppAvailability();
      }
    });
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
    final hasChapterSession = library.chapterSession != null;
    final name =
        library.chapterSession?.displayName ?? settings.chapterUserName;
    final photoUrl =
        library.chapterSession?.photoUrl ?? settings.chapterPhotoUrl;
    final initial = [
      name,
      email,
      'P',
    ].nonNulls.map((s) => s.trim()).firstWhere((s) => s.isNotEmpty);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: PullToRefresh(
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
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
                    key: const Key('settings-avatar'),
                    radius: 52,
                    backgroundColor: colors.accentSoft,
                    foregroundImage: photoUrl == null
                        ? null
                        : NetworkImage(photoUrl),
                    // Offline: the initial shows instead.
                    onForegroundImageError: photoUrl == null ? null : (_, _) {},
                    child: Text(
                      initial.characters.first.toUpperCase(),
                      style: textTheme.headlineMedium?.copyWith(
                        color: colors.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: ChapterSpacing.md),
                  Text(
                    (name?.trim().isNotEmpty ?? false)
                        ? name!.trim()
                        : 'Your audiobooks',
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
                        : 'Not signed in to Chapter',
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
            const SizedBox(height: ChapterSpacing.xl),
            const _SectionHeader('LISTENING'),
            _SettingsGroup(
              children: [
                ListTile(
                  key: const Key('open-goals'),
                  leading: const Icon(Icons.flag_outlined),
                  title: const Text('Goals'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => GoalsScreen.open(context),
                ),
                ListTile(
                  key: const Key('open-insights'),
                  leading: const Icon(Icons.insights_outlined),
                  title: const Text('Insights'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => InsightsScreen.open(context),
                ),
              ],
            ),
            const SizedBox(height: ChapterSpacing.xl),
            const _SectionHeader('APPEARANCE'),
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
            const _SectionHeader('CHAPTER ACCOUNT'),
            _SettingsGroup(
              children: [
                Padding(
                  padding: const EdgeInsets.all(ChapterSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sign in with your Chapter account to get your audiobooks and keep your listening progress in Chapter.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.inkMuted,
                        ),
                      ),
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
                        ),
                        const SizedBox(height: ChapterSpacing.sm),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: library.isSyncingChapter
                                ? null
                                : () async {
                                    await library.syncLibrary();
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
                            key: const Key('settings-chapter-google'),
                            onPressed: library.isSyncingChapter
                                ? null
                                : library.signInChapterGoogle,
                            icon: const Icon(Icons.login_rounded),
                            label: const Text('Sign in with Google'),
                          ),
                        ),
                      ],
                      if (library.chapterError != null) ...[
                        const SizedBox(height: ChapterSpacing.md),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(ChapterSpacing.md),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(
                              ChapterRadius.md,
                            ),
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
                            borderRadius: BorderRadius.circular(
                              ChapterRadius.md,
                            ),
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
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.speed_rounded),
                  title: const Text('Default Speed'),
                  trailing: DropdownButton<double>(
                    value: settings.defaultPlaybackSpeed,
                    underline: const SizedBox.shrink(),
                    items: const [0.75, 1.0, 1.15, 1.25, 1.5, 1.75, 2.0]
                        .map(
                          (s) =>
                              DropdownMenuItem(value: s, child: Text('${s}x')),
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
            const SizedBox(height: ChapterSpacing.xl),
            const _SectionHeader('PRIVACY'),
            _SettingsGroup(
              children: [
                SwitchListTile(
                  key: const Key('settings-analytics'),
                  title: const Text('Share anonymous usage statistics'),
                  subtitle: const Text(
                    'Coarse, anonymous events only. Never book titles or searches.',
                  ),
                  value: settings.analyticsConsent,
                  onChanged: (v) => library.updateSettings(
                    settings.copyWith(analyticsConsent: v),
                  ),
                ),
                SwitchListTile(
                  key: const Key('settings-crash'),
                  title: const Text('Send crash reports'),
                  subtitle: const Text(
                    'Helps fix problems. Contains nothing about your books.',
                  ),
                  value: settings.crashConsent,
                  onChanged: (v) => library.updateSettings(
                    settings.copyWith(crashConsent: v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: ChapterSpacing.xl),
            const _SectionHeader('ACCOUNT'),
            _SettingsGroup(
              children: [
                if (hasChapterSession) ...[
                  ListTile(
                    key: const Key('settings-sign-out'),
                    leading: const Icon(Icons.logout_rounded),
                    title: const Text('Sign out'),
                    onTap: () => _signOut(library),
                  ),
                  ListTile(
                    key: const Key('settings-delete-account'),
                    leading: const Icon(Icons.delete_forever_outlined),
                    title: const Text('Delete account'),
                    onTap: () => _deleteAccount(library),
                  ),
                ],
                ListTile(
                  key: const Key('settings-about'),
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('About Prologue'),
                  onTap: () => showAboutDialog(
                    context: context,
                    applicationName: 'Prologue',
                    applicationVersion: prologueVersion,
                    children: const [
                      Text('The audiobook player that goes with Chapter.'),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _signOut(LibraryController library) async {
    final waiting = library.pendingChapterSessions;
    if (waiting > 0) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Sign out now?'),
          content: Text(
            waiting == 1
                ? "1 listening session hasn't reached Chapter yet. It's sent when you sign in again."
                : "$waiting listening sessions haven't reached Chapter yet. They're sent when you sign in again.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: const Text('Sign out'),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    await library.signOutChapter();
  }

  /// The account is Chapter's, so only Chapter deletes it.
  Future<void> _deleteAccount(LibraryController library) => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Delete your account in Chapter'),
      content: const Text(
        'Prologue uses your Chapter account, so deleting it happens there: open Profile, then Delete account. The audiobooks on this phone stay.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: const Text('Cancel'),
        ),
        if (library.hasChapterApp)
          FilledButton(
            onPressed: () {
              Navigator.of(dialog).pop();
              library.openChapter();
            },
            child: const Text('Open Chapter'),
          ),
      ],
    ),
  );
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
