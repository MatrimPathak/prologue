import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/prologue_bridge_service.dart';
import '../state/library_controller.dart';
import '../state/player_controller.dart';
import '../utils/scroll_to_top.dart';
import '../widgets/chapter_components.dart';
import '../widgets/mini_player_bar.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'player_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

/// Top-level Chapter-style navigation shell with Home, Library, and Settings
/// tabs above [MiniPlayerBar], plus deep-link handling from Chapter.
class MainShell extends StatefulWidget {
  const MainShell({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  late int _selectedIndex = widget.initialTab.clamp(0, 2);
  StreamSubscription<PrologueDeepLink>? _linkSub;
  PrologueDeepLink? _pendingDeepLink;
  bool _checkedInitialLink = false;
  final _pages = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final bridge = context.read<LibraryController>().bridge;
      _linkSub = bridge.deepLinks.listen(_handleDeepLink);
      if (!_checkedInitialLink) {
        _checkedInitialLink = true;
        unawaited(
          bridge.getInitialDeepLink().then((link) {
            if (link != null && mounted) _handleDeepLink(link);
          }),
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _linkSub?.cancel();
    super.dispose();
  }

  /// Back in the app: fetch from Chapter, so progress and books logged
  /// there meanwhile show here.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(context.read<LibraryController>().syncOnResume());
    } else if (state == AppLifecycleState.paused) {
      // Maybe on the way to Chapter: it shows what is playing, and where.
      unawaited(context.read<PlayerController>().sendPlace());
    }
  }

  void _handleDeepLink(PrologueDeepLink link) {
    final library = context.read<LibraryController>();
    if (!library.initialized) {
      _pendingDeepLink = link;
      return;
    }
    _pendingDeepLink = null;
    final book = library.findForBridge(
      bookId: link.bookId,
      workId: link.workId,
      title: link.title,
    );
    if (book == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Audiobook not found in your local Prologue library.'),
        ),
      );
      return;
    }
    final player = context.read<PlayerController>();
    unawaited(() async {
      await player.openBook(book, autoPlay: false);
      if (link.position != null) {
        await player.seekTo(link.position!);
      }
      if (link.autoPlay) {
        await player.openBook(book, autoPlay: true);
      }
      if (!mounted) return;
      await PlayerScreen.open(context);
    }());
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    if (_pendingDeepLink != null && library.initialized) {
      final link = _pendingDeepLink!;
      _pendingDeepLink = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleDeepLink(link);
      });
    }

    final resumeBook = library.mostRecentInProgress;

    return PopScope(
      canPop: _selectedIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectedIndex != 0) {
          setState(() => _selectedIndex = 0);
        }
      },
      child: Scaffold(
        body: IndexedStack(
          key: _pages,
          index: _selectedIndex,
          children: [
            HomeScreen(
              onOpenSearch: () => SearchScreen.open(context),
              onOpenSettings: () => setState(() => _selectedIndex = 2),
            ),
            LibraryScreen(
              onOpenSearch: () => SearchScreen.open(context),
              onOpenSettings: () => setState(() => _selectedIndex = 2),
            ),
            const SettingsScreen(embedded: true),
          ],
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MiniPlayerBar(resumeBook: resumeBook),
            ChapterNavBar(
              selectedIndex: _selectedIndex,
              onSelected: (index) {
                if (index != _selectedIndex) {
                  setState(() => _selectedIndex = index);
                } else if (_pages.currentContext case final pages?) {
                  scrollPageToTop(pages);
                }
              },
              items: const [
                ChapterNavItem(
                  label: 'Home',
                  icon: Icons.home_outlined,
                  selectedIcon: Icons.home_rounded,
                ),
                ChapterNavItem(
                  label: 'Library',
                  icon: Icons.auto_stories_outlined,
                  selectedIcon: Icons.auto_stories_rounded,
                ),
                ChapterNavItem(
                  label: 'Settings',
                  icon: Icons.settings_outlined,
                  selectedIcon: Icons.settings_rounded,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
