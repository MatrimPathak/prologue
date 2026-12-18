import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:provider/provider.dart';

import 'models/app_settings.dart';
import 'screens/main_shell.dart';
import 'services/audio_player_service.dart';
import 'services/chapter_sync_service.dart';
import 'services/library_scanner_service.dart';
import 'services/metadata_service.dart';
import 'services/storage_service.dart';
import 'state/library_controller.dart';
import 'state/player_controller.dart';
import 'theme/chapter_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  for (final (name, file) in const [
    ('Newsreader', 'OFL-Newsreader'),
    ('Plus Jakarta Sans', 'OFL-PlusJakartaSans'),
  ]) {
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString('assets/fonts/$file.txt'));
    });
  }

  AudiobookAudioHandler? audioHandler;
  try {
    audioHandler = await AudioService.init(
      builder: () => AudiobookAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.chapterreads.prologue.channel.audio',
        androidNotificationChannelName: 'Prologue Playback',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
        fastForwardInterval: Duration(seconds: 30),
        rewindInterval: Duration(seconds: 15),
      ),
    );
  } catch (_) {
    // Allow running cleanly in headless/test environments without platform channels.
  }

  final storage = LocalStorageService();
  final scanner = LibraryScannerService(
    metadataExtractor: AudiobookMetadataService(),
  );
  final chapterSync = ChapterSyncService();
  final engine = JustAudioPlayerEngine(handler: audioHandler);

  runApp(
    PrologueApp(
      storage: storage,
      scanner: scanner,
      chapterSync: chapterSync,
      engine: engine,
    ),
  );
}

class PrologueApp extends StatefulWidget {
  const PrologueApp({
    super.key,
    required this.storage,
    required this.scanner,
    required this.chapterSync,
    required this.engine,
    this.autoScanOnInit = true,
    this.initialTab = 0,
  });

  final LocalStorageService storage;
  final LibraryScannerService scanner;
  final ChapterSyncService chapterSync;
  final AudiobookPlayerEngine engine;
  final bool autoScanOnInit;
  final int initialTab;

  @override
  State<PrologueApp> createState() => _PrologueAppState();
}

class _PrologueAppState extends State<PrologueApp> {
  late final LibraryController _libraryController;
  late final PlayerController _playerController;

  @override
  void initState() {
    super.initState();
    _libraryController = LibraryController(
      storage: widget.storage,
      scanner: widget.scanner,
      chapterSync: widget.chapterSync,
    );
    _playerController = PlayerController(
      engine: widget.engine,
      library: _libraryController,
    );
    unawaited(_libraryController.init(autoScan: widget.autoScanOnInit));
  }

  @override
  void dispose() {
    _playerController.dispose();
    _libraryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _libraryController),
        ChangeNotifierProvider.value(value: _playerController),
      ],
      child: Selector<LibraryController, ThemePreference>(
        selector: (_, library) => library.settings.themePreference,
        builder: (_, themePreference, _) => MaterialApp(
          title: 'Prologue',
          debugShowCheckedModeBanner: false,
          themeMode: switch (themePreference) {
            ThemePreference.light => ThemeMode.light,
            ThemePreference.dark => ThemeMode.dark,
            ThemePreference.system => ThemeMode.system,
          },
          theme: ChapterTheme.light(),
          darkTheme: ChapterTheme.dark(),
          home: MainShell(initialTab: widget.initialTab),
        ),
      ),
    );
  }
}
