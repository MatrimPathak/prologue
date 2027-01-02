import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Builds a minimal valid ID3v2.3 file with TIT2, TPE1, TALB, TYER frames
/// followed by a short dummy MPEG frame header.
Uint8List mp3With({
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

Uint8List m4bWithChapters(List<(int, String)> chapters) {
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

Uint8List opusWith(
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

Uint8List mp3WithChapters(List<(int, String)> chapters) {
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

Uint8List flacWithChapters(List<(int, int)> trackSamples) {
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

Uint8List matroskaWithChapters(List<(int, String)> chapters) {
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

/// The test binding fakes HttpClient; this one is real.
class _RealHttp extends HttpOverrides {}

HttpClient realHttpClient() =>
    HttpOverrides.runWithHttpOverrides(HttpClient.new, _RealHttp());

/// Serves [body] answering only range requests, as Drive does, and counts
/// the bytes it sends.
Future<(HttpServer, List<int>)> rangeServer(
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
