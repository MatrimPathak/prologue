import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/audiobook.dart';
import 'chapter_extractor.dart';

abstract class MetadataExtractor {
  Future<Audiobook> extractFromFile(File file);
}

class AudiobookMetadataService implements MetadataExtractor {
  AudiobookMetadataService({this._coverCacheDirProvider});

  final Future<Directory> Function()? _coverCacheDirProvider;

  static const supportedExtensions = <String>{
    '.mp3',
    '.m4b',
    '.m4a',
    '.aac',
    '.flac',
    '.ogg',
    '.oga',
    '.opus',
    '.mka',
    '.webm',
    '.wav',
  };

  static bool isSupportedAudioFile(String path) {
    return supportedExtensions.contains(p.extension(path).toLowerCase());
  }

  /// Generates a stable ID from the canonical file path.
  static String stableIdForPath(String filePath) {
    final normalized = p.normalize(filePath);
    return sha256.convert(utf8.encode(normalized)).toString().substring(0, 24);
  }

  /// Turns raw filenames like `01_project_hail_mary_(unabridged).m4b` into
  /// a readable fallback title like `Project Hail Mary`.
  static String cleanFileNameAsTitle(String filePath) {
    var name = p.basenameWithoutExtension(filePath).trim();
    // Strip common audiobook noise tags in brackets/parentheses.
    name = name.replaceAll(
      RegExp(
        r'\s*[\(\[]\s*(unabridged|abridged|audiobook|mp3|m4b|aac|flac|kbps|\d+k)\s*[\)\]]',
        caseSensitive: false,
      ),
      '',
    );
    // Replace underscores and dots used as word separators with spaces.
    name = name.replaceAll(RegExp(r'[_]+'), ' ');
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (name.isEmpty) {
      return p.basenameWithoutExtension(filePath);
    }
    return name;
  }

  Future<Directory> _resolveCoverDir() async {
    if (_coverCacheDirProvider != null) {
      final dir = await _coverCacheDirProvider();
      if (!dir.existsSync()) await dir.create(recursive: true);
      return dir;
    }
    final appSupport = await getApplicationSupportDirectory();
    final covers = Directory(p.join(appSupport.path, 'covers'));
    if (!covers.existsSync()) await covers.create(recursive: true);
    return covers;
  }

  @override
  Future<Audiobook> extractFromFile(File file) async {
    final id = stableIdForPath(file.path);
    final fileName = p.basename(file.path);
    final stat = await file.stat();
    final fileSizeBytes = stat.size;
    final fallbackTitle = cleanFileNameAsTitle(file.path);

    AudioMetadata? meta;
    try {
      meta = readMetadata(file, getImage: true);
    } catch (_) {
      meta = null;
    }

    if (meta == null) {
      final oggFallback = await ChapterExtractor.extractOggFallbackMetadata(
        file,
        fetchImage: true,
      );
      if (oggFallback != null) {
        final coverPath =
            (oggFallback.coverBytes != null &&
                oggFallback.coverBytes!.isNotEmpty)
            ? await _saveCoverBytes(
                id,
                oggFallback.coverBytes!,
                oggFallback.coverMimeType ?? 'image/jpeg',
              )
            : null;
        return Audiobook(
          id: id,
          filePath: file.path,
          fileName: fileName,
          fileSizeBytes: fileSizeBytes,
          title: oggFallback.title ?? fallbackTitle,
          author: oggFallback.albumArtist ?? oggFallback.artist,
          narrator:
              oggFallback.artist != null &&
                  oggFallback.albumArtist != null &&
                  oggFallback.artist!.toLowerCase() !=
                      oggFallback.albumArtist!.toLowerCase()
              ? oggFallback.artist
              : null,
          album: oggFallback.album,
          genre: oggFallback.genre,
          year: oggFallback.year,
          description: oggFallback.description,
          language: oggFallback.language,
          duration: oggFallback.duration,
          bitrate: oggFallback.bitrate,
          sampleRate: oggFallback.sampleRate,
          coverPath: coverPath,
          chapters: oggFallback.chapters,
          hasEmbeddedTitle: oggFallback.title != null,
        );
      }

      final fallbackChapters = await ChapterExtractor.extractChapters(file);
      return Audiobook(
        id: id,
        filePath: file.path,
        fileName: fileName,
        fileSizeBytes: fileSizeBytes,
        title: fallbackTitle,
        chapters: fallbackChapters,
        hasEmbeddedTitle: false,
      );
    }

    final rawTitle = _cleanText(meta.title);
    final hasEmbeddedTitle = rawTitle != null;
    final title = rawTitle ?? fallbackTitle;

    // For audiobooks, albumArtist is often the author while artist is narrator,
    // or vice-versa. Capture both cleanly.
    final artist = _cleanText(meta.artist);
    final albumArtist = _cleanText(meta.albumArtist);
    final performer = meta.performers
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .join(', ');

    final author = albumArtist ?? artist;
    final narrator =
        artist != null &&
            albumArtist != null &&
            artist.toLowerCase() != albumArtist.toLowerCase()
        ? artist
        : (performer.isNotEmpty ? performer : null);

    final album = _cleanText(meta.album);
    final genres = meta.genres
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty)
        .toList();
    final genre = genres.isEmpty ? null : genres.join(', ');

    final yearValue = meta.year?.year;
    final year = (yearValue != null && yearValue > 0) ? yearValue : null;

    final description = _cleanText(meta.lyrics);
    final language = _cleanText(meta.language);
    final duration = (meta.duration != null && meta.duration! > Duration.zero)
        ? meta.duration
        : null;

    final metaChapters =
        meta.chapters
            .map(
              (c) => AudiobookChapter(
                start: c.start,
                title: c.title.trim().isEmpty ? 'Chapter' : c.title.trim(),
              ),
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));

    final containerChapters = await ChapterExtractor.extractChapters(file);
    final chapters =
        containerChapters.isNotEmpty &&
            (metaChapters.isEmpty ||
                containerChapters.length > metaChapters.length)
        ? containerChapters
        : metaChapters;

    final coverPath = await _saveCoverPicture(id, meta.pictures);

    return Audiobook(
      id: id,
      filePath: file.path,
      fileName: fileName,
      fileSizeBytes: fileSizeBytes,
      title: title,
      author: author,
      narrator: narrator,
      album: album,
      genre: genre,
      year: year,
      description: description,
      language: language,
      duration: duration,
      bitrate: meta.bitrate,
      sampleRate: meta.sampleRate,
      coverPath: coverPath,
      chapters: chapters,
      hasEmbeddedTitle: hasEmbeddedTitle,
    );
  }

  Future<String?> _saveCoverPicture(
    String bookId,
    List<Picture> pictures,
  ) async {
    if (pictures.isEmpty) return null;

    // Prefer front cover if present.
    final chosen = pictures.firstWhere(
      (pic) => pic.pictureType == PictureType.coverFront,
      orElse: () => pictures.first,
    );
    if (chosen.bytes.isEmpty) return null;
    return _saveCoverBytes(bookId, chosen.bytes, chosen.mimetype);
  }

  Future<String?> _saveCoverBytes(
    String bookId,
    Uint8List bytes,
    String mimetype,
  ) async {
    if (bytes.isEmpty) return null;

    final ext = switch (mimetype.toLowerCase()) {
      'image/png' => '.png',
      'image/webp' => '.webp',
      _ => '.jpg',
    };

    try {
      final dir = await _resolveCoverDir();
      final outFile = File(p.join(dir.path, '$bookId$ext'));
      await outFile.writeAsBytes(bytes, flush: true);
      return outFile.path;
    } catch (_) {
      return null;
    }
  }

  static String? _cleanText(String? value) {
    if (value == null) return null;
    final trimmed = value.replaceAll('\u0000', '').trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
