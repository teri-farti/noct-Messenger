import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:noct/core/media/media_sanitizer.dart';
import 'package:noct/core/network/local_mesh.dart';
import 'package:noct/core/storage/secure_db.dart';
import 'package:noct/features/calls/data/call_engine.dart';
import 'package:noct/features/chats/data/jittered_outbox.dart';
import 'package:noct/generated/envelope.pb.dart';

import '../../tests/e2e/relay_suite.dart' as integration;

Uint8List photo() {
  final random = Random(72);
  final picture = img.Image(
    width: 64,
    height: 64,
    numChannels: 4,
    textData: {'GPS': 'sensitive-location'},
  );
  picture.exif.imageIfd.model = 'CameraXYZ';
  for (final p in picture) {
    p.setRgba(
      random.nextInt(256),
      random.nextInt(256),
      random.nextInt(256),
      255,
    );
  }
  return img.encodePng(picture);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('media re-encoding drops ancillary blocks and EXIF', () async {
    final raw = photo();
    expect(latin1.decode(raw), contains('sensitive-location'));
    final clean = await const MediaSanitizer().sanitize(raw);
    expect(clean.id.length, 16);
    expect(latin1.decode(clean.bytes), isNot(contains('sensitive-location')));
    expect(latin1.decode(clean.bytes), isNot(contains('CameraXYZ')));
    expect(img.decodePng(clean.bytes)!.width, 64);
    await expectLater(
      const MediaSanitizer().sanitize(Uint8List(20)),
      throwsFormatException,
    );
  });
  test('relay ICE and SDP never forward related addresses', () {
    const private = '192.168.3.15';
    const host = 'candidate:1 1 udp 10 $private 2222 typ host';
    const relay =
        'candidate:2 1 tcp 10 203.0.113.1 3333 typ relay raddr $private rport 1234';
    expect(relayCandidate(host), isNull);
    final sdp = relaySdp(
      'o=- 123 1 IN IP4 $private\r\nc=IN IP4 $private\r\na=$host\r\na=$relay\r\n',
    );
    expect(sdp, isNot(contains(private)));
    expect(sdp, contains('typ relay'));
    final turn = TurnAccount(
      'turn.example.org',
      'alice',
      'test',
    ).configuration(true);
    expect(turn['iceTransportPolicy'], 'relay');
    expect(
      turn['iceServers'].single['urls'].single,
      'turns:turn.example.org:443?transport=tcp',
    );
  });
  test('outbox smoothing and local mesh frames', () async {
    final q = JitteredOutbox(const SecureDb());
    final samples = List.generate(200, (_) => q.nextDelay());
    expect(samples, everyElement(inInclusiveRange(150, 1200)));
    expect(samples.toSet().length, greaterThan(50));
    final receiver = LocalMesh();
    addTearDown(receiver.dispose);
    final port = await receiver.start(discover: false);
    final env = SealedEnvelope(
      deliveryId: List.filled(16, 123),
      expiresUnixMs: Int64(
        DateTime.now().add(const Duration(minutes: 2)).millisecondsSinceEpoch,
      ),
      sealedBody: List.filled(100, 33),
    );
    final got = receiver.inbox.first.timeout(const Duration(seconds: 3));
    await receiver.send(InternetAddress.loopbackIPv4, port, env);
    expect(await got, env);
  });
  integration.main();
}
