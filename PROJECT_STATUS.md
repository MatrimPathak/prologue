# Prologue — Project Status

_Last updated: 2026-12-15 (Phases P31–P38 COMPLETED, 33/33 tests passing, Chronicle Sprint 4 & backlog completed)_

This is the central development tracker for **Prologue**, adhering to the `chapter-phase-guard` lifecycle rules adapted to this repository. All files remain uncommitted/unstaged until explicitly approved by the user.

---

## A. Product overview

- **Vision:** A calm, offline-first local audiobook player for Android phones that scans the device's `Audiobooks` folder (where every track is its own standalone audiobook), extracts book details and embedded artwork directly from file metadata, and optionally enriches books by linking to the companion **Chapter** app's Firestore database.
- **Core functionality:**
  - Local `Audiobooks` folder scanner (auto-resolves `/storage/emulated/0/Audiobooks` and `/storage/emulated/0/audiobooks`, top-level by default with an "Include subfolders" toggle and custom folder picker)
  - Embedded metadata extraction (`MP3`, `M4B`, `M4A`, `AAC`, `FLAC`, `OGG`, `OPUS`, `WAV`) for title, author, narrator, album/series, year, genre, description, chapters, and cover art
  - Persistent audiobook playback (`just_audio`, `just_audio_background`, `audio_session`) with saved positions, variable speed (`0.5x`–`2.5x`), skip forward/back, sleep timer (minutes or end of book), timestamped bookmarks, and lock-screen media controls
  - Companion **Chapter** Firestore bridge (`demo-chapter` emulator & `chapter-reads-prod`) with fuzzy title/author matching and manual linking
- **Technology stack:** Flutter 3.47.9 / Dart 3.13.7, Material 3, `provider`, `just_audio`, `just_audio_background`, `audio_session`, `audio_metadata_reader`, `file_picker`, `permission_handler`, `firebase_core`, `firebase_auth`, `cloud_firestore`, `google_sign_in`, serialized atomic JSON local persistence.
- **Architecture:** Models (`lib/models/`) -> Services (`lib/services/`) -> ChangeNotifier state controllers (`lib/state/`) -> Material 3 UI (`lib/screens/`, `lib/widgets/`).

---

## B. Development roadmap

| Phase | Name | Status | Scope & Acceptance Criteria |
|---|---|---|---|
| P1 | Project Foundation & Platform Permissions | **COMPLETED** | Flutter project created in `/Users/metro/Developement/audiobook_player`; Android storage/media/foreground-service permissions, `compileSdk = 37`, `minSdk >= 23`, & iOS background audio configured. |
| P2 | Metadata Extraction & Local Library Scanner | **COMPLETED** | Pure-Dart ID3/MP4/FLAC/OGG/WAV extraction, cover caching, filename fallback, Android `/storage/emulated/0/Audiobooks` resolution, top-level + optional subfolder scanning. |
| P3 | Audio Playback, Persistence & Controls | **COMPLETED** | `just_audio` + `just_audio_background` + `audio_session` speech focus, serialized atomic JSON persistence, speed `0.5x`–`2.5x`, skip back/forward, sleep timer, chapters, bookmarks. |
| P4 | Chapter Firestore Integration | **COMPLETED WITH WARNINGS** | Connects to Chapter's `demo-chapter` emulator or `chapter-reads-prod`, reads `users/{uid}/library`, `userEditions`, and `catalog_works`, fuzzy-matches + manual linking. Live prod Google Sign-In requires registering `com.audiobook.player.audiobook_player` SHA-1 in Firebase Console; Emulator mode works directly against running Chapter emulators. |
| P5 | Library, Player & Settings UI + Verification + Device Install | **COMPLETED** | Material 3 Library, Player, Book Info, Settings UI implemented; `dart format`, `flutter analyze`, 8/8 unit/widget tests passing; debug APK built and installed onto Samsung `SM_S911B` (`RZCWA2CRTSN`). |
| P6 | Audiobook/Audible Cover Priority & Proper Cover Aspect Ratios | **COMPLETED WITH WARNINGS** | Implemented `hasAudiobookCover` tracking, preserved embedded track audiobook covers when Chapter only has a print cover fallback, updated `BookCover` & all screens to use proper cover aspect ratios (`1:1` square for audiobook/local artwork, `2:3` portrait for print fallback covers, adapting to decoded image dimensions), and surfaced `chapter_works` Firestore `PERMISSION_DENIED` warnings in Settings. Warning: `chapter-reads-prod` Firestore rules still block direct client reads on `chapter_works` (and catalog Cloud Functions enforce App Check), so `chapter_works.editions[]` cannot be fetched until authorized in the Chapter project. |
| P7 | Cover-Themed Now Playing Screen & Focused Layout | **COMPLETED** | Updated `PlayerScreen` with proper cover artwork & aspect ratio, replaced `'Now Playing'` AppBar title with book title & author subtitle, moved Bookmarks, Book Info, and Full book / By chapter toggle into a top-right 3-dot overflow menu, displayed whole-book remaining time & percentage above the cover (`Xhrs Ymins left \| Z% completed`), showed clean `Chapter N` below the cover, and ported Chapter's `CoverThemed` + `ChapterColors.fromScheme` (`DynamicSchemeVariant.fidelity`) cover color extraction. |
| P8 | Minimalist Now Playing Overflow Menu | **COMPLETED** | Removed the bottom utility chips `Wrap` and `_ControlChip` widget from `PlayerScreen`, moving `Chapters (N)`, `Bookmarks (N)`, `Speed (...)`, `Sleep timer (...)`, `Auto-next ch. / Stop at ch. end`, `Full book / By chapter`, `Mark Done / Completed`, and `Book info` into the top-right 3-dot overflow menu. |
| P9 | Expanded Cover Artwork Area on Now Playing | **COMPLETED** | Expanded `PlayerScreen`'s cover section with `Expanded` + `LayoutBuilder` on standard portrait viewports so `BookCover` fills all available space at its proper `1:1` / `2:3` aspect ratio, kept a scrollable fallback for compact heights (`< 420dp`), and prevented overflow in the scrubber time row (`Flexible`). |
| P10 | Clean Scrubber Row & Larger Chapter Label | **COMPLETED** | Removed the middle `Book X / Y` timestamp from the `PlayerScreen` scrubber row and enlarged the `Chapter N` heading below the cover to `headlineSmall`. |
| P11 | Notification Controls Order, Clean Chapter Title & Larger Cover Label | **COMPLETED** | Removed `Ch X/Y •` prefix from `AudiobookAudioHandler` notification chapter titles, replaced `skipToPrevious`/`skipToNext` system actions with custom `previous_chapter`/`next_chapter` actions ordered with Rewind/Forward around Play/Pause (`[Previous chapter, Rewind, Play/Pause, Forward, Next chapter]`), and enlarged the `time left \| % completed` label (`15sp`) positioned `8px` directly above the cover in `PlayerScreen`. |
| P12 | Larger Chapter Number Typography | **COMPLETED** | Increased `Chapter N` below the cover on `PlayerScreen` from `headlineSmall` (`18sp`) to `displaySmall` (`32sp`, bold serif). |
| P13 | Cover-Themed Homepage Mini-Player & Continue Listening Card | **COMPLETED** | Wrapped `MiniPlayerBar` and `_ContinueListeningCard` in Chapter's `CoverThemed(tinted: true)` so both homepage widgets extract and apply their book cover's colors (`surface` / `surfaceRaised` 14% accent wash, progress bar, Play button, and ink colors). |
| P14 | Sticky Bottom Continue Listening & Progress-Filled Card | **COMPLETED** | Moved Continue Listening into the sticky `bottomNavigationBar` slot via unified `MiniPlayerBar(resumeBook: resumeBook)`, styled both `CONTINUE LISTENING` and `NOW PLAYING` identically as cover-themed floating cards (`CoverThemed(tinted: true)`), and added a left-to-right background progress fill (`FractionallySizedBox`) across the widget. |
| P15 | Topbar Sort Menu, Series Order Sort & Chapter-Themed Info Badge | **COMPLETED** | Moved `PopupMenuButton<LibrarySortOrder>` into `LibraryScreen`'s `AppBar.actions`, added numerical `LibrarySortOrder.series` sorting (`seriesName` + `seriesPosition` with standalone books ordered after series), and restyled the grid `(i)` info button with Chapter's `surfaceRaised`/`ink`/`line` theme tokens. |
| P16 | Fix Playback Auto-Start & Duplicate Player Navigation | **COMPLETED** | Separated `PlayerController.openBook(autoPlay: false)` from `openAndPlay`, updated Continue Listening and Library book card taps to open `PlayerScreen` immediately paused via `PlayerScreen.open` (with `isPlayerOpen` single-route guard), and updated the bottom widget's Play/Pause button to toggle playback in place on Home without navigating away. |
| P17 | App Branding & Adaptive Launcher Icon (Prologue) | **COMPLETED** | Renamed companion app display branding from `Audiobook Player` / `Audiobooks` to **Prologue** (`AndroidManifest.xml`, `Info.plist`, `MaterialApp.title`, `LibraryScreen` AppBar, notification channel label) while keeping `applicationId` unchanged (`com.audiobook.player.audiobook_player`) for Firebase Auth continuity; generated Android adaptive (`foreground`/`background`/`monochrome`), legacy mipmap, and iOS `AppIcon.appiconset` assets from approved Logo Concept B, verified via `aapt2` badging (`label='Prologue'`, `res/mipmap-anydpi-v26/ic_launcher.xml`), tests, and live Samsung install. |
| P18 | Refine Prologue Launcher Icon Padding | **COMPLETED** | Reduced foreground scale to `0.45` (`0.43` monochrome) across Android adaptive mipmaps (`~45%` of `108dp` canvas, matching **Chapter**'s `46.1%–48.8%` icon proportions) and `0.64` for legacy rounded & iOS `AppIcon.appiconset` assets, leaving comfortable forest-green margin around the headphones emblem on Samsung One UI. |
| P19 | Chapter-Style Book Details Screen & Card Play Controls | **COMPLETED** | Replaced grid `(i)` badge and sheet-only opening with **Chapter**-style `BookDetailScreen` (cover-themed page, scroll-aware AppBar, hero cover, serif header, primary Play/Pause button staying on page with sticky `MiniPlayerBar`, About card, Genre chips, Details card, and Chapter Link card). Tapping an audiobook card opens `BookDetailScreen`; bottom-right Play/Pause button on each card (below cover in grid; trailing in list) toggles playback right on Home without navigating. |
| P20 | Persist Library Sort Order | **COMPLETED** | Persisted `LibrarySortOrder` inside `AppSettings` (`toJson` / `fromJson` / `copyWith` with safe `LibrarySortOrder.recent` fallback) and updated `LibraryController.setSortOrder` to store updates via `LocalStorageService.saveSettings`, verified across controller reloads and installed on Samsung `SM_S911B`. |
| P21 | Appearance Mode Toggle (System / Light / Dark) | **COMPLETED** | Added Chapter-aligned `ThemePreference` (`system`, `light`, `dark`) to `AppSettings` (`copyWith`, `toJson`, `fromJson` with `system` fallback), wired reactive `MaterialApp.themeMode` in `lib/main.dart`, and added the `Appearance` `SegmentedButton<ThemePreference>` (`System`, `Light`, `Dark`) in `SettingsScreen`, verified by tests (`26/26`) and installed on Samsung `SM_S911B`. |
| P22 | Full Project Rename to Prologue | **COMPLETED** | Renamed project directory to `/Users/metro/Developement/prologue`, Dart package to `prologue` (`package:prologue/` imports, `PrologueApp`), Android `namespace` & `applicationId` to `com.chapterreads.prologue` + `MainActivity.kt` Kotlin package, iOS/macOS/Linux/Windows/Web runner identifiers, notification channel ID (`com.chapterreads.prologue.channel.audio`), IDE files, and docs; verified `aapt2` badging (`package: name='com.chapterreads.prologue'`, `application: label='Prologue'`), tests (`26/26`), and Samsung install. |
| P23 | Simplify Book Details Progress & Circular Play Control | **COMPLETED** | Removed `Resume`/`Player` buttons from `BookDetailScreen`, placed larger (`15sp`) `% completed · remaining` status label directly above the progress bar, and added a circular `48x48` Play/Pause button (`CircleBorder`) directly to the right of the progress bar (always visible for unstarted, in-progress, and finished tracks); verified by `26/26` tests. |
| P24 | Fix Google Sign-In Internal Error (`com.chapterreads.prologue`) | **COMPLETED WITH WARNINGS** | Registered Android app `Prologue Android` (`1:80245747744:android:cb9cec9fccc89c914d8c45`, `com.chapterreads.prologue`) plus both debug SHA-1/SHA-256 certificates in `chapter-reads-prod`, verified provisioned OAuth clients (`80245747744-cfpnbbs31nufm2lnbhb4f3kv5k7dent6` and `80245747744-cct6ofvnidvotl9s14kom343e5jdc4uo`), updated `_prodOptions().appId` in `lib/services/chapter_sync_service.dart`, verified tests (`26/26`), and installed on Samsung `SM_S911B`. Interactive Google Sign-In on device awaits user tap verification. |
| P25 | Home Screen Grid 3-Dot Menu (Mark Finished / Not Started) | **COMPLETED** | Added `clearLastPlayedAt` to `Audiobook.copyWith`, `markBookFinished` / `markBookNotStarted` helpers in `LibraryController` with live `PlayerController` sync, and a top-right 3-dot `PopupMenuButton` on `_BookGridCard` (`Mark as finished`, `Mark as not started`); verified by `27/27` tests and installed (alongside P23) on Samsung `SM_S911B`. |
| P26 | List View Tile Layout Alignment | **COMPLETED** | Removed the `cloud_done_rounded` icon from `_BookListTile`, extracted shared `_BookStatusMenuButton` (used by both grid and list tiles), placed the 3-dot status menu at the top-right corner and `_CardPlayButton` at the bottom-right corner using `IntrinsicHeight` + `MainAxisAlignment.spaceBetween`; verified by `28/28` tests and installed on Samsung `SM_S911B`. |
| P27 | Remove Waveform Icon from List Tile | **COMPLETED** | Removed the `Icons.graphic_eq_rounded` waveform icon and redundant spacer `Row` from `_BookListTile` in `lib/screens/library_screen.dart`; verified by `28/28` tests and installed on Samsung `SM_S911B`. |
| P28 | Align Book Details Progress Column beside Circular Play Button | **COMPLETED** | Grouped the status label (`% completed · remaining`) and `LinearProgressIndicator` into an `Expanded` `Column` placed inside a `Row` alongside the circular `48x48` Play/Pause button in `BookDetailScreen`; verified by `28/28` tests and installed on Samsung `SM_S911B`. |
| P29 | Align List Tile Series Color with Grid View | **COMPLETED** | Updated `_BookListTile` series text color in `lib/screens/library_screen.dart` from `colors.highlight` (orange/rust) to `theme.colorScheme.primary` (`colors.accent`), matching `_BookGridCard`; verified by `28/28` tests and installed on Samsung `SM_S911B`. |
| P30 | Book Details About & Chapters Tabs | **COMPLETED** | Converted the lower section of `BookDetailScreen` into pinned `About` and `Chapters` tabs (`NestedScrollView` + `TabBar` + `TabBarView`): `About` houses description, genres, Details card, and Chapter Link card; `Chapters` displays embedded chapters with completion/active progress (`No chapters available` empty state when absent) and plays any tapped chapter in place via `PlayerController.playChapter`; verified by `29/29` tests and installed on Samsung `SM_S911B`. |
| P31 | Blurred Cover Backdrop on Bottom Player Bar | **COMPLETED** | Added Chapter's Spotify-style blurred book-cover backdrop (`ImageFilter.blur(sigmaX: 28, sigmaY: 28, tileMode: TileMode.decal)` + `0.72` surface readability wash) behind `MiniPlayerBar` (`NOW PLAYING` and `CONTINUE LISTENING`), supporting network & local cover art; verified (`33/33` tests passing) & installed on Samsung `SM_S911B`. |
| P32 | Bottom Player Forward Button & Chapter Swipe | **COMPLETED** | Updated active `MiniPlayerBar` controls to `[Rewind, Play/Pause, Forward]` (with `44x44` rounded-square Play/Pause button matching Chapter's Spotify bar) and added horizontal drag chapter switching (`swipeChapter`: right-to-left = next chapter, left-to-right = previous chapter, active or idle, no fallback without chapters); verified (`33/33` tests passing) & installed on Samsung `SM_S911B`. |
| P33 | Chapter 3-Dot Status Menu on Book Details | **COMPLETED** | Extracted shared `StatusMenuButton` (`Mark as finished` / `Mark as not started`), added `PlayerController.setChapterStatus`, and wired 3-dot status menus onto each chapter row in `_ChaptersTabBody`; verified (`33/33` tests passing) & installed on Samsung `SM_S911B`. |
| P34 | Spotify-Style Interactive Horizontal Swipe on MiniPlayerBar | **COMPLETED** | Interactive horizontal drag offset, slide/fade motion, and chapter transition animation added to `MiniPlayerBar` (`lib/widgets/mini_player_bar.dart`); verified (`33/33` tests passing) & installed on Samsung `SM_S911B`. |
| P35 | Chapter Duration Formatting on Book Details Chapters Tab | **COMPLETED** | Added `formatChapterDuration` (`lib/utils/duration_format.dart`) and updated `_ChaptersTabBody` trailing labels in `BookDetailScreen` to display each chapter's length instead of start offsets; verified (`33/33` tests passing) & installed on Samsung `SM_S911B`. |
| P36 | "In this series" Tab on Book Details Screen | **COMPLETED** | Added 3rd `In this series` tab (`_SeriesTabBody`) to `BookDetailScreen` merging local audiobooks and synced Chapter books sorted numerically by series position with `Not in Audiobooks` labels and tap navigation; verified (`33/33` tests passing) & installed on Samsung `SM_S911B`. |
| P37 | Explicit Per-Chapter Completion & Chapter-Based Progress | **COMPLETED** | Added `completedChapters`, `isChapterCompleted`, `completedChapterCount`, chapter-count `progress`, and `remainingWith(...)` on `Audiobook`; preserved `completedChapters` during library rescans; updated `LibraryController.updateChapterCompleted` & `PlayerController` so sequential chapter boundaries mark exited chapters complete while skipping chapters leaves intermediate chapters unread, and chapter 3-dot status menus move playback only on the active chapter; verified (`33/33` tests passing) & installed on Samsung `SM_S911B`. |
| P38 | Mark This & Previous Chapters Finished in Chapters Tab Menu | **COMPLETED** | Added `Mark this and previous as finished` to `StatusMenuButton` (shown for chapters after Chapter 1 in `BookDetailScreen`'s `Chapters` tab), extracted `LibraryController.updateChaptersCompleted`, added `PlayerController.markChaptersFinishedUpTo` to mark `0..idx` completed while advancing playback only when the active chapter lies inside `0..idx` (or finishing the book when all chapters are completed); verified (`33/33` tests passing) & installed on Samsung `SM_S911B`. |

---

## C. Feature status

| # | Module | Status | Notes |
|---|---|---|---|
| 1 | Local Audiobooks Folder Scanner | COMPLETED | Auto-resolves `/storage/emulated/0/Audiobooks` / `/storage/emulated/0/audiobooks`, custom folder picker (including SAF `primary:` URI resolution), subfolder toggle. |
| 2 | Track Metadata & Artwork Extractor | COMPLETED | Uses `audio_metadata_reader` (`getImage: true`), caches cover images, cleans filenames when title tag is absent. |
| 3 | Playback Engine & Lock-Screen Controls | COMPLETED | `just_audio` + `just_audio_background` + `audio_session` speech configuration. |
| 4 | Persistent Positions, Speed, Bookmarks & Sleep Timer | COMPLETED | Serialized atomic JSON persistence in app support directory. |
| 5 | Chapter Firestore Bridge | COMPLETED WITH WARNINGS | Schema-aligned with Chapter `firestore.rules` (`users/{uid}/library`, `userEditions`, `catalog_works`). Live prod Google Sign-In requires SHA-1 registration for `com.audiobook.player.audiobook_player` in Firebase Console; Emulator mode works out of the box. |
| 6 | Library, Player & Settings UI | COMPLETED | Search, filters, sort, list/grid, mini-player, full player, chapters/bookmarks/info sheets, Settings. |

---

## D. Technical decisions

1. **Serialized atomic JSON storage:** Uses a serialized write queue with unique `.tmp` suffixes in `LocalStorageService` to prevent concurrent save races during active playback position updates.
2. **Engine abstraction (`AudiobookPlayerEngine`):** Isolates `just_audio` behind an interface so `PlayerController` and UI widgets are deterministic in `flutter test`.
3. **Read-only Chapter Firestore bridge using a named secondary Firebase app:** Supports switching between `Off`, `Chapter Dev Emulator` (`demo-chapter`), and `Chapter Cloud` (`chapter-reads-prod`), and avoids writing fields that would violate Chapter's strict HLC `firestore.rules`.
4. **Chronicle Workspace (`Prologue`):** Tracked in dedicated Chronicle workspace `WKSP-99151404`, project `PRJ-66208782`, assignee `2H34aF8Oikv53VQjv7FH`, release `v1.0.0` (`RLS-46408952`), central docs `DOC-57822745` (`07 — Project Status`) and `DOC-57030566` (`15 — Issues & Bugs Register`), phase report docs `DOC-94570704` (`01`), `DOC-32853819` (`02`), `DOC-77666342` (`03`), `DOC-56559054` (`04`).

---

## E. Development history

- **2026-12-15 (Backlog Closure — Automated P31–P38 Test Suite & Sprint 4 Completion — COMPLETED):**
  - **Built & Updated:**
    - Updated legacy chapter-completion & chapter-duration assertions in `test/widget_test.dart` for P35 & P37 semantics (`17mins left | 33% completed`, `'Completed'` subtitle + trailing `'10m'`).
    - Added unit & widget test coverage across `test/metadata_and_matcher_test.dart` (`formatChapterDuration`), `test/player_and_storage_test.dart` (explicit `completedChapters` on sequential play vs skipped jumps, `setChapterStatus` active vs non-active behavior, `markChaptersFinishedUpTo`, legacy JSON default, and idle `swipeChapter`), and `test/widget_test.dart` (`MiniPlayerBar` forward button & swipe, `BookDetailScreen` chapter 3-dot `Mark this and previous as finished`, `In this series` tab navigation & `Not in Audiobooks` badge).
  - **Files modified:** `test/metadata_and_matcher_test.dart`, `test/player_and_storage_test.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 28 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`33/33` passed with zero warnings).
  - **Chronicle:** Marked `BUG-66108388`, `EPIC-67778405`, and `EPIC-88012433` `DONE`; updated docs `DOC-56559054`, `DOC-57822745`, and `DOC-57030566`; completed Sprint 4 (`SPR-26786622`).
  - **Open items:** None (`0` backlog tickets remain).

- **2026-12-15 (P38 — Mark This & Previous Chapters Finished in Chapters Tab Menu — COMPLETED WITH WARNINGS):**
  - **Built & Updated:**
    - Extended `StatusMenuButton` (`lib/widgets/status_menu_button.dart`) with optional `onMarkThisAndPreviousFinished` and `areThisAndPreviousFinished`, displaying `Mark this and previous as finished` (`Icons.done_all_rounded`).
    - Refactored `LibraryController` (`lib/state/library_controller.dart`) to add shared `updateChaptersCompleted` batch chapter updates (`add`/`remove`) used by both single- and multi-chapter completion actions.
    - Added `PlayerController.markChaptersFinishedUpTo` (`lib/state/player_controller.dart`) so marking chapter `idx` and preceding chapters `0..idx` finished updates `completedChapters` cleanly without moving playback when the active chapter is beyond `idx`, advances past `idx` if the active chapter falls inside `0..idx`, or completes the book if every chapter is now finished.
    - Wired `areThisAndPreviousFinished` and `onMarkThisAndPreviousFinished` in `_ChaptersTabBody` (`lib/screens/book_detail_screen.dart`) for chapters after Chapter 1 (`idx > 0`).
  - **Files modified:** `lib/widgets/status_menu_button.dart`, `lib/state/library_controller.dart`, `lib/state/player_controller.dart`, `lib/screens/book_detail_screen.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 28 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter build apk --debug` (`Built build/app/outputs/flutter-apk/app-debug.apk`), `apksigner` signed with `/private/tmp/.android/debug.keystore`, `adb -s RZCWA2CRTSN install -r` (`Success`), and `am start -n com.chapterreads.prologue/com.ryanheise.audioservice.AudioServiceActivity` on Samsung `SM_S911B`. `flutter test` skipped per explicit user instruction.
  - **Open items:** Execute `flutter test` (including new unit/widget tests for P31–P38) when requested by user (`BUG-66108388` in active Sprint 4 `SPR-26786622`); Chronicle synced (`WKSP-99151404` / `PRJ-66208782`).

- **2026-12-15 (P33–P37 — Chapter 3-Dot Menus, Spotify Swipe, Chapter Durations, Series Tab & Explicit Per-Chapter Completion — COMPLETED WITH WARNINGS):**
  - **Built & Updated:**
    - **P33:** Created shared `StatusMenuButton` (`lib/widgets/status_menu_button.dart`), reused it on Home tiles (`lib/screens/library_screen.dart`), added `PlayerController.setChapterStatus`, and added chapter 3-dot status menus to `_ChaptersTabBody` (`lib/screens/book_detail_screen.dart`).
    - **P34:** Converted `MiniPlayerBar` (`lib/widgets/mini_player_bar.dart`) into a `StatefulWidget` with interactive `_dragOffsetX`, `AnimationController`, `ClipRect` + `Transform.translate` + `Opacity` for Spotify-style horizontal chapter swipe animations.
    - **P35:** Added `formatChapterDuration` (`lib/utils/duration_format.dart`) and updated `BookDetailScreen`'s `Chapters` tab to show actual chapter durations instead of start timestamps.
    - **P36:** Added a 3rd `In this series` tab (`_SeriesTabBody`) to `BookDetailScreen` combining local audiobooks and Chapter-synced series titles sorted numerically by `seriesPosition`.
    - **P37:** Added explicit `completedChapters` tracking in `Audiobook` (`lib/models/audiobook.dart`), preserved it across rescans (`lib/services/library_scanner_service.dart`), added `LibraryController.updateChapterCompleted` (`lib/state/library_controller.dart`), updated `PlayerController` (`lib/state/player_controller.dart`) so jumping chapters (`Ch 20 -> Ch 40`) never marks intermediate chapters complete while sequential boundary transitions & end-of-book completion update `completedChapters`, updated `setChapterStatus` to only touch position for the active chapter, and wired `book.progress`, `book.remainingWith(...)`, `isChapterCompleted`, and `completedChapterCount` across `BookDetailScreen`, `PlayerScreen`, and `MiniPlayerBar`.
  - **Files created/modified:** `lib/widgets/status_menu_button.dart` (new), `lib/screens/library_screen.dart`, `lib/utils/duration_format.dart`, `lib/widgets/mini_player_bar.dart`, `lib/screens/book_detail_screen.dart`, `lib/models/audiobook.dart`, `lib/services/library_scanner_service.dart`, `lib/state/library_controller.dart`, `lib/state/player_controller.dart`, `lib/screens/player_screen.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 28 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter build apk --debug` (`Built build/app/outputs/flutter-apk/app-debug.apk`), `apksigner` signed & verified with `/private/tmp/.android/debug.keystore` (`SHA-1: d9e8bbabd65a42888e6c91dcd0b8a8dce6a89cbf`), `adb -s RZCWA2CRTSN install -r` (`Success`), and launched `com.chapterreads.prologue/com.ryanheise.audioservice.AudioServiceActivity` on Samsung `SM_S911B`. `flutter test` skipped per explicit user instruction.
  - **Open items:** Execute `flutter test` (including new unit/widget tests for P31–P37) when requested by user; Chronicle MCP tools unavailable.

- **2026-12-15 (P31 & P32 — Blurred Cover Backdrop, Forward Button & Chapter Swipe on Bottom Bar — COMPLETED WITH WARNINGS):**
  - **Built & Updated:**
    - Added Chapter's Spotify-style blurred cover backdrop (`ImageFilter.blur(sigmaX: 28, sigmaY: 28, tileMode: TileMode.decal)` + `0.72` surface wash via `_CoverBackdropImage`) behind `MiniPlayerBar` (`lib/widgets/mini_player_bar.dart`), preserving left-to-right progress fill cleanly on top.
    - Updated active `MiniPlayerBar` buttons to `[Rewind, Play/Pause, Forward]` with a `44x44` rounded-square `IconButton.filled` (`ChapterRadius.md`), showing Play/Pause alone when idle on `CONTINUE LISTENING`.
    - Added `PlayerController.swipeChapter(Audiobook, {required bool next})` (`lib/state/player_controller.dart`) and `GestureDetector(onHorizontalDragEnd: ...)` on `MiniPlayerBar`: swiping right-to-left jumps to next chapter and left-to-right jumps to previous chapter on both `NOW PLAYING` and `CONTINUE LISTENING`, with no fallback if chapters are absent.
  - **Files modified:** `lib/widgets/mini_player_bar.dart`, `lib/state/player_controller.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`). `flutter test` skipped per explicit user instruction.
  - **Open items:** Chronicle MCP tools unavailable; automated `flutter test` suite not executed after P31/P32 edits per user request.

- **2026-12-14 (P30 — Book Details About & Chapters Tabs — COMPLETED):**
  - **Built & Updated:**
    - Added `PlayerController.playChapter(Audiobook book, int chapterIndex)` (`lib/state/player_controller.dart`) to load if needed, seek cleanly to the selected chapter's start offset, and start playback without navigating away.
    - Updated `BookDetailScreen` (`lib/screens/book_detail_screen.dart`) to `DefaultTabController(length: 2, child: NestedScrollView(...))` with a pinned `TabBar` (`About` | `Chapters`), `_AboutTabBody` (description card, genres, `Details` card, `Chapter Link` card), and `_ChaptersTabBody` (chapter count + completed counter, completed checkmarks, current chapter elapsed/percent bar, and `No chapters available` empty state).
    - Added widget and controller tests (`test/widget_test.dart`, `test/player_and_storage_test.dart`) covering tab switching, in-place chapter playback, empty chapters fallback, and `playChapter`.
  - **Files modified:** `lib/state/player_controller.dart`, `lib/screens/book_detail_screen.dart`, `test/widget_test.dart`, `test/player_and_storage_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`29/29` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P29 — Align List Tile Series Color with Grid View — COMPLETED):**
  - **Built & Fixed:**
    - Changed `_BookListTile` series text color in `lib/screens/library_screen.dart` from `colors.highlight` to `theme.colorScheme.primary` so it matches `_BookGridCard` (`colors.accent`) in both light and dark modes.
    - Verified in `test/widget_test.dart` that `'Throne of Glass #5'` in list view renders with `Theme.of(...).colorScheme.primary`.
  - **Files modified:** `lib/screens/library_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`28/28` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P28 — Align Book Details Progress Column beside Circular Play Button — COMPLETED):**
  - **Built & Updated:**
    - Placed the `15sp` status label and `7px` `LinearProgressIndicator` inside an `Expanded` `Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min)` inside a `Row(crossAxisAlignment: CrossAxisAlignment.center)` paired with the circular `48x48` Play/Pause button (`lib/screens/book_detail_screen.dart`).
    - Added assertion in `test/widget_test.dart` verifying `detailPlayFinder` sits to the right of both `detailStatusFinder` and `detailProgressFinder`.
  - **Files modified:** `lib/screens/book_detail_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`28/28` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P27 — Remove Waveform Icon from List Tile — COMPLETED):**
  - **Built & Fixed:**
    - Removed `Icons.graphic_eq_rounded` and simplified the duration/extension status row inside `_BookListTile` (`lib/screens/library_screen.dart`).
    - Extended the list tile widget test in `test/widget_test.dart` to verify `Icons.graphic_eq_rounded` is absent even when `isPlaying == true`.
  - **Files modified:** `lib/screens/library_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`28/28` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P26 — List View Tile Layout Alignment — COMPLETED):**
  - **Built & Updated:**
    - Removed `Icons.cloud_done_rounded` next to the book title in `_BookListTile` (`lib/screens/library_screen.dart`).
    - Extracted shared `_BookStatusMenuButton` widget from `_BookGridCard` and wired it at the top-right corner of `_BookListTile` (`IntrinsicHeight` + `MainAxisAlignment.spaceBetween`), moving `_CardPlayButton` directly to the bottom-right corner.
  - **Files modified:** `lib/screens/library_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`28/28` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P25 — Home Screen Grid 3-Dot Menu (Mark Finished / Not Started) — COMPLETED):**
  - **Built & Wired:**
    - Added `bool clearLastPlayedAt = false` to `Audiobook.copyWith` (`lib/models/audiobook.dart`) so resetting a book clears `lastPlayedAt` cleanly.
    - Added `markBookFinished(String bookId)` and `markBookNotStarted(String bookId)` in `LibraryController` (`lib/state/library_controller.dart`), plus `markBookFinished(Audiobook)` and `markBookNotStarted(Audiobook)` in `PlayerController` (`lib/state/player_controller.dart`) to pause playback, seek to zero, and refresh notification state when changing status on an active book.
    - Added a top-right circular 3-dot `PopupMenuButton<_BookTileMenuAction>` (`ValueKey('book-card-menu-${book.id}')`) to `_BookGridCard` (`lib/screens/library_screen.dart`) offering `Mark as finished` and `Mark as not started`.
  - **Files modified:** `lib/models/audiobook.dart`, `lib/state/library_controller.dart`, `lib/state/player_controller.dart`, `lib/screens/library_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`27/27` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P23 — Simplify Book Details Progress & Circular Play Control — COMPLETED):**
  - **Built & Updated:**
    - Removed `Resume` and `Player` buttons (`_openPlayer`, `playLabel`) from `lib/screens/book_detail_screen.dart`.
    - Replaced the conditional progress bar with an always-visible `15sp` (`FontWeight.w500`) status label (`Finished` or `% completed · remaining left`) directly above a `7px`-tall rounded `LinearProgressIndicator` and a circular `48x48` Play/Pause button (`CircleBorder`, `colors.accent`) aligned directly to the right of the progress bar.
  - **Files modified:** `lib/screens/book_detail_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`26/26` passed).
  - **Open items:** Chronicle MCP tools are not connected. APK build + device install deferred into P25 bundle immediately following.

- **2026-12-14 (P24 — Fix Google Sign-In Internal Error (`com.chapterreads.prologue`) — COMPLETED WITH WARNINGS):**
  - **Root Cause & Fix:**
    - After renaming Android `applicationId` to `com.chapterreads.prologue` in P22, `chapter-reads-prod` only had Android OAuth clients for `com.audiobook.player.audiobook_player` (`1:80245747744:android:7fcfaedcd86d1ea44d8c45`), causing Google Sign-In / FirebaseAuth to throw an internal error.
    - Created Android app `Prologue Android` (`1:80245747744:android:cb9cec9fccc89c914d8c45`) for `com.chapterreads.prologue` in `chapter-reads-prod`, registered debug SHA-1 & SHA-256 hashes from `/private/tmp/.android/debug.keystore` (`d9e8...cbf`, `c0a6...b16`) and `/Users/metro/.android/debug.keystore` (`61f7...516`, `ee56...910`), verified OAuth client provisioning via `firebase apps:sdkconfig`, and updated `_prodOptions().appId` in `lib/services/chapter_sync_service.dart`.
  - **Files modified:** `lib/services/chapter_sync_service.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `firebase apps:sdkconfig android 1:80245747744:android:cb9cec9fccc89c914d8c45`, `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`26/26` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected. User to verify interactive Google Sign-In tap on phone before proceeding to P23 (Book Details progress bar + circular play button).

- **2026-12-14 (P22 — Full Project Rename to Prologue — COMPLETED):**
  - **Built & Renamed:**
    - Moved project directory from `/Users/metro/Developement/audiobook_player` to `/Users/metro/Developement/prologue`.
    - Renamed Dart package in `pubspec.yaml` to `prologue` (`PrologueApp` in `lib/main.dart`, notification channel `com.chapterreads.prologue.channel.audio`, and all `package:prologue/` imports across `test/*.dart`).
    - Updated Android `namespace` & `applicationId` to `com.chapterreads.prologue` (`android/app/build.gradle.kts`) and moved `MainActivity.kt` to `android/app/src/main/kotlin/com/chapterreads/prologue/MainActivity.kt`.
    - Updated iOS (`com.chapterreads.prologue`), macOS (`prologue.app`, `com.chapterreads.prologue`), Linux (`prologue`, `com.chapterreads.prologue`, `"Prologue"`), Windows (`prologue`, `prologue.exe`, `com.chapterreads`, `"Prologue"`), Web (`index.html`, `manifest.json`), IDE (`prologue.iml`, `android/prologue_android.iml`, `.idea/modules.xml`), and `README.md`.
  - **Files created/moved:** Moved project dir to `/Users/metro/Developement/prologue`, moved `MainActivity.kt`, renamed `.iml` files.
  - **Files modified:** `pubspec.yaml`, `lib/main.dart`, `README.md`, `PROJECT_STATUS.md`, `android/app/build.gradle.kts`, `ios/Runner.xcodeproj/project.pbxproj`, `macos/Runner/Configs/AppInfo.xcconfig`, `macos/Runner.xcodeproj/project.pbxproj`, `macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme`, `linux/CMakeLists.txt`, `linux/runner/my_application.cc`, `windows/CMakeLists.txt`, `windows/runner/Runner.rc`, `windows/runner/main.cpp`, `web/index.html`, `web/manifest.json`, `.idea/modules.xml`, `test/metadata_and_matcher_test.dart`, `test/player_and_storage_test.dart`, `test/widget_test.dart`.
  - **Verification:** `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`26/26` passed), `flutter build apk --debug`, `aapt2 dump badging` (`package: name='com.chapterreads.prologue'`, `application: label='Prologue'`), `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment. Registering `com.chapterreads.prologue` + debug SHA-1 (`D9:E8:BB:AB:D6:5A:42:88:8E:6C:91:DC:D0:B8:A8:DC:E6:A8:9C:BF`) in `chapter-reads-prod` Firebase Console is required for live Cloud Google Sign-In; the previous `com.audiobook.player.audiobook_player` app may still be installed alongside the new one on Samsung until uninstalled by the user.

- **2026-12-14 (P21 — Appearance Mode Toggle (System / Light / Dark) — COMPLETED):**
  - **Built & Wired:**
    - Added `ThemePreference` enum (`system`, `light`, `dark`) and `themePreference` field (`ThemePreference.system` default) to `AppSettings` (`lib/models/app_settings.dart`) with persistence in `toJson`/`fromJson`.
    - Wired `Selector<LibraryController, ThemePreference>` around `MaterialApp` in `lib/main.dart` so `themeMode` updates dynamically between `ThemeMode.system`, `ThemeMode.light`, and `ThemeMode.dark`.
    - Added Chapter's `Appearance` section (`SegmentedButton<ThemePreference>` with `showSelectedIcon: false` and `System` / `Light` / `Dark` segments) to `lib/screens/settings_screen.dart`.
  - **Files modified:** `lib/models/app_settings.dart`, `lib/main.dart`, `lib/screens/settings_screen.dart`, `test/widget_test.dart`, `test/player_and_storage_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`26/26` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment (cannot update Chronicle per `chapter-phase-guard` §3A).

- **2026-12-14 (P20 — Persist Library Sort Order — COMPLETED):**
  - **Built & Fixed:**
    - Added `LibrarySortOrder sortOrder` (`LibrarySortOrder.recent` default) to `AppSettings` (`lib/models/app_settings.dart`) with `copyWith`, `toJson`, and `fromJson` safe enum decoding.
    - Updated `LibraryController` (`lib/state/library_controller.dart`) so `sortOrder` reads from `_settings.sortOrder` and `setSortOrder` notifies listeners immediately and persists via `_storage.saveSettings(_settings)`.
    - Updated `test/player_and_storage_test.dart` to verify `LibrarySortOrder.series` survives creating and initializing a new `LibraryController` instance backed by the same `LocalStorageService`.
  - **Files modified:** `lib/models/app_settings.dart`, `lib/state/library_controller.dart`, `test/player_and_storage_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`25/25` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment (cannot update Chronicle per `chapter-phase-guard` §3A).

- **2026-12-14 (P19 — Chapter-Style Book Details Screen & Card Play Controls — COMPLETED):**
  - **Built & Updated:**
    - Created `lib/screens/book_detail_screen.dart` (`BookDetailScreen`) modeled after **Chapter**'s `BookDetailScreen`: `CoverThemed` cover-derived palette, scroll-aware `AppBar` revealing title on scroll, centered `BookCover`, serif `displayMedium` title + subtitle + author + narrator + series + length/year summary, in-place Play/Pause/Resume CTA (`book-detail-play-button`) + `Player` shortcut (`book-detail-open-player-button`), progress bar, expandable `About` card, genre `Chip`s, `Details` fact card, `Chapter Link` card (reusing `openChapterPickerDialog`), and sticky bottom `MiniPlayerBar`.
    - Updated `lib/screens/library_screen.dart`: removed the top-right `(i)` icon button from `_BookGridCard`, wired card taps to open `BookDetailScreen`, and added `_CardPlayButton` (`ValueKey('book-card-play-${book.id}')`) in the bottom-right corner below the cover (and trailing in `_BookListTile`) to toggle play/pause directly on Home without navigating.
    - Updated `lib/screens/player_screen.dart`: wired the 3-dot `Book info` action to open `BookDetailScreen(openedFromPlayer: true)`.
  - **Files created:** `lib/screens/book_detail_screen.dart`.
  - **Files modified:** `lib/screens/library_screen.dart`, `lib/screens/player_screen.dart`, `lib/widgets/book_info_sheet.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 27 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`25/25` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment (cannot update Chronicle per `chapter-phase-guard` §3A).

- **2026-12-14 (P18 — Refine Prologue Launcher Icon Padding — COMPLETED):**
  - **Built & Adjusted:** Measured **Chapter**'s adaptive foreground icon (`W=48.8%`, `H=46.1%` of `432x432`), then reduced **Prologue**'s foreground scale in `generate_prologue_icons.swift` from `0.60` down to `0.45` (`0.43` monochrome) inside Android adaptive canvases and `0.64` for legacy rounded Android + iOS icons + `assets/images/prologue_logo.png`.
  - **Files modified:** `android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher_{foreground,monochrome}.png`, `android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png`, `ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png`, `assets/images/prologue_logo.png`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 26 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`24/24` passed), `flutter build apk --debug` (built cleanly), `apksigner` signed with `/private/tmp/.android/debug.keystore`, installed (`Success`, `3563 ms`) & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment (cannot update Chronicle per `chapter-phase-guard` §3A).

- **2026-12-14 (P17 — App Branding & Adaptive Launcher Icon (Prologue) — COMPLETED):**
  - **Built & Branded:**
    - Selected companion brand name **Prologue** and Chapter-aligned tactile headphone Logo Concept B (deep matte forest green ground, warm ivory headband + soundwave arcs, terracotta leather cushions, brushed brass pins).
    - Generated Android adaptive icon layers (`ic_launcher_background.png`, `ic_launcher_foreground.png` centered within `60%` safe zone, `ic_launcher_monochrome.png` for Material You themed icons) across `mipmap-mdpi` through `mipmap-xxxhdpi`, added `mipmap-anydpi-v26/ic_launcher.xml`, updated legacy rounded `ic_launcher.png`, updated all 15 iOS `AppIcon.appiconset/*.png` icons, and saved master `assets/images/prologue_logo.png`.
    - Updated display branding to **Prologue** in `android/app/src/main/AndroidManifest.xml`, `ios/Runner/Info.plist`, `lib/main.dart` (`MaterialApp.title` + `'Prologue Playback'` notification channel name), `lib/screens/library_screen.dart` (serif `AppBar` title), and `test/widget_test.dart`, preserving `applicationId` (`com.audiobook.player.audiobook_player`).
  - **Files created:** `android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml`, `android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher_{background,foreground,monochrome}.png`, `assets/images/prologue_logo.png`.
  - **Files modified:** `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png`, `ios/Runner/Info.plist`, `ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png` (all 15 sizes), `lib/main.dart`, `lib/screens/library_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (`Formatted 26 files (0 changed)`), `flutter analyze --no-pub` (`No issues found!`), `flutter test --no-pub` (`24/24` passed), `flutter build apk --debug`, `apksigner` signed with `/private/tmp/.android/debug.keystore`, `aapt2 dump badging` (`application: label='Prologue' icon='res/mipmap-anydpi-v26/ic_launcher.xml'`), installed & launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment (cannot update Chronicle per `chapter-phase-guard` §3A). iOS build not run on physical iPhone in this phase.

- **2026-12-14 (P16 — Fix Playback Auto-Start & Duplicate Player Navigation — COMPLETED):**
  - **Built & Fixed:**
    - Added `PlayerController.openBook(Audiobook book, {bool autoPlay = false})` (`lib/state/player_controller.dart`) with `_loadedBookId`, `_openRequestId`, and `_isPlayerOpen` state so loading a book paused doesn't auto-play or confuse loaded vs unloaded tracks.
    - Added `PlayerScreen.open(context, {book, autoPlay})` (`lib/screens/player_screen.dart`) to navigate synchronously and block duplicate `PlayerScreen` route pushes until popped.
    - Updated `MiniPlayerBar` (`lib/widgets/mini_player_bar.dart`) and `LibraryScreen` (`lib/screens/library_screen.dart`): tapping a book card or Continue Listening opens `PlayerScreen` paused at its saved position (preserving playback if already playing), while tapping Play/Pause on Continue Listening / Now Playing toggles playback on Home without navigating.
  - **Files modified:** `lib/state/player_controller.dart`, `lib/screens/player_screen.dart`, `lib/widgets/mini_player_bar.dart`, `lib/screens/library_screen.dart`, `test/player_and_storage_test.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (24/24 passed), signed APK built, installed, and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P15 — Topbar Sort Menu, Series Order Sort & Chapter-Themed Info Badge — COMPLETED):**
  - **Built:**
    - Added `LibrarySortOrder.series` (`lib/models/app_settings.dart`) and numerical series sorting in `LibraryController.visibleBooks` (`lib/state/library_controller.dart`), grouping books by `seriesName` and sorting numerically by `seriesPosition` (`0.1, 1, 2, ...`, standalone books after series).
    - Moved `PopupMenuButton<LibrarySortOrder>` (`Icons.sort_rounded`) from the horizontal filter chip list into `LibraryScreen`'s `AppBar.actions` (`lib/screens/library_screen.dart`), with active selection indicator (`check_rounded`, `colors.accent`).
    - Restyled `_BookGridCard`'s `(i)` button using `colors.surfaceRaised.withValues(alpha: 0.90)`, `colors.ink`, and `colors.line` border so it integrates with Chapter's theme rather than terracotta `secondaryContainer`.
  - **Files modified:** `lib/models/app_settings.dart`, `lib/state/library_controller.dart`, `lib/screens/library_screen.dart`, `test/player_and_storage_test.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (23/23 passed), signed APK built, installed, and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P14 — Sticky Bottom Continue Listening & Progress-Filled Card — COMPLETED):**
  - **Built & Fixed:** Moved `Continue Listening` from the scrollable sliver list to the sticky `Scaffold.bottomNavigationBar` by unifying `MiniPlayerBar` (`lib/widgets/mini_player_bar.dart`) and the removed `_ContinueListeningCard` (`lib/screens/library_screen.dart`). Both `CONTINUE LISTENING` (idle) and `NOW PLAYING` (active) share the exact same rounded cover-themed card layout (`CoverThemed(tinted: true)`) with a full-height left-to-right progress fill (`FractionallySizedBox` keyed `bottom-player-progress-fill`). Fixed `MiniPlayerBar` vertical expansion inside `bottomNavigationBar` by wrapping it in `Column(mainAxisSize: MainAxisSize.min)` and constraining cover slot `height: 62`, guarded by a `< 130dp` widget test assertion.
  - **Files modified:** `lib/widgets/mini_player_bar.dart`, `lib/screens/library_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (21/21 passed), signed APK built, installed, and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P13 — Cover-Themed Homepage Mini-Player & Continue Listening Card — COMPLETED):**
  - **Built:** Wrapped `MiniPlayerBar` (`lib/widgets/mini_player_bar.dart`) and `_ContinueListeningCard` (`lib/screens/library_screen.dart`) inside `CoverThemed(tinted: true)` (`coverUrl: book.displayCoverUrl, coverFilePath: book.coverPath`) so both homepage cards tint their surfaces, progress bars, labels, and Play buttons from the book's cover.
  - **Files modified:** `lib/widgets/mini_player_bar.dart`, `lib/screens/library_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (21/21 passed), signed APK built, installed, and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P12 — Larger Chapter Number Typography — COMPLETED):**
  - **Built:** Updated `Chapter N` below the cover in `PlayerScreen` (`lib/screens/player_screen.dart`) to `displaySmall` (`32sp`, `FontWeight.w700`, `Newsreader` serif).
  - **Files modified:** `lib/screens/player_screen.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (20/20 passed), signed APK built, installed, and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P11 — Notification Controls Order, Clean Chapter Title & Larger Cover Label — COMPLETED):**
  - **Built:**
    - Removed `Ch ${idx+1}/$count •` from `AudiobookAudioHandler.setMetadata` (`lib/services/audio_player_service.dart`) so the notification displays the clean chapter name.
    - Updated `AudiobookAudioHandler._broadcastState` and added `customAction` (`previous_chapter` / `next_chapter`) so Android 13+/One UI media notification slots map to `[Previous chapter, Rewind, Play/Pause, Forward, Next chapter]`.
    - Enlarged the whole-book remaining time & `% completed` label in `PlayerScreen` (`15sp`) and moved it inside the centered cover column (`8px` above `BookCover`).
  - **Files modified:** `lib/services/audio_player_service.dart`, `lib/screens/player_screen.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (20/20 passed), signed APK built, installed, and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P10 — Clean Scrubber Row & Larger Chapter Label — COMPLETED):**
  - **Built:** Removed the middle `Book ... / ...` timestamp from the `PlayerScreen` scrubber row and upgraded `Chapter N` below the cover from `titleMedium` to `headlineSmall` (serif, bold).
  - **Files modified:** `lib/screens/player_screen.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (20/20 passed), signed APK built, installed, and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P9 — Expanded Cover Artwork Area on Now Playing — COMPLETED):**
  - **Built:** Wrapped the cover section in `Expanded` + `LayoutBuilder` inside `PlayerScreen` for standard viewports (`maxHeight >= 420`) so `BookCover` expands into all available width/height while preserving its `1:1` / `2:3` aspect ratio, with a shared `buildCoverBox`/`bottomControls` layout and scrollable fallback for compact heights (`maxHeight < 420`), plus `Flexible` wrapping on the middle `Book ... / ...` scrubber clock label.
  - **Files modified:** `lib/screens/player_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (20/20 passed, including `400×800` expanded cover test filling `352×352`), signed APK built, installed, and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment.

- **2026-12-14 (P8 — Minimalist Now Playing Overflow Menu — COMPLETED):**
  - **Built:** Removed all bottom utility `ActionChip`s (`_ControlChip`) from `PlayerScreen` and consolidated `Chapters (N)`, `Bookmarks (N)`, `Speed (...)`, `Sleep timer / Sleep (...)`, `Auto-next ch. / Stop at ch. end`, `Full book / By chapter`, `Mark Done / Completed`, and `Book info` into the top-right 3-dot `PopupMenuButton` using `_buildMenuItem`.
  - **Files modified:** `lib/screens/player_screen.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (19/19 passed), signed APK built, installed, and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment; `chapter_works` Firestore rules deployed 2026-12-14 — awaiting Sync Books on device.

- **2026-12-14 (P7 — Cover-Themed Now Playing Screen & Focused Layout — COMPLETED):**
  - **Built:**
    - Added `ChapterColors.fromScheme` (`lib/theme/chapter_colors.dart`) and `ChapterTheme.fromColors` (`lib/theme/chapter_theme.dart`) matching Chapter's design system.
    - Created `lib/theme/cover_palette.dart` (`CoverThemed` + `loadCoverScheme`) using `ColorScheme.fromImageProvider(..., dynamicSchemeVariant: DynamicSchemeVariant.fidelity)` for both remote `displayCoverUrl` and local `coverPath`, with in-memory scheme caching and seamless transition without flicker.
    - Added `formatLongRemainingDuration` in `lib/utils/duration_format.dart` formatting e.g. `12hrs 20mins left`.
    - Redesigned `PlayerScreen` (`lib/screens/player_screen.dart`): wrapped in `CoverThemed(tinted: true)`, replaced `'Now Playing'` AppBar title with book title + author subtitle, moved Bookmarks / Full book toggle / Book info into top-right 3-dot menu, placed `Xhrs Ymins left | Z% completed` above the cover, and placed clean `Chapter N` directly below the cover.
  - **Files created/modified:** `lib/theme/cover_palette.dart` (created), `lib/theme/chapter_colors.dart`, `lib/theme/chapter_theme.dart`, `lib/utils/duration_format.dart`, `lib/screens/player_screen.dart`, `test/metadata_and_matcher_test.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (19/19 passed), signed APK installed and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment. (`chapter_works` read-only rule deployed to `chapter-reads-prod` on 2026-12-14 with user approval — awaiting user tap of **Sync Books** on device to refresh catalog entries.)

- **2026-12-14 (P6 — Audiobook/Audible Cover Priority & Proper Cover Aspect Ratios — COMPLETED WITH WARNINGS):**
  - **Built & Fixed:**
    - Added `hasAudiobookCover` (`bool`, backward-compatible JSON fallback inferring from `audioDurationSec > 0`) to `ChapterBookDetails` in `lib/models/audiobook.dart`.
    - Updated `ChapterBookRecordBuilder.buildBookDetails` in `lib/services/chapter_sync_service.dart` to mark `hasAudiobookCover: true` only when `coverUrl` came from an `audiobook` or `audible` edition (`audioUserEdition` or `audioCatalogEdition`), and surfaced a non-fatal sync warning via `lastSyncWarning` / `LibraryController.chapterWarning` / `SettingsScreen` whenever `chapter_works` direct Firestore reads fail (`PERMISSION_DENIED`).
    - Updated `Audiobook.displayCoverUrl` & `defaultCoverAspectRatio` in `lib/models/audiobook.dart` so Chapter audiobook edition covers take precedence, while local embedded audiobook artwork (`coverPath`) is preserved instead of being overwritten by a Chapter print cover fallback (`hasAudiobookCover == false`).
    - Rewrote `BookCover` (`lib/widgets/book_cover.dart`) with `computeCoverSize`, `normalizeAspectRatio`, and active `ImageStreamListener` dimension resolution (`1:1` square for audiobook/local covers, `2:3` portrait for print fallback covers, adapting dynamically to decoded image ratios), and updated call sites in `lib/screens/library_screen.dart`, `lib/screens/player_screen.dart`, `lib/widgets/mini_player_bar.dart`, and `lib/widgets/book_info_sheet.dart`.
  - **Files modified:** `lib/models/audiobook.dart`, `lib/services/chapter_sync_service.dart`, `lib/state/library_controller.dart`, `lib/screens/settings_screen.dart`, `lib/widgets/book_cover.dart`, `lib/screens/library_screen.dart`, `lib/screens/player_screen.dart`, `lib/widgets/mini_player_bar.dart`, `lib/widgets/book_info_sheet.dart`, `test/metadata_and_matcher_test.dart`, `test/player_and_storage_test.dart`, `test/widget_test.dart`, `PROJECT_STATUS.md`.
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (17/17 passed), debug APK built and installed/launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Known Limitation / Open Blocker:** `chapter_works` in `chapter-reads-prod` denies direct client reads in `chapter/firebase/firestore.rules` (`allow read, write: if false;`), and Chapter's catalog Cloud Functions (`catalogGetWork`, `catalogShelf`) enforce App Check. Updating Chapter's Firestore rules or App Check registration requires explicit user approval before modifying `/Users/metro/Developement/chapter/`.
  - **Recommended next phase:** P7 — Authorize `chapter_works` read access (Firestore rule or App Check setup) in Chapter if audiobook editions for unsaved catalog books should sync directly from `chapter_works`.

- **2026-12-14:** Built `audiobook_player` in `/Users/metro/Developement/audiobook_player` and installed on Samsung `SM_S911B` (`RZCWA2CRTSN`):
- **2026-12-14 (Numbered Notification Skip Icons):** Added Android circular numbered skip vector drawables (`ic_replay_10/15/30`, `ic_forward_10/15/30/45/60`) in `android/app/src/main/res/drawable/` and wired `AudiobookAudioHandler` + `PlayerController` so notification rewind/fast-forward icons match the configured skip seconds.
- **2026-12-14 (Chapter-Aware Notification Player):** Updated `AudiobookAudioHandler` and `PlayerController` so the Android notification and lock-screen player show the current chapter title (`Ch X/Y • Title`), chapter duration, chapter-relative seekbar position, and translate notification scrubbing (`seek`) within the active chapter bounds when chapter-wise mode is active.
- **2026-12-14 (Chapter Design System & Typography):** Adopted Chapter's light/dark design system (`ChapterColors`, `ChapterTypography` with bundled OFL `Newsreader` + `Plus Jakarta Sans`, `ChapterTokens`, `ChapterTheme`) across `main.dart`, `BookCover` (2:3 aspect ratio + muted monogram placeholders), `MiniPlayerBar`, `LibraryScreen`, `PlayerScreen`, and `BookInfoSheet`.
- **2026-12-14 (Chapter Catalog & Audiobook Edition Cover Priority):** Replaced `catalog_works` with `chapter_works` (Chapter's own catalog) in `FirestoreChapterDataSource` and added `ChapterBookRecordBuilder` so audiobook/audible edition cover art (`users/{uid}/userEditions` -> `chapter_works.editions[]`), narrators, publishers, and durations always take precedence over print/work covers.
- **2026-12-14 (Chapter Sheet Completion & Live Progress):** Updated the Chapters bottom sheet in `PlayerScreen` to display completed status (`check_circle_rounded`, `X/Y completed`) for finished chapters, live time/percentage + progress bar for the currently playing chapter, and chapter lengths for upcoming chapters.
- **2026-12-14 (Dynamic Skip Icons & Clean Controls):** Added `SkipIcon` (`lib/widgets/skip_icon.dart`) so backward and forward skip buttons in `PlayerScreen` and `MiniPlayerBar` dynamically display the exact configured seconds (`10`, `15`, `30`, `45`, `60`), and removed redundant text labels below `_SkipButton`.
- **2026-12-14 (Custom Notification & Lock-Screen Media Controls):** Replaced `just_audio_background` with a custom `AudiobookAudioHandler` (`audio_service`) that exposes Rewind, Play/Pause, Fast Forward, and (when chapters exist) Previous/Next Chapter actions plus live chapter subtitles in the Android notification & lock-screen player without a giant Stop button.
- **2026-12-14 (Chapter-by-Chapter Playback):** Added chapter-scoped scrubber (`Ch X/Y • Title`), chapter duration & remaining time, Previous/Next chapter controls, `By chapter / Full book` scrubber toggle, `Stop at ch. end / Auto-next ch.` toggle, and `End of chapter` sleep timer option across `PlayerController`, `PlayerScreen`, and `MiniPlayerBar`.
- **2026-12-14 (Chapter Display Priority & Matcher Enhancement):** Prioritized synced Chapter metadata (`title`, `authors`, `series`, `coverUrl`, `genres`, `firstPublishedYear`, `description`) over local track tags across library cards, grid cards, `BookCover`, lock-screen `MediaItem` artwork, `PlayerScreen`, and `BookInfoSheet` (keeping raw track tags visible under Track File Metadata). Enhanced `ChapterBookMatcher.normalize` to strip encoded parentheses (`___40_...__41_`).
  - **Verification:** `dart format --output=none --set-exit-if-changed lib test` (0 changed), `flutter analyze --no-pub` (No issues found), `flutter test --no-pub` (13/13 passed), `flutter build apk --debug --no-pub` (`app-debug.apk`), reinstalled and launched on Samsung `SM_S911B` (`RZCWA2CRTSN`).
  - **Open items:** Chronicle MCP tools are not connected in this environment (cannot update Chronicle per `chapter-phase-guard` §3A).
