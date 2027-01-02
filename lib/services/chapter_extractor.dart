import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../models/audiobook.dart';

/// Fallback metadata recovered directly from an OGG/Opus file when
/// `audio_metadata_reader` fails to parse it.
class OggFallbackMetadata {
  const OggFallbackMetadata({
    this.title,
    this.artist,
    this.albumArtist,
    this.album,
    this.genre,
    this.year,
    this.description,
    this.language,
    this.duration,
    this.bitrate,
    this.sampleRate,
    this.coverBytes,
    this.coverMimeType,
    this.chapters = const [],
  });

  final String? title;
  final String? artist;
  final String? albumArtist;
  final String? album;
  final String? genre;
  final int? year;
  final String? description;
  final String? language;
  final Duration? duration;
  final int? bitrate;
  final int? sampleRate;
  final Uint8List? coverBytes;
  final String? coverMimeType;
  final List<AudiobookChapter> chapters;
}

/// Extracts embedded chapter markers across all common audiobook container
/// formats using random-access file reads (avoiding loading large audio
/// payloads into memory):
/// - MP4 / M4B / M4A: QuickTime `chap` text tracks and Nero `chpl` atoms
/// - OGG / Opus: VorbisComment `CHAPTERxxx` / `CHAPTERxxxNAME` and `CUESHEET`
/// - FLAC: `VORBIS_COMMENT` chapters and binary `CUESHEET` blocks
/// - MP3 / ID3v2: `CHAP` frames (`TIT2` / `TIT3` sub-frames)
/// - WebM / Matroska: EBML `Chapters` -> `EditionEntry` -> `ChapterAtom`
/// - Sidecar `.cue` sheets adjacent to audio tracks
class ChapterExtractor {
  const ChapterExtractor._();

  static Future<List<AudiobookChapter>> extractChapters(File file) async {
    if (!file.existsSync()) return const [];

    FileByteSource? source;
    var chapters = const <AudiobookChapter>[];
    try {
      source = await FileByteSource.open(file);
      chapters = await extractChaptersFrom(source);
    } catch (_) {
      // Fall through to sidecar check.
    } finally {
      await source?.close();
    }
    if (chapters.isNotEmpty) return chapters;

    final cueChapters = await _extractSidecarCueChapters(file);
    return _normalizeChapters(cueChapters);
  }

  /// The chapters embedded in the audio [source] reads, such as a file on
  /// the phone or one on Google Drive read in ranges. Empty when it has none
  /// or can't be read; a sidecar `.cue` file isn't looked for.
  static Future<List<AudiobookChapter>> extractChaptersFrom(
    ByteSource raf,
  ) async {
    try {
      final length = await raf.length();
      if (length < 12) return const [];

      final header = await _readAt(raf, 0, math.min(16, length));
      List<AudiobookChapter> chapters = const [];

      if (header.length >= 8 && _ascii(header, 4, 4) == 'ftyp') {
        chapters = await _extractMp4Chapters(raf, length);
      } else if (header.length >= 4 && _ascii(header, 0, 4) == 'OggS') {
        chapters = await _extractOggChapters(raf, length);
      } else if (header.length >= 4 && _ascii(header, 0, 4) == 'fLaC') {
        chapters = await _extractFlacChapters(raf, length);
      } else if (header.length >= 3 && _ascii(header, 0, 3) == 'ID3') {
        chapters = await _extractId3Chapters(raf, length);
      } else if (header.length >= 4 &&
          header[0] == 0x1A &&
          header[1] == 0x45 &&
          header[2] == 0xDF &&
          header[3] == 0xA3) {
        chapters = await _extractMatroskaChapters(raf, length);
      }
      return _normalizeChapters(chapters);
    } catch (_) {
      return const [];
    }
  }

  /// How long the MP4/M4B audio [raf] reads is, from its header; null for
  /// other kinds of file or when it can't be told.
  static Future<Duration?> readMp4Duration(ByteSource raf) async {
    var end = await raf.length();
    var pos = 0;
    while (pos + 8 <= end) {
      final box = await _readMp4BoxHeader(raf, pos, end);
      if (box == null) return null;
      if (pos == 0 && box.type != 'ftyp') return null;
      if (box.type == 'moov') {
        pos = box.payloadStart;
        end = box.end;
        continue;
      }
      if (box.type == 'mvhd' && box.payloadSize >= 20) {
        final b = await _readAt(
          raf,
          box.payloadStart,
          math.min(32, box.payloadSize),
        );
        final long = b[0] == 1;
        if (long && b.length < 32) return null;
        final timescale = _u32(b, long ? 20 : 12);
        final length = long
            ? _u32(b, 24) * 0x100000000 + _u32(b, 28)
            : _u32(b, 16);
        // All ones means "not known".
        if (timescale <= 0 || length <= 0 || !long && length == 0xFFFFFFFF) {
          return null;
        }
        return Duration(milliseconds: (length * 1000 / timescale).round());
      }
      pos = box.end;
    }
    return null;
  }

  /// Extracts full OGG/Opus metadata when `audio_metadata_reader` fails.
  static Future<OggFallbackMetadata?> extractOggFallbackMetadata(
    File file, {
    bool fetchImage = true,
  }) async {
    if (!file.existsSync()) return null;
    FileByteSource? raf;
    try {
      raf = await FileByteSource.open(file);
      final length = await raf.length();
      if (length < 28) return null;

      final magic = await _readAt(raf, 0, 4);
      if (_ascii(magic, 0, 4) != 'OggS') return null;

      final parsed = await _readOggHeaderAndComments(
        raf,
        length,
        includeCover: fetchImage,
      );
      if (parsed == null) return null;

      Duration? duration;
      if (parsed.granuleRate != null && parsed.granuleRate! > 0) {
        final lastGranule = await _findLastOggGranule(
          raf,
          length,
          parsed.streamSerial,
        );
        if (lastGranule != null && lastGranule > 0) {
          final totalSamples = math.max(
            0,
            lastGranule - parsed.startGranule - parsed.preSkip,
          );
          duration = Duration(
            microseconds: (totalSamples * 1000000 / parsed.granuleRate!)
                .round(),
          );
        }
      }
      duration ??= parsed.tagDuration;

      final rawTitle = _cleanText(parsed.firstTag('TITLE'));
      final artist = _cleanText(parsed.firstTag('ARTIST'));
      final albumArtist = _cleanText(
        parsed.firstTag('ALBUMARTIST') ?? parsed.firstTag('ALBUM_ARTIST'),
      );
      final album = _cleanText(parsed.firstTag('ALBUM'));
      final genre = parsed.allTags('GENRE').isNotEmpty
          ? parsed
                .allTags('GENRE')
                .map((g) => g.trim())
                .where((g) => g.isNotEmpty)
                .join(', ')
          : null;
      final year = _parseYear(parsed.firstTag('DATE'));
      final description = _cleanText(
        parsed.firstTag('DESCRIPTION') ??
            parsed.firstTag('LYRICS') ??
            parsed.firstTag('COMMENT'),
      );
      final language = _cleanText(
        parsed.firstTag('LANGUAGE') ?? parsed.firstTag('LANG'),
      );

      final chapters = _normalizeChapters(parsed.chapters);

      return OggFallbackMetadata(
        title: rawTitle,
        artist: artist,
        albumArtist: albumArtist,
        album: album,
        genre: (genre != null && genre.isNotEmpty) ? genre : null,
        year: year,
        description: description,
        language: language,
        duration: (duration != null && duration > Duration.zero)
            ? duration
            : null,
        bitrate: parsed.bitrate,
        sampleRate: parsed.sampleRate,
        coverBytes: parsed.coverBytes,
        coverMimeType: parsed.coverMimeType,
        chapters: chapters,
      );
    } catch (_) {
      return null;
    } finally {
      await raf?.close();
    }
  }

  static List<AudiobookChapter> _normalizeChapters(
    List<AudiobookChapter> chapters,
  ) {
    if (chapters.isEmpty) return const [];
    final normalized = <AudiobookChapter>[];
    for (var i = 0; i < chapters.length; i++) {
      final ch = chapters[i];
      final title = _cleanText(ch.title) ?? 'Chapter ${i + 1}';
      final start = ch.start.isNegative ? Duration.zero : ch.start;
      normalized.add(AudiobookChapter(start: start, title: title));
    }
    normalized.sort((a, b) => a.start.compareTo(b.start));
    return normalized;
  }

  // ---------------------------------------------------------------------------
  // MP4 / M4B / M4A (QuickTime `chap` track + Nero `chpl`)
  // ---------------------------------------------------------------------------

  static Future<List<AudiobookChapter>> _extractMp4Chapters(
    ByteSource raf,
    int fileLength,
  ) async {
    int pos = 0;
    while (pos + 8 <= fileLength) {
      final box = await _readMp4BoxHeader(raf, pos, fileLength);
      if (box == null) break;
      if (box.type == 'moov') {
        return _parseMoovChapters(raf, box.payloadStart, box.end, fileLength);
      }
      pos = box.end;
    }
    return const [];
  }

  static Future<List<AudiobookChapter>> _parseMoovChapters(
    ByteSource raf,
    int moovStart,
    int moovEnd,
    int fileLength,
  ) async {
    int mvhdTimescale = 1000;
    final tracks = <_Mp4TrackData>[];
    final referencedChapIds = <int>{};
    List<AudiobookChapter> chplChapters = const [];

    int pos = moovStart;
    while (pos + 8 <= moovEnd) {
      final box = await _readMp4BoxHeader(raf, pos, moovEnd);
      if (box == null) break;

      if (box.type == 'mvhd' && box.payloadSize >= 20) {
        final bytes = await _readAt(
          raf,
          box.payloadStart,
          math.min(32, box.payloadSize),
        );
        final version = bytes[0];
        if (version == 0 && bytes.length >= 16) {
          mvhdTimescale = _u32(bytes, 12);
        } else if (version == 1 && bytes.length >= 24) {
          mvhdTimescale = _u32(bytes, 20);
        }
        if (mvhdTimescale <= 0) mvhdTimescale = 1000;
      } else if (box.type == 'trak') {
        final track = await _parseMp4Track(raf, box.payloadStart, box.end);
        if (track != null) {
          tracks.add(track);
          referencedChapIds.addAll(track.chapTrackIds);
        }
      } else if (box.type == 'udta') {
        final parsed = await _parseUdtaForChpl(raf, box.payloadStart, box.end);
        if (parsed.isNotEmpty) {
          chplChapters = parsed;
        }
      }

      pos = box.end;
    }

    // Prefer tracks explicitly referenced via `tref/chap`, otherwise fall back
    // to any `text` or `sbtl` track carrying chapter samples.
    _Mp4TrackData? chosenTrack;
    for (final track in tracks) {
      if (track.trackId != null &&
          referencedChapIds.contains(track.trackId) &&
          track.hasSampleTable) {
        chosenTrack = track;
        break;
      }
    }
    chosenTrack ??= tracks.cast<_Mp4TrackData?>().firstWhere(
      (t) =>
          t != null &&
          (t.handlerType == 'text' || t.handlerType == 'sbtl') &&
          t.hasSampleTable,
      orElse: () => null,
    );

    List<AudiobookChapter> qtChapters = const [];
    if (chosenTrack != null) {
      qtChapters = await _readMp4TrackChapters(
        raf,
        fileLength,
        chosenTrack,
        mvhdTimescale,
      );
    }

    if (qtChapters.isNotEmpty && qtChapters.length >= chplChapters.length) {
      return qtChapters;
    }
    return chplChapters.isNotEmpty ? chplChapters : qtChapters;
  }

  static Future<List<AudiobookChapter>> _parseUdtaForChpl(
    ByteSource raf,
    int start,
    int end,
  ) async {
    int pos = start;
    while (pos + 8 <= end) {
      final box = await _readMp4BoxHeader(raf, pos, end);
      if (box == null) break;
      if (box.type == 'chpl') {
        final payload = await _readAt(raf, box.payloadStart, box.payloadSize);
        final parsed = _parseNeroChpl(payload);
        if (parsed.isNotEmpty) return parsed;
      } else if (box.type == 'meta') {
        final metaStart = await _resolveMp4MetaChildrenStart(
          raf,
          box.payloadStart,
          box.end,
        );
        final nested = await _parseUdtaForChpl(raf, metaStart, box.end);
        if (nested.isNotEmpty) return nested;
      }
      pos = box.end;
    }
    return const [];
  }

  static Future<int> _resolveMp4MetaChildrenStart(
    ByteSource raf,
    int start,
    int end,
  ) async {
    final avail = end - start;
    if (avail < 8) return start;
    final probe = await _readAt(raf, start, math.min(16, avail));
    final firstSize = _u32(probe, 0);
    final firstType = _ascii(probe, 4, 4);
    final printable = firstType.codeUnits.every((c) => c >= 0x20 && c <= 0x7E);
    bool directChild = false;
    if (firstSize == 1 && probe.length >= 16) {
      final largeSize = _u64(probe, 8);
      directChild = printable && largeSize >= 16 && largeSize <= avail;
    } else if (firstSize == 0) {
      directChild = printable;
    } else {
      directChild = printable && firstSize >= 8 && firstSize <= avail;
    }
    if (directChild) return start;
    return math.min(start + 4, end);
  }

  static List<AudiobookChapter> _parseNeroChpl(Uint8List data) {
    if (data.length < 5) return const [];
    final version = data[0];
    List<AudiobookChapter>? tryOffset(int countOffset) {
      if (countOffset >= data.length) return null;
      var offset = countOffset;
      final count = data[offset++];
      final out = <AudiobookChapter>[];
      for (var i = 0; i < count; i++) {
        if (offset + 9 > data.length) return null;
        final ticks100ns = _u64(data, offset);
        offset += 8;
        final titleLen = data[offset++];
        if (offset + titleLen > data.length) return null;
        final rawTitle = _decodeBestText(
          data.sublist(offset, offset + titleLen),
        );
        offset += titleLen;
        out.add(
          AudiobookChapter(
            start: Duration(microseconds: (ticks100ns / 10).round()),
            title: rawTitle.isEmpty ? 'Chapter ${i + 1}' : rawTitle,
          ),
        );
      }
      return out;
    }

    final primary = tryOffset(version == 0 ? 4 : 8);
    if (primary != null && primary.isNotEmpty) return primary;
    final alt = tryOffset(version == 0 ? 8 : 4);
    return alt ?? const [];
  }

  static Future<_Mp4TrackData?> _parseMp4Track(
    ByteSource raf,
    int start,
    int end,
  ) async {
    final track = _Mp4TrackData();
    int pos = start;
    while (pos + 8 <= end) {
      final box = await _readMp4BoxHeader(raf, pos, end);
      if (box == null) break;

      if (box.type == 'tkhd' && box.payloadSize >= 16) {
        final bytes = await _readAt(
          raf,
          box.payloadStart,
          math.min(28, box.payloadSize),
        );
        final version = bytes[0];
        if (version == 0 && bytes.length >= 16) {
          track.trackId = _u32(bytes, 12);
        } else if (version == 1 && bytes.length >= 24) {
          track.trackId = _u32(bytes, 20);
        }
      } else if (box.type == 'tref') {
        var tPos = box.payloadStart;
        while (tPos + 8 <= box.end) {
          final refBox = await _readMp4BoxHeader(raf, tPos, box.end);
          if (refBox == null) break;
          if (refBox.type == 'chap' && refBox.payloadSize >= 4) {
            final bytes = await _readAt(
              raf,
              refBox.payloadStart,
              refBox.payloadSize,
            );
            for (var i = 0; i + 4 <= bytes.length; i += 4) {
              track.chapTrackIds.add(_u32(bytes, i));
            }
          }
          tPos = refBox.end;
        }
      } else if (box.type == 'edts') {
        var ePos = box.payloadStart;
        while (ePos + 8 <= box.end) {
          final eBox = await _readMp4BoxHeader(raf, ePos, box.end);
          if (eBox == null) break;
          if (eBox.type == 'elst' && eBox.payloadSize >= 8) {
            final bytes = await _readAt(
              raf,
              eBox.payloadStart,
              eBox.payloadSize,
            );
            track.elstEntries.addAll(_parseElst(bytes));
          }
          ePos = eBox.end;
        }
      } else if (box.type == 'mdia') {
        await _parseMp4Mdia(raf, box.payloadStart, box.end, track);
      }

      pos = box.end;
    }
    return track;
  }

  static List<_ElstEntry> _parseElst(Uint8List data) {
    if (data.length < 8) return const [];
    final version = data[0];
    final count = _u32(data, 4);
    final out = <_ElstEntry>[];
    var off = 8;
    for (var i = 0; i < count; i++) {
      if (version == 0) {
        if (off + 12 > data.length) break;
        final segDur = _u32(data, off);
        final mediaTime = ByteData.sublistView(
          data,
          off + 4,
          off + 8,
        ).getInt32(0);
        out.add(_ElstEntry(segmentDuration: segDur, mediaTime: mediaTime));
        off += 12;
      } else {
        if (off + 20 > data.length) break;
        final segDur = _u64(data, off);
        final mediaTime = ByteData.sublistView(
          data,
          off + 8,
          off + 16,
        ).getInt64(0);
        out.add(_ElstEntry(segmentDuration: segDur, mediaTime: mediaTime));
        off += 20;
      }
    }
    return out;
  }

  static Future<void> _parseMp4Mdia(
    ByteSource raf,
    int start,
    int end,
    _Mp4TrackData track,
  ) async {
    int pos = start;
    while (pos + 8 <= end) {
      final box = await _readMp4BoxHeader(raf, pos, end);
      if (box == null) break;

      if (box.type == 'mdhd' && box.payloadSize >= 16) {
        final bytes = await _readAt(
          raf,
          box.payloadStart,
          math.min(28, box.payloadSize),
        );
        final version = bytes[0];
        if (version == 0 && bytes.length >= 16) {
          track.mediaTimescale = _u32(bytes, 12);
        } else if (version == 1 && bytes.length >= 24) {
          track.mediaTimescale = _u32(bytes, 20);
        }
      } else if (box.type == 'hdlr' && box.payloadSize >= 12) {
        final bytes = await _readAt(raf, box.payloadStart, 12);
        track.handlerType = _ascii(bytes, 8, 4);
      } else if (box.type == 'minf') {
        // Skip parsing sample tables for audio/video tracks so huge `stsz` /
        // `stco` tables are never read into memory.
        if (track.handlerType == null ||
            track.handlerType == 'text' ||
            track.handlerType == 'sbtl') {
          await _parseMp4Minf(raf, box.payloadStart, box.end, track);
        }
      }

      pos = box.end;
    }
  }

  static Future<void> _parseMp4Minf(
    ByteSource raf,
    int start,
    int end,
    _Mp4TrackData track,
  ) async {
    int pos = start;
    while (pos + 8 <= end) {
      final box = await _readMp4BoxHeader(raf, pos, end);
      if (box == null) break;
      if (box.type == 'stbl') {
        var sPos = box.payloadStart;
        while (sPos + 8 <= box.end) {
          final sBox = await _readMp4BoxHeader(raf, sPos, box.end);
          if (sBox == null) break;
          if (const {
            'stts',
            'stsz',
            'stz2',
            'stsc',
            'stco',
            'co64',
          }.contains(sBox.type)) {
            final payload = await _readAt(
              raf,
              sBox.payloadStart,
              sBox.payloadSize,
            );
            switch (sBox.type) {
              case 'stts':
                track.stts = payload;
              case 'stsz':
                track.stsz = payload;
              case 'stz2':
                track.stz2 = payload;
              case 'stsc':
                track.stsc = payload;
              case 'stco':
                track.stco = payload;
              case 'co64':
                track.co64 = payload;
            }
          }
          sPos = sBox.end;
        }
      }
      pos = box.end;
    }
  }

  static Future<List<AudiobookChapter>> _readMp4TrackChapters(
    ByteSource raf,
    int fileLength,
    _Mp4TrackData track,
    int mvhdTimescale,
  ) async {
    final timescale = track.mediaTimescale > 0
        ? track.mediaTimescale
        : mvhdTimescale;
    if (timescale <= 0) return const [];

    // 1. Sample durations from `stts`.
    final stts = track.stts;
    if (stts == null || stts.length < 8) return const [];
    final sttsCount = _u32(stts, 4);
    final sampleStartTicks = <int>[];
    var accumTicks = 0;
    for (var i = 0; i < sttsCount; i++) {
      final entryOff = 8 + i * 8;
      if (entryOff + 8 > stts.length) break;
      final count = _u32(stts, entryOff);
      final delta = _u32(stts, entryOff + 4);
      for (var j = 0; j < count; j++) {
        sampleStartTicks.add(accumTicks);
        accumTicks += delta;
      }
    }
    if (sampleStartTicks.isEmpty) return const [];

    // 2. Sample sizes from `stsz` or `stz2`.
    final sampleSizes = _parseSampleSizes(track);
    if (sampleSizes.isEmpty) return const [];

    // 3. Chunk offsets from `stco` or `co64`.
    final chunkOffsets = _parseChunkOffsets(track);
    if (chunkOffsets.isEmpty) return const [];

    // 4. Sample-to-chunk mapping from `stsc`.
    final stsc = track.stsc;
    if (stsc == null || stsc.length < 8) return const [];
    final stscCount = _u32(stsc, 4);
    final stscEntries = <({int firstChunk, int samplesPerChunk})>[];
    for (var i = 0; i < stscCount; i++) {
      final entryOff = 8 + i * 12;
      if (entryOff + 12 > stsc.length) break;
      stscEntries.add((
        firstChunk: _u32(stsc, entryOff),
        samplesPerChunk: _u32(stsc, entryOff + 4),
      ));
    }
    if (stscEntries.isEmpty) return const [];

    final sampleCount = math.min(sampleStartTicks.length, sampleSizes.length);
    final sampleOffsets = <int>[];
    var sampleIdx = 0;
    for (var e = 0; e < stscEntries.length && sampleIdx < sampleCount; e++) {
      final entry = stscEntries[e];
      final nextFirstChunk = e + 1 < stscEntries.length
          ? stscEntries[e + 1].firstChunk
          : chunkOffsets.length + 1;
      for (
        var chunk = entry.firstChunk;
        chunk < nextFirstChunk &&
            chunk <= chunkOffsets.length &&
            sampleIdx < sampleCount;
        chunk++
      ) {
        var offset = chunkOffsets[chunk - 1];
        for (
          var s = 0;
          s < entry.samplesPerChunk && sampleIdx < sampleCount;
          s++
        ) {
          sampleOffsets.add(offset);
          offset += sampleSizes[sampleIdx];
          sampleIdx++;
        }
      }
    }

    // 5. Optional edit list presentation offset (`elst`).
    var editOffsetUs = 0;
    for (final entry in track.elstEntries) {
      if (entry.mediaTime == -1) {
        editOffsetUs += (entry.segmentDuration * 1000000 / mvhdTimescale)
            .round();
      } else {
        if (entry.mediaTime > 0) {
          editOffsetUs -= (entry.mediaTime * 1000000 / timescale).round();
        }
        break;
      }
    }

    // 6. Read each text sample from `mdat` via random access.
    final count = math.min(sampleCount, sampleOffsets.length);
    final chapters = <AudiobookChapter>[];
    for (var i = 0; i < count; i++) {
      final offset = sampleOffsets[i];
      final size = sampleSizes[i];
      if (size < 2 || offset < 0 || offset + size > fileLength) continue;
      // Guard against corrupt sample sizes.
      final raw = await _readAt(raf, offset, math.min(size, 65536));
      final title = _decodeQuickTimeTextSample(raw);
      final startUs =
          editOffsetUs + (sampleStartTicks[i] * 1000000 / timescale).round();
      chapters.add(
        AudiobookChapter(
          start: Duration(microseconds: math.max(0, startUs)),
          title: title.isEmpty ? 'Chapter ${i + 1}' : title,
        ),
      );
    }

    return chapters;
  }

  static List<int> _parseSampleSizes(_Mp4TrackData track) {
    final stsz = track.stsz;
    if (stsz != null && stsz.length >= 12) {
      final constantSize = _u32(stsz, 4);
      final count = _u32(stsz, 8);
      if (constantSize > 0) {
        return List<int>.filled(count, constantSize);
      }
      final sizes = <int>[];
      for (var i = 0; i < count; i++) {
        final off = 12 + i * 4;
        if (off + 4 > stsz.length) break;
        sizes.add(_u32(stsz, off));
      }
      return sizes;
    }

    final stz2 = track.stz2;
    if (stz2 != null && stz2.length >= 12) {
      final fieldSize = stz2[7];
      final count = _u32(stz2, 8);
      final sizes = <int>[];
      var off = 12;
      if (fieldSize == 8) {
        for (var i = 0; i < count && off < stz2.length; i++) {
          sizes.add(stz2[off++]);
        }
      } else if (fieldSize == 16) {
        for (var i = 0; i < count && off + 2 <= stz2.length; i++) {
          sizes.add((stz2[off] << 8) | stz2[off + 1]);
          off += 2;
        }
      } else if (fieldSize == 4) {
        for (var i = 0; i < count && off < stz2.length; i++) {
          final byte = stz2[off];
          if (i.isEven) {
            sizes.add((byte >> 4) & 0x0F);
          } else {
            sizes.add(byte & 0x0F);
            off++;
          }
        }
      }
      return sizes;
    }
    return const [];
  }

  static List<int> _parseChunkOffsets(_Mp4TrackData track) {
    final stco = track.stco;
    if (stco != null && stco.length >= 8) {
      final count = _u32(stco, 4);
      final offsets = <int>[];
      for (var i = 0; i < count; i++) {
        final off = 8 + i * 4;
        if (off + 4 > stco.length) break;
        offsets.add(_u32(stco, off));
      }
      return offsets;
    }
    final co64 = track.co64;
    if (co64 != null && co64.length >= 8) {
      final count = _u32(co64, 4);
      final offsets = <int>[];
      for (var i = 0; i < count; i++) {
        final off = 8 + i * 8;
        if (off + 8 > co64.length) break;
        offsets.add(_u64(co64, off));
      }
      return offsets;
    }
    return const [];
  }

  static String _decodeQuickTimeTextSample(Uint8List raw) {
    if (raw.length < 2) return '';
    final textLen = (raw[0] << 8) | raw[1];
    final textEnd = math.min(2 + textLen, raw.length);
    if (textEnd <= 2) return '';
    final textBytes = raw.sublist(2, textEnd);
    return _decodeBestText(textBytes);
  }

  static Future<_Mp4BoxHeader?> _readMp4BoxHeader(
    ByteSource raf,
    int pos,
    int limit,
  ) async {
    if (pos + 8 > limit) return null;
    final head = await _readAt(raf, pos, 8);
    if (head.length < 8) return null;
    final declaredSize = _u32(head, 0);
    final type = _ascii(head, 4, 4);
    var headerSize = 8;
    var size = declaredSize;
    if (declaredSize == 0) {
      size = limit - pos;
    } else if (declaredSize == 1) {
      if (pos + 16 > limit) return null;
      final large = await _readAt(raf, pos + 8, 8);
      if (large.length < 8) return null;
      size = _u64(large, 0);
      headerSize = 16;
    }
    if (size < headerSize || pos + size > limit) return null;
    return _Mp4BoxHeader(
      start: pos,
      headerSize: headerSize,
      size: size,
      type: type,
    );
  }

  // ---------------------------------------------------------------------------
  // OGG / Opus / Vorbis (`OggS`)
  // ---------------------------------------------------------------------------

  static Future<List<AudiobookChapter>> _extractOggChapters(
    ByteSource raf,
    int fileLength,
  ) async {
    final parsed = await _readOggHeaderAndComments(
      raf,
      fileLength,
      includeCover: false,
    );
    return parsed?.chapters ?? const [];
  }

  static Future<_OggParsedData?> _readOggHeaderAndComments(
    ByteSource raf,
    int fileLength, {
    required bool includeCover,
  }) async {
    var pos = 0;
    final page0 = await _readOggPage(raf, pos, fileLength);
    if (page0 == null) return null;
    pos = page0.nextOffset;

    int? sampleRate;
    int? bitrate;
    int? granuleRate;
    var preSkip = 0;
    var isOpus = false;

    final idData = page0.payload;
    if (idData.length >= 19 && _ascii(idData, 0, 8) == 'OpusHead') {
      isOpus = true;
      preSkip = idData[10] | (idData[11] << 8);
      sampleRate = _u32LE(idData, 12);
      granuleRate = 48000;
    } else if (idData.length >= 28 &&
        idData[0] == 0x01 &&
        _ascii(idData, 1, 6) == 'vorbis') {
      sampleRate = _u32LE(idData, 12);
      final nominalBitrate = _u32LE(idData, 20);
      if (nominalBitrate > 0) bitrate = nominalBitrate;
      granuleRate = sampleRate;
    }

    // Assemble packet 1 (comment header) across as many continuation pages as
    // needed using OGG segment boundaries (< 255 terminates the packet).
    final commentPacket = BytesBuilder(copy: false);
    var packetComplete = false;
    while (pos < fileLength && !packetComplete) {
      final page = await _readOggPage(raf, pos, fileLength);
      if (page == null) break;
      pos = page.nextOffset;
      if (page.serial != page0.serial) continue;

      var segDataOffset = 0;
      for (final segLen in page.segmentSizes) {
        if (segDataOffset + segLen <= page.payload.length) {
          commentPacket.add(
            page.payload.sublist(segDataOffset, segDataOffset + segLen),
          );
        }
        segDataOffset += segLen;
        if (segLen < 255) {
          packetComplete = true;
          break;
        }
      }
    }

    final commentBytes = commentPacket.toBytes();
    int headerOffset;
    if (commentBytes.length >= 8 && _ascii(commentBytes, 0, 8) == 'OpusTags') {
      headerOffset = 8;
    } else if (commentBytes.length >= 7 &&
        commentBytes[0] == 0x03 &&
        _ascii(commentBytes, 1, 6) == 'vorbis') {
      headerOffset = 7;
    } else {
      return null;
    }

    // Estimate startGranule from the first audio page for Opus streams.
    var startGranule = math.max(0, page0.granulePosition);
    if (isOpus && pos < fileLength) {
      final audioPage = await _readOggPage(raf, pos, fileLength);
      if (audioPage != null &&
          audioPage.serial == page0.serial &&
          audioPage.granulePosition > 0 &&
          (audioPage.headerType & 0x04) == 0) {
        final pageSamples = _opusPageSamples(audioPage);
        startGranule = math.max(0, audioPage.granulePosition - pageSamples);
      }
    }

    final tags = <String, List<String>>{};
    Uint8List? coverBytes;
    String? coverMime;

    _parseVorbisCommentBlock(
      commentBytes,
      headerOffset,
      includeCover: includeCover,
      onTag: (key, value) {
        tags.putIfAbsent(key, () => <String>[]).add(value);
      },
      onCover: (bytes, mime) {
        coverBytes ??= bytes;
        coverMime ??= mime;
      },
    );

    final chapters = _chaptersFromVorbisTags(tags);
    final tagDuration = _parseVorbisDuration(tags['DURATION']?.firstOrNull);

    return _OggParsedData(
      streamSerial: page0.serial,
      sampleRate: sampleRate,
      bitrate: bitrate,
      granuleRate: granuleRate,
      startGranule: startGranule,
      preSkip: preSkip,
      tagDuration: tagDuration,
      tags: tags,
      coverBytes: coverBytes,
      coverMimeType: coverMime,
      chapters: chapters,
    );
  }

  static Future<int?> _findLastOggGranule(
    ByteSource raf,
    int fileLength,
    int targetSerial,
  ) async {
    const tailWindow = 256 * 1024;
    final start = math.max(0, fileLength - tailWindow);
    final tail = await _readAt(raf, start, fileLength - start);
    int? lastGranule;
    var i = 0;
    while (i + 27 <= tail.length) {
      if (tail[i] == 0x4F &&
          tail[i + 1] == 0x67 &&
          tail[i + 2] == 0x67 &&
          tail[i + 3] == 0x53 &&
          tail[i + 4] == 0) {
        final serial = _u32LE(tail, i + 14);
        if (serial == targetSerial) {
          final granule = _i64LE(tail, i + 6);
          if (granule >= 0) {
            lastGranule = granule;
          }
        }
        final numSeg = tail[i + 26];
        if (i + 27 + numSeg <= tail.length) {
          var bodyLen = 0;
          for (var s = 0; s < numSeg; s++) {
            bodyLen += tail[i + 27 + s];
          }
          i += 27 + numSeg + bodyLen;
          continue;
        }
      }
      i++;
    }
    return lastGranule;
  }

  static Future<_OggPage?> _readOggPage(
    ByteSource raf,
    int pos,
    int fileLength,
  ) async {
    if (pos + 27 > fileLength) return null;
    final header = await _readAt(raf, pos, 27);
    if (header.length < 27 ||
        _ascii(header, 0, 4) != 'OggS' ||
        header[4] != 0) {
      return null;
    }
    final headerType = header[5];
    final granule = _i64LE(header, 6);
    final serial = _u32LE(header, 14);
    final numSegments = header[26];
    if (pos + 27 + numSegments > fileLength) return null;
    final segSizes = await _readAt(raf, pos + 27, numSegments);
    var bodyLen = 0;
    for (final s in segSizes) {
      bodyLen += s;
    }
    final bodyStart = pos + 27 + numSegments;
    if (bodyStart + bodyLen > fileLength) return null;
    final payload = await _readAt(raf, bodyStart, bodyLen);
    return _OggPage(
      headerType: headerType,
      granulePosition: granule,
      serial: serial,
      segmentSizes: segSizes,
      payload: payload,
      nextOffset: bodyStart + bodyLen,
    );
  }

  static int _opusPageSamples(_OggPage page) {
    var samples = 0;
    var packetStart = 0;
    var packetLen = 0;
    for (final seg in page.segmentSizes) {
      packetLen += seg;
      if (seg < 255) {
        if (packetLen > 0 && packetStart < page.payload.length) {
          samples += _opusPacketSamples(
            page.payload,
            packetStart,
            math.min(packetLen, page.payload.length - packetStart),
          );
        }
        packetStart += packetLen;
        packetLen = 0;
      }
    }
    return samples;
  }

  static int _opusPacketSamples(Uint8List buf, int offset, int length) {
    if (length <= 0) return 0;
    final toc = buf[offset];
    final config = toc >> 3;
    final int frameSamples;
    if (config < 12) {
      frameSamples = const <int>[480, 960, 1920, 2880][config % 4];
    } else if (config < 16) {
      frameSamples = const <int>[480, 960][config % 2];
    } else {
      frameSamples = const <int>[120, 240, 480, 960][config % 4];
    }
    final code = toc & 0x03;
    final int frameCount;
    if (code == 0) {
      frameCount = 1;
    } else if (code < 3) {
      frameCount = 2;
    } else {
      frameCount = length > 1 ? (buf[offset + 1] & 0x3F) : 0;
    }
    return frameSamples * frameCount;
  }

  // ---------------------------------------------------------------------------
  // FLAC (`fLaC`)
  // ---------------------------------------------------------------------------

  static Future<List<AudiobookChapter>> _extractFlacChapters(
    ByteSource raf,
    int fileLength,
  ) async {
    var pos = 4;
    var sampleRate = 44100;
    List<AudiobookChapter> vorbisChapters = const [];
    List<AudiobookChapter> cueChapters = const [];

    while (pos + 4 <= fileLength) {
      final header = await _readAt(raf, pos, 4);
      if (header.length < 4) break;
      final isLast = (header[0] & 0x80) != 0;
      final type = header[0] & 0x7F;
      final length = (header[1] << 16) | (header[2] << 8) | header[3];
      pos += 4;
      if (pos + length > fileLength) break;

      if (type == 0 && length >= 18) {
        final streamInfo = await _readAt(raf, pos, 18);
        final sr =
            (streamInfo[10] << 12) |
            (streamInfo[11] << 4) |
            ((streamInfo[12] >> 4) & 0x0F);
        if (sr > 0) sampleRate = sr;
      } else if (type == 4) {
        final block = await _readAt(raf, pos, length);
        final tags = <String, List<String>>{};
        _parseVorbisCommentBlock(
          block,
          0,
          includeCover: false,
          onTag: (key, value) {
            tags.putIfAbsent(key, () => <String>[]).add(value);
          },
        );
        vorbisChapters = _chaptersFromVorbisTags(tags);
      } else if (type == 5) {
        final block = await _readAt(raf, pos, length);
        cueChapters = _parseFlacCueSheetBlock(block, sampleRate);
      }

      pos += length;
      if (isLast) break;
    }

    return vorbisChapters.isNotEmpty ? vorbisChapters : cueChapters;
  }

  static List<AudiobookChapter> _parseFlacCueSheetBlock(
    Uint8List data,
    int sampleRate,
  ) {
    // 128 bytes catalog + 8 bytes lead-in + 1 byte flags + 258 reserved = 395.
    if (data.length < 396 || sampleRate <= 0) return const [];
    final trackCount = data[395];
    var off = 396;
    final out = <AudiobookChapter>[];
    for (var i = 0; i < trackCount; i++) {
      if (off + 36 > data.length) break;
      final sampleOffset = _u64(data, off);
      final trackNumber = data[off + 8];
      final numIndexPoints = data[off + 35];
      off += 36 + numIndexPoints * 12;
      // Lead-out track uses 170 (CD) or 255 (non-CD).
      if (trackNumber == 170 || trackNumber == 255) continue;
      final startUs = (sampleOffset * 1000000 / sampleRate).round();
      out.add(
        AudiobookChapter(
          start: Duration(microseconds: startUs),
          title: 'Chapter $trackNumber',
        ),
      );
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Shared VorbisComment + CUESHEET parsers
  // ---------------------------------------------------------------------------

  static void _parseVorbisCommentBlock(
    Uint8List data,
    int startOffset, {
    required bool includeCover,
    required void Function(String key, String value) onTag,
    void Function(Uint8List bytes, String mime)? onCover,
  }) {
    var off = startOffset;
    if (off + 4 > data.length) return;
    final vendorLen = _u32LE(data, off);
    off += 4 + vendorLen;
    if (off + 4 > data.length) return;
    final count = _u32LE(data, off);
    off += 4;

    for (var i = 0; i < count; i++) {
      if (off + 4 > data.length) break;
      final len = _u32LE(data, off);
      off += 4;
      if (len < 0 || off + len > data.length) break;

      final eqIdx = data.indexOf(0x3D, off);
      if (eqIdx > off && eqIdx < off + len) {
        final key = utf8
            .decode(data.sublist(off, eqIdx), allowMalformed: true)
            .trim()
            .toUpperCase();
        final valueSlice = data.sublist(eqIdx + 1, off + len);
        if (key == 'METADATA_BLOCK_PICTURE') {
          if (includeCover && onCover != null) {
            final decoded = _decodeFlacPictureTag(valueSlice);
            if (decoded != null) {
              onCover(decoded.$1, decoded.$2);
            }
          }
        } else {
          final value = utf8.decode(valueSlice, allowMalformed: true);
          onTag(key, value);
        }
      }

      off += len;
    }
  }

  static (Uint8List, String)? _decodeFlacPictureTag(Uint8List base64Bytes) {
    try {
      final b64Str = ascii.decode(base64Bytes, allowInvalid: true).trim();
      final raw = base64Decode(base64.normalize(b64Str));
      if (raw.length < 32) return null;
      var off = 4; // skip pictureType
      final mimeLen = _u32(raw, off);
      off += 4;
      if (off + mimeLen + 4 > raw.length) return null;
      final mime = ascii.decode(
        raw.sublist(off, off + mimeLen),
        allowInvalid: true,
      );
      off += mimeLen;
      final descLen = _u32(raw, off);
      off += 4 + descLen + 16; // skip description + width/height/depth/colors
      if (off + 4 > raw.length) return null;
      final dataLen = _u32(raw, off);
      off += 4;
      if (off + dataLen > raw.length) return null;
      return (raw.sublist(off, off + dataLen), mime);
    } catch (_) {
      return null;
    }
  }

  static final _vorbisChapterTimePattern = RegExp(r'^CHAPTER(\d+)$');
  static final _vorbisChapterNamePattern = RegExp(
    r'^CHAPTER(\d+)(?:NAME|TITLE)$',
  );

  static List<AudiobookChapter> _chaptersFromVorbisTags(
    Map<String, List<String>> tags,
  ) {
    final timesByRawId = <String, Duration>{};
    final timesByIntId = <int, Duration>{};
    final namesByRawId = <String, String>{};
    final namesByIntId = <int, String>{};

    for (final entry in tags.entries) {
      final key = entry.key.toUpperCase();
      final val = entry.value.firstOrNull;
      if (val == null) continue;

      final timeMatch = _vorbisChapterTimePattern.firstMatch(key);
      if (timeMatch != null) {
        final rawId = timeMatch.group(1)!;
        final parsed = _parseTimestamp(val);
        if (parsed != null) {
          timesByRawId[rawId] = parsed;
          final intId = int.tryParse(rawId);
          if (intId != null) timesByIntId[intId] = parsed;
        }
        continue;
      }

      final nameMatch = _vorbisChapterNamePattern.firstMatch(key);
      if (nameMatch != null) {
        final rawId = nameMatch.group(1)!;
        final cleaned = _cleanText(val);
        if (cleaned != null) {
          namesByRawId[rawId] = cleaned;
          final intId = int.tryParse(rawId);
          if (intId != null) namesByIntId[intId] = cleaned;
        }
      }
    }

    if (timesByRawId.isNotEmpty) {
      final entries = timesByRawId.entries.toList()
        ..sort((a, b) => a.value.compareTo(b.value));
      final chapters = <AudiobookChapter>[];
      for (var i = 0; i < entries.length; i++) {
        final rawId = entries[i].key;
        final intId = int.tryParse(rawId);
        final title =
            namesByRawId[rawId] ??
            (intId != null ? namesByIntId[intId] : null) ??
            'Chapter ${i + 1}';
        chapters.add(AudiobookChapter(start: entries[i].value, title: title));
      }
      return chapters;
    }

    final cueText = tags['CUESHEET']?.firstOrNull;
    if (cueText != null && cueText.trim().isNotEmpty) {
      return _parseCueText(cueText);
    }
    return const [];
  }

  static Duration? _parseVorbisDuration(String? raw) {
    if (raw == null) return null;
    return _parseTimestamp(raw);
  }

  static Duration? _parseTimestamp(String raw) {
    final s = raw.trim().replaceAll(',', '.');
    if (s.isEmpty) return null;

    final parts = s.split(':');
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final sec = double.tryParse(parts[2]);
      if (h == null || m == null || sec == null) return null;
      return Duration(
        microseconds: ((h * 3600 + m * 60 + sec) * 1000000).round(),
      );
    }
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]);
      final sec = double.tryParse(parts[1]);
      if (m == null || sec == null) return null;
      return Duration(microseconds: ((m * 60 + sec) * 1000000).round());
    }
    final sec = double.tryParse(s);
    if (sec != null) {
      return Duration(microseconds: (sec * 1000000).round());
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // MP3 / ID3v2 (`CHAP` frames)
  // ---------------------------------------------------------------------------

  static Future<List<AudiobookChapter>> _extractId3Chapters(
    ByteSource raf,
    int fileLength,
  ) async {
    if (fileLength < 10) return const [];
    final header = await _readAt(raf, 0, 10);
    if (_ascii(header, 0, 3) != 'ID3') return const [];
    final majorVersion = header[3];
    if (majorVersion < 3 || majorVersion > 4) return const [];
    final tagFlags = header[5];
    final tagSize =
        ((header[6] & 0x7F) << 21) |
        ((header[7] & 0x7F) << 14) |
        ((header[8] & 0x7F) << 7) |
        (header[9] & 0x7F);
    if (tagSize <= 0) return const [];

    final tagEnd = math.min(10 + tagSize, fileLength);
    final unsyncAll = (tagFlags & 0x80) != 0;
    final hasExtHeader = (tagFlags & 0x40) != 0;

    if (unsyncAll) {
      final rawTag = await _readAt(raf, 10, tagEnd - 10);
      final decoded = _removeId3Unsync(rawTag);
      var off = 0;
      if (hasExtHeader && decoded.length >= 4) {
        final extSize = majorVersion == 4
            ? _syncSafe32(decoded, 0)
            : 4 + _u32(decoded, 0);
        off = math.min(extSize, decoded.length);
      }
      return _scanId3FramesFromMemory(decoded, off, majorVersion == 4);
    }

    var pos = 10;
    if (hasExtHeader && pos + 4 <= tagEnd) {
      final extHead = await _readAt(raf, pos, 4);
      final extSize = majorVersion == 4
          ? _syncSafe32(extHead, 0)
          : 4 + _u32(extHead, 0);
      pos += extSize;
    }

    final chapters = <AudiobookChapter>[];
    while (pos + 10 <= tagEnd) {
      final fHead = await _readAt(raf, pos, 10);
      if (fHead.length < 10 || fHead.every((b) => b == 0)) break;
      final frameId = _ascii(fHead, 0, 4);
      if (!_isValidId3FrameId(frameId)) break;
      final frameSize = majorVersion == 4
          ? _syncSafe32(fHead, 4)
          : _u32(fHead, 4);
      final frameFlags = fHead[9];
      pos += 10;
      if (frameSize <= 0 || pos + frameSize > tagEnd) break;

      if (frameId == 'CHAP') {
        final payload = await _readAt(raf, pos, frameSize);
        final chapter = _parseId3ChapPayload(
          payload,
          isV4: majorVersion == 4,
          frameFlags: frameFlags,
          fallbackIndex: chapters.length,
        );
        if (chapter != null) chapters.add(chapter);
      }

      pos += frameSize;
    }

    return chapters;
  }

  static List<AudiobookChapter> _scanId3FramesFromMemory(
    Uint8List tagBytes,
    int startOffset,
    bool isV4,
  ) {
    final chapters = <AudiobookChapter>[];
    var pos = startOffset;
    while (pos + 10 <= tagBytes.length) {
      if (tagBytes.sublist(pos, pos + 10).every((b) => b == 0)) break;
      final frameId = _ascii(tagBytes, pos, 4);
      if (!_isValidId3FrameId(frameId)) break;
      final frameSize = isV4
          ? _syncSafe32(tagBytes, pos + 4)
          : _u32(tagBytes, pos + 4);
      final frameFlags = tagBytes[pos + 9];
      pos += 10;
      if (frameSize <= 0 || pos + frameSize > tagBytes.length) break;
      if (frameId == 'CHAP') {
        final payload = tagBytes.sublist(pos, pos + frameSize);
        final chapter = _parseId3ChapPayload(
          payload,
          isV4: isV4,
          frameFlags: frameFlags,
          fallbackIndex: chapters.length,
        );
        if (chapter != null) chapters.add(chapter);
      }
      pos += frameSize;
    }
    return chapters;
  }

  static AudiobookChapter? _parseId3ChapPayload(
    Uint8List rawPayload, {
    required bool isV4,
    required int frameFlags,
    required int fallbackIndex,
  }) {
    var payload = rawPayload;
    var off = 0;
    if (isV4) {
      // Data length indicator adds 4 syncsafe bytes at start of payload.
      if ((frameFlags & 0x01) != 0 && payload.length >= 4) {
        off += 4;
      }
      if ((frameFlags & 0x02) != 0) {
        payload = _removeId3Unsync(payload.sublist(off));
        off = 0;
      }
    }

    final nulIdx = payload.indexOf(0, off);
    if (nulIdx < 0) return null;
    off = nulIdx + 1;
    // 4B start_time + 4B end_time + 4B start_offset + 4B end_offset = 16 bytes.
    if (off + 16 > payload.length) return null;
    final startTimeMs = _u32(payload, off);
    off += 16;

    String? tit2;
    String? tit3;
    while (off + 10 <= payload.length) {
      final subHead = payload.sublist(off, off + 10);
      if (subHead.every((b) => b == 0)) break;
      final subId = _ascii(subHead, 0, 4);
      if (!_isValidId3FrameId(subId)) break;
      final subSize = isV4 ? _syncSafe32(subHead, 4) : _u32(subHead, 4);
      off += 10;
      if (subSize <= 0 || off + subSize > payload.length) break;
      if (subId == 'TIT2' && tit2 == null) {
        tit2 = _cleanText(
          _decodeId3TextFrame(payload.sublist(off, off + subSize)),
        );
      } else if (subId == 'TIT3' && tit3 == null) {
        tit3 = _cleanText(
          _decodeId3TextFrame(payload.sublist(off, off + subSize)),
        );
      }
      off += subSize;
    }

    final title = tit2 ?? tit3 ?? 'Chapter ${fallbackIndex + 1}';
    return AudiobookChapter(
      start: Duration(milliseconds: startTimeMs),
      title: title,
    );
  }

  static String _decodeId3TextFrame(Uint8List data) {
    if (data.isEmpty) return '';
    final encoding = data[0];
    final body = data.sublist(1);
    switch (encoding) {
      case 0: // ISO-8859-1
        final nul = body.indexOf(0);
        return latin1.decode(nul >= 0 ? body.sublist(0, nul) : body);
      case 1: // UTF-16 with BOM
        return _decodeUtf16WithOptionalBom(body, littleEndianDefault: true);
      case 2: // UTF-16BE without BOM
        return _decodeUtf16Bytes(body, littleEndian: false);
      case 3: // UTF-8
        final nul = body.indexOf(0);
        return utf8.decode(
          nul >= 0 ? body.sublist(0, nul) : body,
          allowMalformed: true,
        );
      default:
        return _decodeBestText(body);
    }
  }

  static Uint8List _removeId3Unsync(Uint8List data) {
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < data.length; i++) {
      out.addByte(data[i]);
      if (data[i] == 0xFF && i + 1 < data.length && data[i + 1] == 0x00) {
        i++;
      }
    }
    return out.toBytes();
  }

  static bool _isValidId3FrameId(String id) {
    if (id.length != 4) return false;
    for (final unit in id.codeUnits) {
      final isUpper = unit >= 0x41 && unit <= 0x5A;
      final isDigit = unit >= 0x30 && unit <= 0x39;
      if (!isUpper && !isDigit) return false;
    }
    return true;
  }

  // ---------------------------------------------------------------------------
  // WebM / Matroska (`1A 45 DF A3`)
  // ---------------------------------------------------------------------------

  static const int _ebmlSegment = 0x18538067;
  static const int _ebmlChapters = 0x1043A770;
  static const int _ebmlEditionEntry = 0x45B9;
  static const int _ebmlChapterAtom = 0xB6;
  static const int _ebmlChapterTimeStart = 0x91;
  static const int _ebmlChapterFlagHidden = 0x98;
  static const int _ebmlChapterDisplay = 0x80;
  static const int _ebmlChapString = 0x85;

  static Future<List<AudiobookChapter>> _extractMatroskaChapters(
    ByteSource raf,
    int fileLength,
  ) async {
    final ebml = await _readEbmlHeaderRaf(raf, 0, fileLength);
    if (ebml == null) return const [];
    var pos = ebml.end;
    while (pos < fileLength) {
      final seg = await _readEbmlHeaderRaf(raf, pos, fileLength);
      if (seg == null) break;
      if (seg.id == _ebmlSegment) {
        var childPos = seg.dataStart;
        while (childPos < seg.end) {
          final child = await _readEbmlHeaderRaf(raf, childPos, seg.end);
          if (child == null) break;
          if (child.id == _ebmlChapters) {
            final payload = await _readAt(
              raf,
              child.dataStart,
              child.end - child.dataStart,
            );
            return _parseMatroskaChaptersPayload(payload);
          }
          childPos = child.end;
        }
        return const [];
      }
      pos = seg.end;
    }
    return const [];
  }

  static List<AudiobookChapter> _parseMatroskaChaptersPayload(Uint8List buf) {
    final chapters = <AudiobookChapter>[];

    void parseAtom(int start, int end) {
      int? timeStartNs;
      var hidden = false;
      String? title;

      var pos = start;
      while (pos < end) {
        final el = _readEbmlHeaderMem(buf, pos, end);
        if (el == null) break;
        switch (el.id) {
          case _ebmlChapterTimeStart:
            timeStartNs = _readBigEndianUint(buf, el.dataStart, el.end);
          case _ebmlChapterFlagHidden:
            hidden = _readBigEndianUint(buf, el.dataStart, el.end) != 0;
          case _ebmlChapterDisplay:
            var dPos = el.dataStart;
            while (dPos < el.end) {
              final dEl = _readEbmlHeaderMem(buf, dPos, el.end);
              if (dEl == null) break;
              if (dEl.id == _ebmlChapString) {
                title ??= _cleanText(
                  utf8.decode(
                    buf.sublist(dEl.dataStart, dEl.end),
                    allowMalformed: true,
                  ),
                );
              }
              dPos = dEl.end;
            }
          case _ebmlChapterAtom:
            parseAtom(el.dataStart, el.end);
        }
        pos = el.end;
      }

      if (!hidden && timeStartNs != null) {
        chapters.add(
          AudiobookChapter(
            start: Duration(microseconds: timeStartNs ~/ 1000),
            title: title ?? 'Chapter ${chapters.length + 1}',
          ),
        );
      }
    }

    var pos = 0;
    while (pos < buf.length) {
      final el = _readEbmlHeaderMem(buf, pos, buf.length);
      if (el == null) break;
      if (el.id == _ebmlEditionEntry) {
        var ePos = el.dataStart;
        while (ePos < el.end) {
          final eEl = _readEbmlHeaderMem(buf, ePos, el.end);
          if (eEl == null) break;
          if (eEl.id == _ebmlChapterAtom) {
            parseAtom(eEl.dataStart, eEl.end);
          }
          ePos = eEl.end;
        }
      }
      pos = el.end;
    }

    return chapters;
  }

  static Future<_EbmlHeader?> _readEbmlHeaderRaf(
    ByteSource raf,
    int pos,
    int limit,
  ) async {
    if (pos >= limit) return null;
    final probe = await _readAt(raf, pos, math.min(12, limit - pos));
    return _readEbmlHeaderMem(
      probe,
      0,
      probe.length,
      baseOffset: pos,
      limit: limit,
    );
  }

  static _EbmlHeader? _readEbmlHeaderMem(
    Uint8List buf,
    int pos,
    int memLimit, {
    int baseOffset = 0,
    int? limit,
  }) {
    final maxEnd = limit ?? (baseOffset + memLimit);
    if (pos >= memLimit) return null;
    final firstIdByte = buf[pos];
    if (firstIdByte == 0) return null;
    final idLen = _vintLength(firstIdByte);
    if (idLen == null || idLen > 4 || pos + idLen > memLimit) return null;
    var id = 0;
    for (var i = 0; i < idLen; i++) {
      id = (id << 8) | buf[pos + i];
    }

    final sizePos = pos + idLen;
    if (sizePos >= memLimit) return null;
    final firstSizeByte = buf[sizePos];
    final sizeLen = _vintLength(firstSizeByte);
    if (sizeLen == null || sizeLen > 8 || sizePos + sizeLen > memLimit) {
      return null;
    }
    final mask = 0xFF >> sizeLen;
    var size = firstSizeByte & mask;
    var allOnes = size == mask;
    for (var i = 1; i < sizeLen; i++) {
      final b = buf[sizePos + i];
      size = (size << 8) | b;
      if (b != 0xFF) allOnes = false;
    }

    final dataStart = baseOffset + sizePos + sizeLen;
    final end = allOnes ? maxEnd : math.min(dataStart + size, maxEnd);
    if (end < dataStart) return null;
    return _EbmlHeader(id: id, dataStart: dataStart, end: end);
  }

  static int? _vintLength(int firstByte) {
    if (firstByte == 0) return null;
    var mask = 0x80;
    for (var len = 1; len <= 8; len++) {
      if ((firstByte & mask) != 0) return len;
      mask >>= 1;
    }
    return null;
  }

  static int _readBigEndianUint(Uint8List buf, int start, int end) {
    var val = 0;
    for (var i = start; i < end; i++) {
      val = (val << 8) | buf[i];
    }
    return val;
  }

  // ---------------------------------------------------------------------------
  // CUE Sheet (embedded VorbisComment `CUESHEET` or adjacent `.cue` sidecar)
  // ---------------------------------------------------------------------------

  static Future<List<AudiobookChapter>> _extractSidecarCueChapters(
    File audioFile,
  ) async {
    final dir = audioFile.parent.path;
    final baseNoExt = p.basenameWithoutExtension(audioFile.path);
    final candidates = [
      File(p.join(dir, '$baseNoExt.cue')),
      File('${audioFile.path}.cue'),
    ];
    for (final cueFile in candidates) {
      if (!cueFile.existsSync()) continue;
      try {
        final content = await cueFile.readAsString();
        final parsed = _parseCueText(content);
        if (parsed.isNotEmpty) return parsed;
      } catch (_) {
        // Ignore malformed sidecar files.
      }
    }
    return const [];
  }

  static final _cueTrackRe = RegExp(
    r'^\s*TRACK\s+(\d+)\s+AUDIO\b',
    caseSensitive: false,
  );
  static final _cueTitleRe = RegExp(
    r'^\s*TITLE\s+"?([^"\r\n]+)"?\s*$',
    caseSensitive: false,
  );
  static final _cueIndex01Re = RegExp(
    r'^\s*INDEX\s+01\s+(\d+):(\d{2}):(\d{2})\b',
    caseSensitive: false,
  );

  static List<AudiobookChapter> _parseCueText(String cueContent) {
    final chapters = <AudiobookChapter>[];
    int? currentTrack;
    String? currentTitle;

    for (final rawLine in const LineSplitter().convert(cueContent)) {
      final trackMatch = _cueTrackRe.firstMatch(rawLine);
      if (trackMatch != null) {
        currentTrack = int.tryParse(trackMatch.group(1)!);
        currentTitle = null;
        continue;
      }
      if (currentTrack == null) continue;

      final titleMatch = _cueTitleRe.firstMatch(rawLine);
      if (titleMatch != null) {
        currentTitle = _cleanText(titleMatch.group(1));
        continue;
      }

      final indexMatch = _cueIndex01Re.firstMatch(rawLine);
      if (indexMatch != null) {
        final minutes = int.tryParse(indexMatch.group(1)!) ?? 0;
        final seconds = int.tryParse(indexMatch.group(2)!) ?? 0;
        final frames = int.tryParse(indexMatch.group(3)!) ?? 0;
        final ms =
            (minutes * 60 + seconds) * 1000 + (frames * 1000 / 75).round();
        chapters.add(
          AudiobookChapter(
            start: Duration(milliseconds: ms),
            title: currentTitle ?? 'Chapter $currentTrack',
          ),
        );
      }
    }
    return chapters;
  }

  // ---------------------------------------------------------------------------
  // Low-level binary and text helpers
  // ---------------------------------------------------------------------------

  static Future<Uint8List> _readAt(
    ByteSource raf,
    int offset,
    int length,
  ) async {
    if (length <= 0) return Uint8List(0);
    return raf.read(offset, length);
  }

  static String _ascii(Uint8List bytes, int offset, int length) {
    if (offset < 0 || offset + length > bytes.length) return '';
    return String.fromCharCodes(bytes, offset, offset + length);
  }

  static int _u32(Uint8List bytes, int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];

  static int _u64(Uint8List bytes, int offset) =>
      ByteData.sublistView(bytes, offset, offset + 8).getUint64(0);

  static int _u32LE(Uint8List bytes, int offset) =>
      bytes[offset] |
      (bytes[offset + 1] << 8) |
      (bytes[offset + 2] << 16) |
      (bytes[offset + 3] << 24);

  static int _i64LE(Uint8List bytes, int offset) => ByteData.sublistView(
    bytes,
    offset,
    offset + 8,
  ).getInt64(0, Endian.little);

  static int _syncSafe32(Uint8List bytes, int offset) =>
      ((bytes[offset] & 0x7F) << 21) |
      ((bytes[offset + 1] & 0x7F) << 14) |
      ((bytes[offset + 2] & 0x7F) << 7) |
      (bytes[offset + 3] & 0x7F);

  static String _decodeBestText(Uint8List bytes) {
    if (bytes.isEmpty) return '';
    if (bytes.length >= 2) {
      if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
        return _decodeUtf16Bytes(bytes.sublist(2), littleEndian: false);
      }
      if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
        return _decodeUtf16Bytes(bytes.sublist(2), littleEndian: true);
      }
    }
    try {
      return utf8.decode(bytes).replaceAll('\u0000', '').trim();
    } catch (_) {
      return latin1.decode(bytes).replaceAll('\u0000', '').trim();
    }
  }

  static String _decodeUtf16WithOptionalBom(
    Uint8List bytes, {
    required bool littleEndianDefault,
  }) {
    if (bytes.length >= 2) {
      if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
        return _decodeUtf16Bytes(bytes.sublist(2), littleEndian: false);
      }
      if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
        return _decodeUtf16Bytes(bytes.sublist(2), littleEndian: true);
      }
    }
    return _decodeUtf16Bytes(bytes, littleEndian: littleEndianDefault);
  }

  static String _decodeUtf16Bytes(
    Uint8List bytes, {
    required bool littleEndian,
  }) {
    final codeUnits = <int>[];
    for (var i = 0; i + 1 < bytes.length; i += 2) {
      final unit = littleEndian
          ? (bytes[i] | (bytes[i + 1] << 8))
          : ((bytes[i] << 8) | bytes[i + 1]);
      if (unit == 0) break;
      codeUnits.add(unit);
    }
    return String.fromCharCodes(codeUnits).trim();
  }

  static String? _cleanText(String? value) {
    if (value == null) return null;
    final trimmed = value.replaceAll('\u0000', '').trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static int? _parseYear(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final match = RegExp(r'\b(\d{4})\b').firstMatch(raw);
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    return (year != null && year > 0) ? year : null;
  }
}

class _Mp4BoxHeader {
  const _Mp4BoxHeader({
    required this.start,
    required this.headerSize,
    required this.size,
    required this.type,
  });

  final int start;
  final int headerSize;
  final int size;
  final String type;

  int get payloadStart => start + headerSize;
  int get payloadSize => size - headerSize;
  int get end => start + size;
}

class _ElstEntry {
  const _ElstEntry({required this.segmentDuration, required this.mediaTime});

  final int segmentDuration;
  final int mediaTime;
}

class _Mp4TrackData {
  int? trackId;
  String? handlerType;
  int mediaTimescale = 0;
  final List<int> chapTrackIds = [];
  final List<_ElstEntry> elstEntries = [];
  Uint8List? stts;
  Uint8List? stsz;
  Uint8List? stz2;
  Uint8List? stsc;
  Uint8List? stco;
  Uint8List? co64;

  bool get hasSampleTable =>
      stts != null &&
      (stsz != null || stz2 != null) &&
      stsc != null &&
      (stco != null || co64 != null);
}

class _OggPage {
  const _OggPage({
    required this.headerType,
    required this.granulePosition,
    required this.serial,
    required this.segmentSizes,
    required this.payload,
    required this.nextOffset,
  });

  final int headerType;
  final int granulePosition;
  final int serial;
  final Uint8List segmentSizes;
  final Uint8List payload;
  final int nextOffset;
}

class _OggParsedData {
  const _OggParsedData({
    required this.streamSerial,
    required this.sampleRate,
    required this.bitrate,
    required this.granuleRate,
    required this.startGranule,
    required this.preSkip,
    required this.tagDuration,
    required this.tags,
    required this.coverBytes,
    required this.coverMimeType,
    required this.chapters,
  });

  final int streamSerial;
  final int? sampleRate;
  final int? bitrate;
  final int? granuleRate;
  final int startGranule;
  final int preSkip;
  final Duration? tagDuration;
  final Map<String, List<String>> tags;
  final Uint8List? coverBytes;
  final String? coverMimeType;
  final List<AudiobookChapter> chapters;

  String? firstTag(String key) => tags[key]?.firstOrNull;
  List<String> allTags(String key) => tags[key] ?? const [];
}

class _EbmlHeader {
  const _EbmlHeader({
    required this.id,
    required this.dataStart,
    required this.end,
  });

  final int id;
  final int dataStart;
  final int end;
}

/// Bytes the chapter reader reads, by position: a file, or a file elsewhere
/// read in ranges.
abstract class ByteSource {
  Future<int> length();

  /// Up to [length] bytes from [offset]; fewer at the end.
  Future<Uint8List> read(int offset, int length);
}

/// A file on the phone, as a [ByteSource].
class FileByteSource implements ByteSource {
  FileByteSource._(this._raf);

  static Future<FileByteSource> open(File file) async =>
      FileByteSource._(await file.open(mode: FileMode.read));

  final RandomAccessFile _raf;

  @override
  Future<int> length() => _raf.length();

  @override
  Future<Uint8List> read(int offset, int length) async {
    await _raf.setPosition(offset);
    return _raf.read(length);
  }

  Future<void> close() => _raf.close();
}
