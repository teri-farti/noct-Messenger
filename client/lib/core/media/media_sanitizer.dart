import 'dart:convert';

import '../worker.dart';

import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:uuid/uuid.dart';

class SanitizedImage {
  final Uint8List id, bytes;
  SanitizedImage._(this.id, this.bytes);
}

class MediaSanitizer {
  const MediaSanitizer();
  Future<SanitizedImage> sanitize(Uint8List input) => runWorker(() {
    if (input.isEmpty || input.length > 32 << 20)
      throw const FormatException('Image size');
    img.Decoder.defaultMaxPixels = 24000000;
    final decoded = img.decodeImage(input, frame: 0);
    if (decoded == null) throw const FormatException('Unsupported image');
    final oriented = img
        .bakeOrientation(decoded)
        .convert(format: img.Format.uint8, numChannels: 4);
    final pixels = oriented.getBytes(order: img.ChannelOrder.rgba);
    // Rebuild from pixels so even unknown ancillary metadata cannot be copied.
    final clean = img.Image.fromBytes(
      width: oriented.width,
      height: oriented.height,
      bytes: pixels.buffer,
      bytesOffset: pixels.offsetInBytes,
      numChannels: 4,
    );
    final bytes = img.encodePng(clean, level: 5);
    validate(bytes);
    return SanitizedImage._(const Uuid().v4obj().toBytes(), bytes);
  });
  static void validate(Uint8List png) {
    final data = ByteData.sublistView(png);
    if (png.length < 33 ||
        data.getUint32(0) != 0x89504e47 ||
        data.getUint32(4) != 0x0d0a1a0a) {
      throw const FormatException('Invalid PNG signature');
    }
    int pos = 8;
    var image = false;
    while (pos + 12 <= png.length) {
      final length = data.getUint32(pos);
      if (length > png.length - pos - 12) {
        throw const FormatException('Truncated PNG');
      }
      final type = ascii.decode(Uint8List.sublistView(png, pos + 4, pos + 8));
      if (pos == 8) {
        if (type != 'IHDR' ||
            length != 13 ||
            data.getUint32(pos + 8) == 0 ||
            data.getUint32(pos + 12) == 0) {
          throw const FormatException('Invalid PNG header');
        }
      } else if (type != 'IDAT' && type != 'IEND') {
        throw const FormatException('Unexpected PNG metadata');
      }
      pos += 12 + length;
      if (type == 'IDAT' && length != 0) image = true;
      if (type == 'IEND' && pos != png.length) {
        throw const FormatException('Trailing PNG data');
      }
      if (type == 'IEND' && length == 0 && pos == png.length && image) return;
    }
    throw const FormatException('Invalid PNG');
  }
}
