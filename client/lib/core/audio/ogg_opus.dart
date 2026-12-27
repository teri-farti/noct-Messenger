import 'dart:math';
import 'dart:typed_data';

// RFC 7845. One mono stream, independent packets < 255 bytes, no continued
// pages. Granule positions are always 48 kHz, even for 16 kHz input.
const _le = Endian.little;
const _capture = 0x4f676753;
const preSkip = 312; // 6.5 ms libopus VOIP lookahead at 48 kHz.

final _crcTable = Uint32List.fromList(
  List.generate(256, (i) {
    var r = i << 24;
    for (var k = 0; k < 8; k++) {
      r = ((r << 1) ^ ((r & 0x80000000) == 0 ? 0 : 0x04c11db7)) & 0xffffffff;
    }
    return r;
  }),
);

int _crc(Uint8List page) {
  var crc = 0;
  for (var i = 0; i < page.length; i++) {
    final byte = i >= 22 && i < 26 ? 0 : page[i];
    crc = ((crc << 8) ^ _crcTable[((crc >>> 24) & 255) ^ byte]) & 0xffffffff;
  }
  return crc;
}

class OggVoiceWriter {
  final _bytes = BytesBuilder(copy: false);
  final _serial = Random().nextInt(1 << 30);
  int _seq = 0, _frames = 0;
  final _pending = <Uint8List>[];
  OggVoiceWriter() {
    final head = ByteData(19)
      ..setUint8(8, 1)
      ..setUint8(9, 1)
      ..setUint16(10, preSkip, _le)
      ..setUint32(12, 16000, _le);
    final tags = ByteData(20)..setUint32(8, 4, _le);
    _page(2, 0, [head.buffer.asUint8List()..setAll(0, 'OpusHead'.codeUnits)]);
    _page(0, 0, [
      tags.buffer.asUint8List()
        ..setAll(0, 'OpusTags'.codeUnits)
        ..setAll(12, 'Noct'.codeUnits),
    ]);
  }

  void _page(int flag, int granule, List<Uint8List> packets) {
    final header = ByteData(27)
      ..setUint32(0, _capture)
      ..setUint8(5, flag)
      ..setUint32(6, granule, _le)
      ..setUint32(14, _serial, _le)
      ..setUint32(18, _seq++, _le)
      ..setUint8(26, packets.length);
    final page =
        (BytesBuilder(copy: false)
              ..add(header.buffer.asUint8List())
              ..add([for (final p in packets) p.length])
              ..add([for (final p in packets) ...p]))
            .takeBytes();
    ByteData.sublistView(page).setUint32(22, _crc(page), _le);
    _bytes.add(page);
  }

  void add(Uint8List packet) {
    if (_pending.length == 50) {
      _page(0, 960 * _frames, _pending);
      _pending.clear();
    }
    _pending.add(Uint8List.fromList(packet));
    _frames++;
  }

  Uint8List finish(int samples) {
    _page(4, samples * 3 + preSkip, _pending);
    return _bytes.takeBytes();
  }
}

bool isOgg(Uint8List bytes) =>
    bytes.length >= 4 && ByteData.sublistView(bytes).getUint32(0) == _capture;

Iterable<Uint8List> readOgg(Uint8List data, int samples) sync* {
  const invalid = FormatException('Ogg Opus');
  int offset = 0, seq = 0, frames = 0;
  int? serial;
  var ended = false;
  while (offset < data.length) {
    if (offset + 27 > data.length || ended) throw invalid;
    final page = ByteData.sublistView(data, offset);
    final count = page.getUint8(26), flags = page.getUint8(5);
    serial ??= page.getUint32(14, _le);
    if (page.getUint32(0) != _capture ||
        page.getUint8(4) != 0 ||
        page.getUint32(14, _le) != serial ||
        page.getUint32(18, _le) != seq ||
        page.getUint32(10, _le) != 0 ||
        count == 0 ||
        offset + 27 + count > data.length ||
        (seq == 0 ? flags != 2 : flags != 0 && flags != 4))
      throw invalid;
    var at = offset + 27 + count;
    final packets = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      final n = page.getUint8(27 + i);
      if (n == 0 || n >= 255 || at + n > data.length) throw invalid;
      packets.add(Uint8List.sublistView(data, at, at + n));
      at += n;
    }
    if (_crc(Uint8List.sublistView(data, offset, at)) !=
        page.getUint32(22, _le)) {
      throw invalid;
    }
    final gp = page.getUint32(6, _le);
    if (seq < 2) {
      final p = packets.first;
      if (count != 1 ||
          gp != 0 ||
          p.length < 16 ||
          flags == 4 ||
          String.fromCharCodes(p.take(8)) !=
              (seq == 0 ? 'OpusHead' : 'OpusTags'))
        throw invalid;
      if (seq == 0 &&
          (p.length != 19 ||
              p[8] != 1 ||
              p[9] != 1 ||
              ByteData.sublistView(p).getUint16(10, _le) != preSkip ||
              p[16] != 0 ||
              p[17] != 0 ||
              p[18] != 0))
        throw invalid;
    } else {
      frames += count;
      ended = flags == 4;
      if (ended
          ? gp != samples * 3 + preSkip || frames != (gp + 959) ~/ 960
          : gp != frames * 960 || gp >= samples * 3 + preSkip)
        throw invalid;
      yield* packets;
    }
    seq++;
    offset = at;
  }
  if (!ended) throw invalid;
}

Iterable<Uint8List> legacyVoicePackets(Uint8List data) sync* {
  for (int i = 0; i < data.length;) {
    if (i + 2 > data.length) throw const FormatException('Truncated packet');
    final n = (data[i] << 8) | data[i + 1];
    i += 2;
    if (n == 0 || n > 1275 || i + n > data.length) {
      throw const FormatException('Opus frame');
    }
    yield Uint8List.sublistView(data, i, i + n);
    i += n;
  }
}
