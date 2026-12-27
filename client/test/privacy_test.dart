import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:noct/core/media/media_sanitizer.dart';
import 'package:noct/core/storage/panic_controller.dart';
import 'package:noct/features/calls/data/call_engine.dart';

void main() {
  test('JPEG GPS, EXIF, APP1 and APP13 are absent in the pixel copy', () async {
    final picture = img.Image(width: 8, height: 6);
    picture.exif.imageIfd.model = 'FixtureModel';
    picture.exif.gpsIfd.gpsLatitude = 12.5;
    final jpeg = img.encodeJpg(picture);
    List<int> app(int number, String marker) => [
      0xff,
      number,
      0,
      marker.length + 2,
      ...ascii.encode(marker),
    ];
    final input = Uint8List.fromList([
      ...jpeg.take(2),
      ...app(0xe1, 'http://ns.adobe.com/xap/1.0/\x00FixtureXMP'),
      ...app(0xed, 'Photoshop 3.0\x00FixtureIPTC'),
      ...jpeg.skip(2),
    ]);
    expect(img.decodeJpg(input)!.exif.gpsIfd.gpsLatitude, isNotNull);
    final output = (await const MediaSanitizer().sanitize(input)).bytes;
    expect(latin1.decode(output), isNot(contains('Fixture')));
    final pixels = img.decodePng(output)!;
    expect(pixels.exif.gpsIfd.gpsLatitude, isNull);
    expect(pixels.exif.imageIfd.model, isNull);
    expect(pixels.height, 6);
    final badSignature = Uint8List.fromList(output)..[0] = 0;
    for (final invalid in [
      badSignature,
      Uint8List.fromList([...output.take(33), ...output.skip(8)]),
      Uint8List.fromList([...output, 0]),
    ]) {
      expect(() => MediaSanitizer.validate(invalid), throwsFormatException);
    }
  });
  test('non-decodable HEIC is never forwarded as an original', () async {
    final header = Uint8List.fromList([
      0,
      0,
      0,
      20,
      ...ascii.encode('ftypheic'),
      0,
      0,
      0,
      0,
      ...ascii.encode('heic'),
    ]);
    await expectLater(
      const MediaSanitizer().sanitize(header),
      throwsFormatException,
    );
  });
  test('relay signalling excludes srflx, host and related addresses', () {
    const relay = 'candidate:1 1 udp 10 203.0.113.8 2222 typ relay';
    const srflx = 'candidate:2 1 udp 10 198.51.100.1 3333 typ srflx';
    expect(relayCandidate('$relay\r\na=$srflx'), isNull);
    final filtered = relaySdp(
      'a=$srflx\r\na=$relay raddr 10.1.1.1 rport 1234\r\na=remote-candidates:1 10.1.1.1 1234\r\n',
    );
    expect(filtered, 'a=$relay\r\n');
  });
  test('rollback or contrary trusted time cancels pending expiry', () {
    const hour = 3600000;
    final base = DateTime.parse('2026-03-08T01:00:00-05:00')
        .millisecondsSinceEpoch;
    final p = PanicController(lastReal: base, observed: base, days: 1);
    expect(
      p.expired(DateTime.parse('2026-03-08T07:00:00Z').millisecondsSinceEpoch),
      isFalse,
    );
    expect(p.expired(base + 48 * hour), isFalse);
    expect(p.expired(base - hour), isFalse);
    expect(p.expired(base + 56 * hour), isFalse);
    expect(p.expired(base + 57 * hour, trustedUtc: base), isFalse);
    expect(p.expired(base + 64 * hour), isFalse);
    expect(p.expired(base + 65 * hour, trustedUtc: base + 65 * hour), isTrue);
  });
}
