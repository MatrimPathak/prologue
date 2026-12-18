import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_extractor.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/drive_audio_service.dart';
import 'package:prologue/services/library_scanner_service.dart';
import 'package:prologue/services/metadata_service.dart';
import 'package:prologue/utils/duration_format.dart';
import 'package:prologue/widgets/book_cover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Builds a minimal valid ID3v2.3 file with TIT2, TPE1, TALB, TYER frames
/// followed by a short dummy MPEG frame header.
Uint8List _buildSyntheticMp3({
  required String title,
  required String artist,
  required String album,
  required String year,
}) {
  final frames = BytesBuilder();

  void addTextFrame(String id, String value) {
    final textBytes = utf8.encode(value);
    final payloadSize = 1 + textBytes.length; // 0x03 UTF-8 encoding byte
    frames.add(ascii.encode(id));
    frames.add([
      (payloadSize >> 24) & 0xFF,
      (payloadSize >> 16) & 0xFF,
      (payloadSize >> 8) & 0xFF,
      payloadSize & 0xFF,
    ]);
    frames.add([0x00, 0x00]); // flags
    frames.add([0x03]); // UTF-8
    frames.add(textBytes);
  }

  addTextFrame('TIT2', title);
  addTextFrame('TPE1', artist);
  addTextFrame('TALB', album);
  addTextFrame('TYER', year);

  final frameBytes = frames.toBytes();
  final size = frameBytes.length;
  // Syncsafe integer for ID3v2.3 header
  final header = <int>[
    0x49, 0x44, 0x33, // "ID3"
    0x03, 0x00, // v2.3.0
    0x00, // flags
    (size >> 21) & 0x7F,
    (size >> 14) & 0x7F,
    (size >> 7) & 0x7F,
    size & 0x7F,
  ];

  // Minimal MPEG1 Layer III frame header (0xFFFB9000) + padding
  final mpeg = Uint8List(417);
  mpeg[0] = 0xFF;
  mpeg[1] = 0xFB;
  mpeg[2] = 0x90;
  mpeg[3] = 0x00;

  final out = BytesBuilder()
    ..add(header)
    ..add(frameBytes)
    ..add(mpeg);
  return out.toBytes();
}

Uint8List _mp4Box(String type, List<int> payload) {
  final total = 8 + payload.length;
  final out = BytesBuilder()
    ..add([
      (total >> 24) & 0xFF,
      (total >> 16) & 0xFF,
      (total >> 8) & 0xFF,
      total & 0xFF,
    ])
    ..add(latin1.encode(type))
    ..add(payload);
  return out.toBytes();
}

Uint8List _u32Bytes(int v) => Uint8List.fromList([
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
]);

Uint8List _u32LeBytes(int v) => Uint8List.fromList([
  v & 0xFF,
  (v >> 8) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 24) & 0xFF,
]);

Uint8List _buildSyntheticM4bWithQuickTimeChap(List<(int, String)> chapters) {
  final ftyp = _mp4Box('ftyp', [
    ...ascii.encode('M4B '),
    0,
    0,
    0,
    0,
    ...ascii.encode('M4B '),
  ]);

  // Build chapter text samples inside `mdat`.
  final mdatPayload = BytesBuilder();
  final sampleSizes = <int>[];
  final relativeOffsets = <int>[];
  final encdTrailer = [
    0x00, 0x00, 0x00, 0x0C, // size = 12
    ...ascii.encode('encd'),
    0x00, 0x00, 0x01, 0x00,
  ];
  for (final (_, title) in chapters) {
    relativeOffsets.add(mdatPayload.length);
    final textBytes = utf8.encode(title);
    final sampleLen = 2 + textBytes.length + encdTrailer.length;
    mdatPayload.add([(textBytes.length >> 8) & 0xFF, textBytes.length & 0xFF]);
    mdatPayload.add(textBytes);
    mdatPayload.add(encdTrailer);
    sampleSizes.add(sampleLen);
  }
  final mdatStartOffset = ftyp.length + 8;
  final mdat = _mp4Box('mdat', mdatPayload.toBytes());

  // mvhd v0 with timescale 1000, duration 60000
  final mvhdPayload = Uint8List(100);
  mvhdPayload.setRange(12, 16, _u32Bytes(1000));
  mvhdPayload.setRange(16, 20, _u32Bytes(60000));
  final mvhd = _mp4Box('mvhd', mvhdPayload);

  // Audio track (id=1) referencing chapter track (id=2)
  final tkhd1 = Uint8List(84);
  tkhd1.setRange(12, 16, _u32Bytes(1));
  final hdlr1 = Uint8List(25);
  hdlr1.setRange(8, 12, ascii.encode('soun'));
  final audioTrack = _mp4Box('trak', [
    ..._mp4Box('tkhd', tkhd1),
    ..._mp4Box('tref', _mp4Box('chap', _u32Bytes(2))),
    ..._mp4Box('mdia', _mp4Box('hdlr', hdlr1)),
  ]);

  // Chapter text track (id=2, timescale=1000)
  final tkhd2 = Uint8List(84);
  tkhd2.setRange(12, 16, _u32Bytes(2));
  final mdhd2 = Uint8List(24);
  mdhd2.setRange(12, 16, _u32Bytes(1000));
  final hdlr2 = Uint8List(25);
  hdlr2.setRange(8, 12, ascii.encode('text'));

  final sttsPayload = BytesBuilder()
    ..add([0, 0, 0, 0])
    ..add(_u32Bytes(chapters.length));
  for (var i = 0; i < chapters.length; i++) {
    final startMs = chapters[i].$1;
    final nextMs = i + 1 < chapters.length
        ? chapters[i + 1].$1
        : startMs + 10000;
    sttsPayload
      ..add(_u32Bytes(1))
      ..add(_u32Bytes(nextMs - startMs));
  }

  final stszPayload = BytesBuilder()
    ..add([0, 0, 0, 0])
    ..add(_u32Bytes(0))
    ..add(_u32Bytes(sampleSizes.length));
  for (final sz in sampleSizes) {
    stszPayload.add(_u32Bytes(sz));
  }

  final stscPayload = BytesBuilder()
    ..add([0, 0, 0, 0])
    ..add(_u32Bytes(1))
    ..add(_u32Bytes(1))
    ..add(_u32Bytes(1))
    ..add(_u32Bytes(1));

  final stcoPayload = BytesBuilder()
    ..add([0, 0, 0, 0])
    ..add(_u32Bytes(relativeOffsets.length));
  for (final rel in relativeOffsets) {
    stcoPayload.add(_u32Bytes(mdatStartOffset + rel));
  }

  final stbl = _mp4Box('stbl', [
    ..._mp4Box('stts', sttsPayload.toBytes()),
    ..._mp4Box('stsz', stszPayload.toBytes()),
    ..._mp4Box('stsc', stscPayload.toBytes()),
    ..._mp4Box('stco', stcoPayload.toBytes()),
  ]);
  final textTrack = _mp4Box('trak', [
    ..._mp4Box('tkhd', tkhd2),
    ..._mp4Box('mdia', [
      ..._mp4Box('mdhd', mdhd2),
      ..._mp4Box('hdlr', hdlr2),
      ..._mp4Box('minf', stbl),
    ]),
  ]);

  // Minimal `udta -> meta -> ilst -> ©nam` so `audio_metadata_reader` also
  // reads the title cleanly while missing QuickTime `chap` chapters.
  final titleData = BytesBuilder()
    ..add(_u32Bytes(8 + 8 + utf8.encode('Book One').length))
    ..add(ascii.encode('data'))
    ..add([0, 0, 0, 1, 0, 0, 0, 0])
    ..add(utf8.encode('Book One'));
  final nam = _mp4Box('©nam', titleData.toBytes());
  final ilst = _mp4Box('ilst', nam);
  final meta = _mp4Box('meta', [0, 0, 0, 0, ...ilst]);
  final udta = _mp4Box('udta', meta);

  final moov = _mp4Box('moov', [...mvhd, ...audioTrack, ...textTrack, ...udta]);

  return Uint8List.fromList([...ftyp, ...mdat, ...moov]);
}

Uint8List _buildOggPage({
  required int headerType,
  required int granulePosition,
  required int serial,
  required int sequence,
  required Uint8List payload,
  bool continuedPacket = false,
}) {
  final segs = <int>[];
  var rem = payload.length;
  while (rem >= 255) {
    segs.add(255);
    rem -= 255;
  }
  if (!continuedPacket) {
    segs.add(rem);
  }
  final header = BytesBuilder()
    ..add(ascii.encode('OggS'))
    ..add([0, headerType]);
  final granBytes = Uint8List(8);
  ByteData.sublistView(granBytes).setInt64(0, granulePosition, Endian.little);
  header
    ..add(granBytes)
    ..add(_u32LeBytes(serial))
    ..add(_u32LeBytes(sequence))
    ..add([0, 0, 0, 0]) // CRC unused by our parser
    ..add([segs.length])
    ..add(segs)
    ..add(payload);
  return header.toBytes();
}

Uint8List _buildSyntheticOpus(
  List<String> comments, {
  bool splitCommentAcrossPages = false,
  int eosHeaderType = 0x04,
}) {
  // OpusHead: 19 bytes (48kHz, preSkip=312)
  final opusHead = Uint8List(19);
  opusHead.setRange(0, 8, ascii.encode('OpusHead'));
  opusHead[8] = 1; // version
  opusHead[9] = 2; // channels
  opusHead[10] = 0x38; // preSkip = 312 LE
  opusHead[11] = 0x01;
  opusHead.setRange(12, 16, _u32LeBytes(48000));

  final tagBuf = BytesBuilder()
    ..add(ascii.encode('OpusTags'))
    ..add(_u32LeBytes(4))
    ..add(ascii.encode('Lavf'))
    ..add(_u32LeBytes(comments.length));
  for (final c in comments) {
    final bytes = utf8.encode(c);
    tagBuf.add(_u32LeBytes(bytes.length));
    tagBuf.add(bytes);
  }
  final tagBytes = tagBuf.toBytes();

  final out = BytesBuilder()
    ..add(
      _buildOggPage(
        headerType: 0x02,
        granulePosition: 0,
        serial: 1,
        sequence: 0,
        payload: opusHead,
      ),
    );

  if (splitCommentAcrossPages && tagBytes.length > 255) {
    final splitLen = (tagBytes.length ~/ 255) * 255;
    final firstChunk = tagBytes.sublist(0, splitLen);
    final secondChunk = tagBytes.sublist(splitLen);
    out.add(
      _buildOggPage(
        headerType: 0x00,
        granulePosition: -1,
        serial: 1,
        sequence: 1,
        payload: firstChunk,
        continuedPacket: true,
      ),
    );
    out.add(
      _buildOggPage(
        headerType: 0x01,
        granulePosition: -1,
        serial: 1,
        sequence: 2,
        payload: secondChunk,
      ),
    );
  } else {
    out.add(
      _buildOggPage(
        headerType: 0x00,
        granulePosition: -1,
        serial: 1,
        sequence: 1,
        payload: tagBytes,
      ),
    );
  }

  // Final audio page with 10s (480000 + 312 preSkip samples at 48kHz)
  out.add(
    _buildOggPage(
      headerType: eosHeaderType,
      granulePosition: 480312,
      serial: 1,
      sequence: 3,
      payload: Uint8List.fromList([0x00, 0x01, 0x02]),
    ),
  );
  return out.toBytes();
}

Uint8List _buildSyntheticMp3WithChapters(List<(int, String)> chapters) {
  final frames = BytesBuilder();
  for (var i = 0; i < chapters.length; i++) {
    final (startMs, title) = chapters[i];
    final textBytes = utf8.encode(title);
    final tit2Payload = Uint8List.fromList([0x03, ...textBytes]);
    final tit2Frame = BytesBuilder()
      ..add(ascii.encode('TIT2'))
      ..add(_u32Bytes(tit2Payload.length))
      ..add([0, 0])
      ..add(tit2Payload);

    final chapPayload = BytesBuilder()
      ..add(ascii.encode('chp$i'))
      ..add([0])
      ..add(_u32Bytes(startMs))
      ..add(_u32Bytes(startMs + 60000))
      ..add(_u32Bytes(0xFFFFFFFF))
      ..add(_u32Bytes(0xFFFFFFFF))
      ..add(tit2Frame.toBytes());

    final chapBytes = chapPayload.toBytes();
    frames
      ..add(ascii.encode('CHAP'))
      ..add(_u32Bytes(chapBytes.length))
      ..add([0, 0])
      ..add(chapBytes);
  }

  final frameBytes = frames.toBytes();
  final size = frameBytes.length;
  final header = <int>[
    0x49,
    0x44,
    0x33,
    0x03,
    0x00,
    0x00,
    (size >> 21) & 0x7F,
    (size >> 14) & 0x7F,
    (size >> 7) & 0x7F,
    size & 0x7F,
  ];
  final mpeg = Uint8List(417)
    ..[0] = 0xFF
    ..[1] = 0xFB
    ..[2] = 0x90;
  return Uint8List.fromList([...header, ...frameBytes, ...mpeg]);
}

Uint8List _buildSyntheticFlacWithCueBlock(List<(int, int)> trackSamples) {
  // fLaC + STREAMINFO (sampleRate=44100) + last CUESHEET block
  final streamInfo = Uint8List(34);
  // Put sampleRate 44100 (0x0AC44) at bits 0..19 of bytes 10..12
  streamInfo[10] = (44100 >> 12) & 0xFF;
  streamInfo[11] = (44100 >> 4) & 0xFF;
  streamInfo[12] = (44100 & 0x0F) << 4;

  final cue = BytesBuilder()
    ..add(Uint8List(128 + 8 + 1 + 258))
    ..add([trackSamples.length]);
  for (final (trackNum, sampleOffset) in trackSamples) {
    final offBytes = Uint8List(8);
    ByteData.sublistView(offBytes).setUint64(0, sampleOffset);
    cue
      ..add(offBytes)
      ..add([trackNum])
      ..add(Uint8List(12 + 1 + 13))
      ..add([0]); // 0 index points
  }
  final cueBytes = cue.toBytes();

  return Uint8List.fromList([
    ...ascii.encode('fLaC'),
    0x00, 0x00, 0x00, 34, // STREAMINFO
    ...streamInfo,
    0x85, // isLast=1, type=5 (CUESHEET)
    (cueBytes.length >> 16) & 0xFF,
    (cueBytes.length >> 8) & 0xFF,
    cueBytes.length & 0xFF,
    ...cueBytes,
  ]);
}

Uint8List _buildSyntheticMatroskaWithChapters(List<(int, String)> chapters) {
  List<int> ebmlEl(int id, List<int> payload) {
    final idBytes = <int>[];
    var tmp = id;
    while (tmp > 0) {
      idBytes.insert(0, tmp & 0xFF);
      tmp >>= 8;
    }
    final len = payload.length;
    // 2-byte VINT size (0x4000 | len)
    return [...idBytes, 0x40 | ((len >> 8) & 0x3F), len & 0xFF, ...payload];
  }

  final atoms = <int>[];
  for (final (startMs, title) in chapters) {
    final ns = startMs * 1000000;
    final nsBytes = Uint8List(8);
    ByteData.sublistView(nsBytes).setUint64(0, ns);
    final display = ebmlEl(0x80, ebmlEl(0x85, utf8.encode(title)));
    atoms.addAll(ebmlEl(0xB6, [...ebmlEl(0x91, nsBytes), ...display]));
  }
  final edition = ebmlEl(0x45B9, atoms);
  final chaptersEl = ebmlEl(0x1043A770, edition);
  final segment = ebmlEl(0x18538067, chaptersEl);
  final ebmlHeader = ebmlEl(0x1A45DFA3, []);
  return Uint8List.fromList([...ebmlHeader, ...segment]);
}

class _RealHttp extends HttpOverrides {}

/// Serves [body] answering only range requests, as Drive does, and counts
/// the bytes it sends.
Future<(HttpServer, List<int>)> _rangeServer(
  Uint8List body, {
  bool ranges = true,
}) async {
  final sent = <int>[0];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) {
    final m = RegExp(r'bytes=(\d+)-(\d+)')
        .firstMatch(req.headers.value(HttpHeaders.rangeHeader) ?? '');
    if (m == null || !ranges) {
      req.response
        ..statusCode = HttpStatus.ok
        ..add(body)
        ..close();
      return;
    }
    final start = int.parse(m.group(1)!);
    final end = (int.parse(m.group(2)!) + 1).clamp(0, body.length);
    sent[0] += end - start;
    req.response
      ..statusCode = HttpStatus.partialContent
      ..headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-${end - 1}/${body.length}',
      )
      ..add(body.sublist(start, end))
      ..close();
  });
  return (server, sent);
}

void main() {
  group('AudiobookMetadataService', () {
    test('cleans filenames and validates extensions', () {
      expect(AudiobookMetadataService.isSupportedAudioFile('book.mp3'), isTrue);
      expect(AudiobookMetadataService.isSupportedAudioFile('book.M4B'), isTrue);
      expect(
        AudiobookMetadataService.isSupportedAudioFile('notes.txt'),
        isFalse,
      );

      expect(
        AudiobookMetadataService.cleanFileNameAsTitle(
          '/Audiobooks/project_hail_mary_(Unabridged).m4b',
        ),
        'project hail mary',
      );
    });

    test('extracts ID3 metadata from local track file', () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_meta_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final mp3File = File(p.join(tempDir.path, 'track01.mp3'));
      await mp3File.writeAsBytes(
        _buildSyntheticMp3(
          title: 'Dune',
          artist: 'Frank Herbert',
          album: 'Dune Chronicles',
          year: '1965',
        ),
      );

      final service = AudiobookMetadataService(
        coverCacheDirProvider: () async =>
            Directory(p.join(tempDir.path, 'covers')),
      );

      final book = await service.extractFromFile(mp3File);
      expect(book.title, 'Dune');
      expect(book.author, 'Frank Herbert');
      expect(book.album, 'Dune Chronicles');
      expect(book.year, 1965);
      expect(book.hasEmbeddedTitle, isTrue);
      expect(book.fileExtension, 'MP3');
    });

    test('extracts QuickTime chap track chapters from M4B', () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_m4b_chap_');
      addTearDown(() => tempDir.delete(recursive: true));

      final m4bFile = File(p.join(tempDir.path, 'dcc_book1.m4b'));
      await m4bFile.writeAsBytes(
        _buildSyntheticM4bWithQuickTimeChap([
          (0, 'Opening Credits'),
          (17321, 'Chapter 1'),
          (1258125, 'Part I - Chapter 2'),
        ]),
      );

      final service = AudiobookMetadataService(
        coverCacheDirProvider: () async =>
            Directory(p.join(tempDir.path, 'covers')),
      );
      final book = await service.extractFromFile(m4bFile);
      expect(book.title, 'Book One');
      expect(book.chapters, hasLength(3));
      expect(book.chapters[0].title, 'Opening Credits');
      expect(book.chapters[0].start, Duration.zero);
      expect(book.chapters[1].title, 'Chapter 1');
      expect(book.chapters[1].start, const Duration(milliseconds: 17321));
      expect(book.chapters[2].title, 'Part I - Chapter 2');
      expect(book.chapters[2].start, const Duration(milliseconds: 1258125));
    });

    test('extracts Opus VorbisComment chapters and recovers metadata when reader fails', () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_opus_chap_');
      addTearDown(() => tempDir.delete(recursive: true));

      final opusFile = File(p.join(tempDir.path, 'hp_opus.opus'));
      // Multi-page OpusTags + eosHeaderType=0x05 triggers audio_metadata_reader
      // failure, exercising both chapter extraction and OGG fallback recovery.
      await opusFile.writeAsBytes(
        _buildSyntheticOpus(
          [
            'TITLE=Half-Blood Prince',
            'ARTIST=J.K. Rowling',
            'ALBUM=Harry Potter',
            'DATE=2026',
            'DESCRIPTION=Long description ${'x' * 300}',
            'CHAPTER000=00:00:00.000',
            'CHAPTER000NAME=Opening Credits',
            'CHAPTER001=00:01:04.166',
            'CHAPTER001NAME=Chapter One: The Other Minister',
            'CHAPTER002=01:03:18.960',
            'CHAPTER002NAME=Chapter Two',
          ],
          splitCommentAcrossPages: true,
          eosHeaderType: 0x05,
        ),
      );

      final service = AudiobookMetadataService(
        coverCacheDirProvider: () async =>
            Directory(p.join(tempDir.path, 'covers')),
      );
      final book = await service.extractFromFile(opusFile);
      expect(book.title, 'Half-Blood Prince');
      expect(book.author, 'J.K. Rowling');
      expect(book.year, 2026);
      expect(book.duration, const Duration(seconds: 10));
      expect(book.chapters, hasLength(3));
      expect(book.chapters[0].title, 'Opening Credits');
      expect(book.chapters[0].start, Duration.zero);
      expect(book.chapters[1].title, 'Chapter One: The Other Minister');
      expect(
        book.chapters[1].start,
        const Duration(minutes: 1, seconds: 4, milliseconds: 166),
      );
      expect(book.chapters[2].title, 'Chapter Two');
      expect(
        book.chapters[2].start,
        const Duration(hours: 1, minutes: 3, seconds: 18, milliseconds: 960),
      );
    });

    test('extracts ID3v2 CHAP frames from MP3', () async {
      final tempDir = await Directory.systemTemp.createTemp('ab_mp3_chap_');
      addTearDown(() => tempDir.delete(recursive: true));

      final mp3File = File(p.join(tempDir.path, 'chapters.mp3'));
      await mp3File.writeAsBytes(
        _buildSyntheticMp3WithChapters([
          (0, 'Prologue'),
          (125000, 'Chapter 1'),
        ]),
      );

      final chapters = await ChapterExtractor.extractChapters(mp3File);
      expect(chapters, hasLength(2));
      expect(chapters[0].title, 'Prologue');
      expect(chapters[0].start, Duration.zero);
      expect(chapters[1].title, 'Chapter 1');
      expect(chapters[1].start, const Duration(seconds: 125));
    });

    test(
      'extracts FLAC CUESHEET, Matroska, and sidecar .cue chapters',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('ab_other_chap_');
        addTearDown(() => tempDir.delete(recursive: true));

        final flacFile = File(p.join(tempDir.path, 'book.flac'));
        await flacFile.writeAsBytes(
          _buildSyntheticFlacWithCueBlock([(1, 0), (2, 44100 * 30)]),
        );
        final flacChapters = await ChapterExtractor.extractChapters(flacFile);
        expect(flacChapters, hasLength(2));
        expect(flacChapters[0].title, 'Chapter 1');
        expect(flacChapters[1].start, const Duration(seconds: 30));

        final mkaFile = File(p.join(tempDir.path, 'book.mka'));
        await mkaFile.writeAsBytes(
          _buildSyntheticMatroskaWithChapters([
            (0, 'Intro'),
            (45000, 'Chapter 1'),
          ]),
        );
        final mkaChapters = await ChapterExtractor.extractChapters(mkaFile);
        expect(mkaChapters, hasLength(2));
        expect(mkaChapters[0].title, 'Intro');
        expect(mkaChapters[1].title, 'Chapter 1');
        expect(mkaChapters[1].start, const Duration(seconds: 45));

        final wavFile = File(p.join(tempDir.path, 'book.wav'));
        await wavFile.writeAsBytes(Uint8List(32));
        final cueFile = File(p.join(tempDir.path, 'book.cue'));
        await cueFile.writeAsString(
          'TRACK 01 AUDIO\n'
          '  TITLE "Opening"\n'
          '  INDEX 01 00:00:00\n'
          'TRACK 02 AUDIO\n'
          '  TITLE "Part One"\n'
          '  INDEX 01 02:30:00\n',
        );
        final cueChapters = await ChapterExtractor.extractChapters(wavFile);
        expect(cueChapters, hasLength(2));
        expect(cueChapters[0].title, 'Opening');
        expect(cueChapters[1].title, 'Part One');
        expect(cueChapters[1].start, const Duration(minutes: 2, seconds: 30));
      },
    );
  });

  group('LibraryScannerService', () {
    test(
      'treats each track as its own audiobook and respects subfolder toggle',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('ab_scan_test_');
        addTearDown(() => tempDir.delete(recursive: true));

        final topBook = File(p.join(tempDir.path, 'foundation.mp3'));
        await topBook.writeAsBytes(
          _buildSyntheticMp3(
            title: 'Foundation',
            artist: 'Isaac Asimov',
            album: 'Foundation',
            year: '1951',
          ),
        );

        final nestedDir = Directory(p.join(tempDir.path, 'nested'));
        await nestedDir.create();
        final nestedBook = File(p.join(nestedDir.path, 'neuromancer.m4b'));
        await nestedBook.writeAsBytes([1, 2, 3, 4]);

        final ignoredTxt = File(p.join(tempDir.path, 'readme.txt'));
        await ignoredTxt.writeAsString('ignore');

        final scanner = LibraryScannerService(
          metadataExtractor: AudiobookMetadataService(
            coverCacheDirProvider: () async =>
                Directory(p.join(tempDir.path, 'covers')),
          ),
          isAndroidOverride: () => false,
        );

        final topOnly = await scanner.scanFolder(
          folderPath: tempDir.path,
          includeSubfolders: false,
        );
        expect(topOnly.status, FolderScanStatus.success);
        expect(topOnly.books.length, 1);
        expect(topOnly.books.first.title, 'Foundation');

        // Simulate existing progress & bookmarks before rescan with subfolders.
        final withProgress = topOnly.books.first.copyWith(
          position: const Duration(minutes: 12),
          playbackSpeed: 1.5,
        );

        final withSubfolders = await scanner.scanFolder(
          folderPath: tempDir.path,
          includeSubfolders: true,
          existingBooks: [withProgress],
        );
        expect(withSubfolders.books.length, 2);
        final rescannedFoundation = withSubfolders.books.firstWhere(
          (b) => b.fileName == 'foundation.mp3',
        );
        expect(rescannedFoundation.position, const Duration(minutes: 12));
        expect(rescannedFoundation.playbackSpeed, 1.5);
      },
    );

    test('returns permissionDenied when permission requester denies', () async {
      final scanner = LibraryScannerService(
        isAndroidOverride: () => true,
        permissionRequester: () async => false,
      );
      final res = await scanner.scanFolder(
        folderPath: '/storage/emulated/0/Audiobooks',
      );
      expect(res.status, FolderScanStatus.permissionDenied);
    });
  });

  group('ChapterBookMatcher', () {
    test('matches local audiobook to Chapter Firestore record and preserves manual links', () {
      const chapterBooks = [
        ChapterBookDetails(
          workId: 'w1',
          title: 'The Way of Kings',
          authors: ['Brandon Sanderson'],
          seriesName: 'The Stormlight Archive',
          seriesPosition: 1,
          description: 'Epic fantasy on Roshar.',
          genres: ['Fantasy'],
        ),
        ChapterBookDetails(
          workId: 'w2',
          title: 'Project Hail Mary',
          authors: ['Andy Weir'],
          description: 'Ryland Grace wakes up alone.',
        ),
      ];

      const localBook = Audiobook(
        id: 'b1',
        filePath: '/Audiobooks/way_of_kings_unabridged.m4b',
        fileName: 'way_of_kings_unabridged.m4b',
        fileSizeBytes: 1000,
        title: 'The Way of Kings (Unabridged)',
        author: 'Brandon Sanderson',
      );

      const manualBook = Audiobook(
        id: 'b2',
        filePath: '/Audiobooks/track2.mp3',
        fileName: 'track2.mp3',
        fileSizeBytes: 500,
        title: 'Track 2',
        chapterMatch: ChapterBookDetails(
          workId: 'w2',
          title: 'Project Hail Mary',
        ),
        chapterMatchManual: true,
      );

      final matched = ChapterBookMatcher.applyMatches([
        localBook,
        manualBook,
      ], chapterBooks);

      expect(matched[0].chapterMatch?.workId, 'w1');
      expect(matched[0].displaySeries, 'The Stormlight Archive #1');
      expect(matched[0].displayDescription, 'Epic fantasy on Roshar.');

      // Manual match refreshes from latest Chapter data without being overwritten.
      expect(matched[1].chapterMatch?.workId, 'w2');
      expect(
        matched[1].chapterMatch?.description,
        'Ryland Grace wakes up alone.',
      );
    });

    test(
      'prioritizes Chapter title, author, series, and cover over embedded tags',
      () {
        const chapterBooks = [
          ChapterBookDetails(
            workId: 'w_crown',
            title: 'Crown of Midnight',
            authors: ['Sarah J. Maas'],
            seriesName: 'Throne of Glass',
            seriesPosition: 2,
            coverUrl: 'https://assets.hardcover.app/edition/crown.jpg',
            genres: ['Fantasy', 'Young Adult'],
            firstPublishedYear: 2013,
          ),
        ];

        const localBook = Audiobook(
          id: 'b_crown',
          filePath: '/Audiobooks/Crown_of_Midnight___40_TOG_Book_2__41_.mp3',
          fileName: 'Crown_of_Midnight___40_TOG_Book_2__41_.mp3',
          fileSizeBytes: 357906044,
          title: 'Throne of Glass, Book 2',
          author: 'Sarah J Maas',
          album: 'Crown of Midnight',
          genre: 'Audiobook',
          hasEmbeddedTitle: true,
        );

        final matched = ChapterBookMatcher.applyMatches([
          localBook,
        ], chapterBooks).first;

        expect(matched.chapterMatch?.workId, 'w_crown');
        expect(matched.displayTitle, 'Crown of Midnight');
        expect(matched.displayAuthor, 'Sarah J. Maas');
        expect(matched.displaySeries, 'Throne of Glass #2');
        expect(
          matched.displayCoverUrl,
          'https://assets.hardcover.app/edition/crown.jpg',
        );
        expect(matched.displayGenres, ['Fantasy', 'Young Adult']);
        expect(matched.displayYear, 2013);
      },
    );
  });

  group('ChapterBookRecordBuilder', () {
    test('uses chapter_works data and prefers audiobook edition cover over work cover', () {
      final details = ChapterBookRecordBuilder.buildBookDetails(
        workId: 'cw1',
        libraryData: {
          'title': 'Stale Library Title',
          'coverUrl': 'https://example.com/print-cover.jpg',
          'activeEditionId': 'ed_print',
          'status': 'reading',
          'rating': 4.5,
        },
        chapterWorkData: {
          'title': 'Crown of Midnight',
          'authors': [
            {'id': 'a1', 'name': 'Sarah J. Maas'},
          ],
          'series': [
            {
              'seriesId': 's1',
              'name': 'Throne of Glass',
              'position': 2,
              'isPrimary': true,
            },
          ],
          'firstPublishedDate': '2013-08-27',
          'coverUrl': 'https://example.com/chapter-work-cover.jpg',
          'editions': [
            {
              'id': 'ed_print',
              'format': 'hardcover',
              'coverUrl': 'https://example.com/hardcover.jpg',
            },
            {
              'id': 'ed_audio',
              'format': 'audiobook',
              'coverUrl': 'https://example.com/audiobook-edition.jpg',
              'publisher': 'Bloomsbury Audio',
              'audioDurationSec': 44713,
              'contributors': [
                {'name': 'Elizabeth Evans', 'role': 'narrator'},
              ],
            },
          ],
        },
        userEditionsById: {
          'ed_print': {
            'workId': 'cw1',
            'format': 'hardcover',
            'coverUrl': 'https://example.com/user-print.jpg',
          },
        },
      );

      expect(details, isNotNull);
      expect(details!.title, 'Crown of Midnight');
      expect(details.authors, ['Sarah J. Maas']);
      expect(details.seriesName, 'Throne of Glass');
      expect(details.seriesPosition, 2);
      expect(details.firstPublishedYear, 2013);
      expect(details.coverUrl, 'https://example.com/audiobook-edition.jpg');
      expect(details.narrator, 'Elizabeth Evans');
      expect(details.publisher, 'Bloomsbury Audio');
      expect(details.audioDurationSec, 44713);
      expect(details.hasAudiobookCover, isTrue);
    });

    test(
      'prefers user audiobook userEdition cover over catalog audiobook cover',
      () {
        final details = ChapterBookRecordBuilder.buildBookDetails(
          workId: 'cw2',
          libraryData: {
            'title': 'Dune',
            'coverUrl': 'https://example.com/print.jpg',
          },
          chapterWorkData: {
            'title': 'Dune',
            'coverUrl': 'https://example.com/work.jpg',
            'editions': [
              {
                'id': 'ed_cat_audio',
                'format': 'audiobook',
                'coverUrl': 'https://example.com/cat-audio.jpg',
              },
            ],
          },
          userEditionsById: {
            'ed_user_audio': {
              'workId': 'cw2',
              'format': 'audible',
              'coverUrl': 'https://example.com/user-audible.jpg',
              'audioDurationOverride': 75000,
            },
          },
        );

        expect(details, isNotNull);
        expect(details!.coverUrl, 'https://example.com/user-audible.jpg');
        expect(details.audioDurationSec, 75000);
        expect(details.hasAudiobookCover, isTrue);
      },
    );

    test('marks print fallback cover with hasAudiobookCover=false and preserves local cover', () {
      final details = ChapterBookRecordBuilder.buildBookDetails(
        workId: 'cw3',
        libraryData: {
          'title': 'Heir of Fire',
          'coverUrl': 'https://assets.hardcover.app/print.jpg',
          'activeEditionId': 'ed_print',
        },
        chapterWorkData: null,
        userEditionsById: {
          'ed_print': {
            'workId': 'cw3',
            'format': 'hardcover',
            'coverUrl': 'https://assets.hardcover.app/print.jpg',
          },
        },
      );

      expect(details, isNotNull);
      expect(details!.hasAudiobookCover, isFalse);

      final bookWithLocal = Audiobook(
        id: 'b_local',
        filePath: '/Audiobooks/Heir_of_Fire.mp3',
        fileName: 'Heir_of_Fire.mp3',
        fileSizeBytes: 1000,
        title: 'Heir of Fire',
        coverPath: '/cache/heir.jpg',
        chapterMatch: details,
      );
      expect(bookWithLocal.displayCoverUrl, isNull);
      expect(bookWithLocal.defaultCoverAspectRatio, 1.0);

      final bookWithoutLocal = bookWithLocal.copyWith(clearCoverPath: true);
      expect(
        bookWithoutLocal.displayCoverUrl,
        'https://assets.hardcover.app/print.jpg',
      );
      expect(bookWithoutLocal.defaultCoverAspectRatio, closeTo(2 / 3, 0.001));
    });

    test(
      'ChapterBookDetails.fromJson infers hasAudiobookCover from legacy cache',
      () {
        final legacyAudio = ChapterBookDetails.fromJson({
          'workId': 'w1',
          'title': 'Crown of Midnight',
          'coverUrl': 'https://m.media-amazon.com/audible.jpg',
          'audioDurationSec': 45780,
        });
        final legacyPrint = ChapterBookDetails.fromJson({
          'workId': 'w2',
          'title': 'Heir of Fire',
          'coverUrl': 'https://assets.hardcover.app/print.jpg',
        });
        expect(legacyAudio.hasAudiobookCover, isTrue);
        expect(legacyPrint.hasAudiobookCover, isFalse);
      },
    );
  });

  group('BookCover sizing math', () {
    test('computes 1:1 square and 2:3 portrait dimensions within bounds', () {
      expect(
        BookCover.computeCoverSize(
          aspectRatio: 1.0,
          maxWidth: 200,
          maxHeight: 240,
        ),
        const Size(200, 200),
      );
      final portrait = BookCover.computeCoverSize(
        aspectRatio: 2 / 3,
        maxWidth: 200,
        maxHeight: 240,
      );
      expect(portrait.width, closeTo(160, 0.01));
      expect(portrait.height, closeTo(240, 0.01));
      expect(BookCover.normalizeAspectRatio(1490 / 1500), 1.0);
    });
  });

  group('Duration formatting', () {
    test('formats long remaining duration with hrs and mins', () {
      expect(
        formatLongRemainingDuration(const Duration(hours: 12, minutes: 20)),
        '12hrs 20mins left',
      );
      expect(
        formatLongRemainingDuration(const Duration(hours: 1, minutes: 1)),
        '1hr 1min left',
      );
      expect(
        formatLongRemainingDuration(const Duration(minutes: 45)),
        '45mins left',
      );
    });

    test('formats chapter durations cleanly for short and long chapters', () {
      expect(formatChapterDuration(const Duration(seconds: 45)), '45s');
      expect(formatChapterDuration(const Duration(minutes: 14)), '14m');
      expect(
        formatChapterDuration(const Duration(minutes: 14, seconds: 20)),
        '14m 20s',
      );
      expect(
        formatChapterDuration(const Duration(hours: 1, minutes: 5)),
        '1h 5m',
      );
      expect(formatChapterDuration(Duration.zero), '0s');
    });
  });

  group('chapters read in ranges', () {
    final m4b = _buildSyntheticM4bWithQuickTimeChap([
      (0, 'Opening Credits'),
      (17321, 'Chapter 1'),
      (1258125, 'Part I - Chapter 2'),
    ]);
    HttpClient client() =>
        HttpOverrides.runWithHttpOverrides(HttpClient.new, _RealHttp());

    test('match the file\'s, across small blocks', () async {
      final (server, _) = await _rangeServer(m4b);
      addTearDown(() => server.close(force: true));
      final http = client();
      addTearDown(() => http.close(force: true));
      final chapters = await ChapterExtractor.extractChaptersFrom(
        HttpRangeSource(
          http,
          Uri.http('127.0.0.1:${server.port}', '/f'),
          blockSize: 64,
        ),
      );
      expect(chapters.map((c) => c.title), [
        'Opening Credits',
        'Chapter 1',
        'Part I - Chapter 2',
      ]);
    });

    test('through DriveDownloadService.readChapters', () async {
      final (server, sent) = await _rangeServer(m4b);
      addTearDown(() => server.close(force: true));
      final service = DriveDownloadService(
        baseDirProvider: () async => Directory.systemTemp,
        clientFactory: client,
        uriFor: (id) => Uri.http('127.0.0.1:${server.port}', '/$id'),
      );
      final chapters = await service.readChapters('x');
      expect(chapters, hasLength(3));
      expect(sent[0], greaterThan(0));
    });

    test('refuse a server that ignores ranges', () async {
      // A plain answer would be the whole book: never read as a range.
      final (server, _) = await _rangeServer(m4b, ranges: false);
      addTearDown(() => server.close(force: true));
      final http = client();
      addTearDown(() => http.close(force: true));
      final source = HttpRangeSource(
        http,
        Uri.http('127.0.0.1:${server.port}', '/f'),
      );
      await expectLater(source.length(), throwsA(isA<HttpException>()));
      expect(await ChapterExtractor.extractChaptersFrom(source), isEmpty);
    });
  });
}
