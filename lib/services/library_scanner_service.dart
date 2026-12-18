import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/audiobook.dart';
import 'metadata_service.dart';

enum FolderScanStatus { success, permissionDenied, folderNotFound, error }

class LibraryScanResult {
  const LibraryScanResult({
    required this.status,
    required this.folderPath,
    this.books = const [],
    this.message,
  });

  final FolderScanStatus status;
  final String folderPath;
  final List<Audiobook> books;
  final String? message;
}

class LibraryScannerService {
  LibraryScannerService({
    MetadataExtractor? metadataExtractor,
    bool Function()? isAndroidOverride,
    this._permissionRequester,
    this._defaultFolderResolver,
  }) : _metadataExtractor = metadataExtractor ?? AudiobookMetadataService(),
       _isAndroid = isAndroidOverride ?? (() => Platform.isAndroid);

  /// Converts a [FilePicker.pickDirectory] [Uri] into a readable filesystem path
  /// (including Android `primary:...` Storage Access Framework tree URIs).
  static String? pathFromPickedUri(Uri? uri) {
    if (uri == null) return null;
    if (uri.scheme == 'file') {
      return uri.toFilePath();
    }
    if (uri.scheme == 'content') {
      final decoded = Uri.decodeComponent(uri.toString());
      final primaryIdx = decoded.lastIndexOf('primary:');
      if (primaryIdx >= 0) {
        final relative = decoded.substring(primaryIdx + 'primary:'.length);
        return relative.isEmpty
            ? '/storage/emulated/0'
            : '/storage/emulated/0/$relative';
      }
    }
    return uri.path.isNotEmpty ? uri.path : null;
  }

  final MetadataExtractor _metadataExtractor;

  /// Reads tags, chapters and covers; also used on downloaded Drive books.
  MetadataExtractor get metadataExtractor => _metadataExtractor;
  final bool Function() _isAndroid;
  final Future<bool> Function()? _permissionRequester;
  final Future<String> Function()? _defaultFolderResolver;

  /// Resolves the default `audiobooks` folder on the device.
  ///
  /// On Android, checks standard shared storage paths:
  /// `/storage/emulated/0/Audiobooks` and `/storage/emulated/0/audiobooks`.
  /// On other platforms, uses `<Documents>/Audiobooks`.
  Future<String> resolveDefaultFolder() async {
    if (_defaultFolderResolver != null) {
      return _defaultFolderResolver();
    }

    if (_isAndroid()) {
      const candidates = [
        '/storage/emulated/0/Audiobooks',
        '/storage/emulated/0/audiobooks',
      ];
      for (final path in candidates) {
        if (Directory(path).existsSync()) {
          return path;
        }
      }
      final external = await getExternalStorageDirectory();
      if (external != null) {
        // Walk up from /storage/emulated/0/Android/data/<pkg>/files -> /storage/emulated/0
        final parts = p.split(external.path);
        final androidIdx = parts.indexOf('Android');
        if (androidIdx > 0) {
          final root = p.joinAll(parts.sublist(0, androidIdx));
          final upper = p.join(root, 'Audiobooks');
          final lower = p.join(root, 'audiobooks');
          if (Directory(lower).existsSync()) return lower;
          return upper;
        }
      }
      return '/storage/emulated/0/Audiobooks';
    }

    final docs = await getApplicationDocumentsDirectory();
    final upper = Directory(p.join(docs.path, 'Audiobooks'));
    final lower = Directory(p.join(docs.path, 'audiobooks'));
    if (lower.existsSync()) return lower.path;
    return upper.path;
  }

  /// Ensures storage/audio permission is granted on Android.
  Future<bool> ensureStoragePermission() async {
    if (_permissionRequester != null) {
      return _permissionRequester();
    }
    if (!_isAndroid()) return true;

    // Android 13+ audio permission.
    final audioStatus = await Permission.audio.status;
    if (audioStatus.isGranted) return true;

    final audioRequest = await Permission.audio.request();
    if (audioRequest.isGranted) return true;

    // Android 11+ broad file access fallback for custom folders like /Audiobooks
    // when non-media-store access is needed.
    final manageStatus = await Permission.manageExternalStorage.status;
    if (manageStatus.isGranted) return true;

    // Android 12 and below storage permission.
    final storageRequest = await Permission.storage.request();
    if (storageRequest.isGranted) return true;

    final manageRequest = await Permission.manageExternalStorage.request();
    return manageRequest.isGranted;
  }

  /// Scans [folderPath] where every supported audio track is treated as its own
  /// standalone audiobook, preserving playback state from [existingBooks].
  Future<LibraryScanResult> scanFolder({
    required String folderPath,
    bool includeSubfolders = false,
    List<Audiobook> existingBooks = const [],
    bool requestPermission = true,
  }) async {
    if (requestPermission) {
      final hasPermission = await ensureStoragePermission();
      if (!hasPermission) {
        return LibraryScanResult(
          status: FolderScanStatus.permissionDenied,
          folderPath: folderPath,
          message: 'Storage / audio permission is required to read your audiobooks folder.',
        );
      }
    }

    final directory = Directory(folderPath);
    if (!directory.existsSync()) {
      return LibraryScanResult(
        status: FolderScanStatus.folderNotFound,
        folderPath: folderPath,
        message: 'Folder not found: $folderPath',
      );
    }

    try {
      final entities = directory.listSync(
        recursive: includeSubfolders,
        followLinks: false,
      );

      final audioFiles =
          entities
              .whereType<File>()
              .where(
                (f) =>
                    !p.basename(f.path).startsWith('.') &&
                    AudiobookMetadataService.isSupportedAudioFile(f.path),
              )
              .toList()
            ..sort(
              (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
            );

      final existingByPath = <String, Audiobook>{
        for (final book in existingBooks) p.normalize(book.filePath): book,
      };
      final existingById = <String, Audiobook>{
        for (final book in existingBooks) book.id: book,
      };

      final scanned = <Audiobook>[];
      for (final file in audioFiles) {
        final extracted = await _metadataExtractor.extractFromFile(file);
        final previous =
            existingByPath[p.normalize(file.path)] ??
            existingById[extracted.id];

        if (previous != null) {
          scanned.add(
            extracted.copyWith(
              position: previous.position,
              lastPlayedAt: previous.lastPlayedAt,
              playbackSpeed: previous.playbackSpeed,
              isCompleted: previous.isCompleted,
              completedChapters: previous.completedChapters,
              bookmarks: previous.bookmarks,
              chapterMatch: previous.chapterMatch,
              chapterMatchManual: previous.chapterMatchManual,
            ),
          );
        } else {
          scanned.add(extracted);
        }
      }

      return LibraryScanResult(
        status: FolderScanStatus.success,
        folderPath: folderPath,
        books: scanned,
      );
    } catch (e) {
      return LibraryScanResult(
        status: FolderScanStatus.error,
        folderPath: folderPath,
        message: 'Failed to scan folder: $e',
      );
    }
  }
}
