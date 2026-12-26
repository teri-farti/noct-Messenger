import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:noct/core/crypto/identity_manager.dart';
import 'package:noct/core/crypto/double_ratchet.dart';
import 'package:noct/core/crypto/pqxdh.dart';
import 'package:noct/core/crypto/sealed_sender.dart';
import 'package:noct/core/media/media_sanitizer.dart';
import 'package:noct/core/media/media_transfer_service.dart';
import 'package:noct/core/network/local_mesh.dart';
import 'package:noct/core/network/relay_client.dart';
import 'package:noct/core/network/stealth_client.dart';
import 'package:noct/core/storage/secure_db.dart';
import 'package:noct/core/storage/vault_container.dart';
import 'package:noct/features/bridges/bridge_share_service.dart';
import 'package:noct/features/calls/data/call_engine.dart';
import 'package:noct/features/chats/data/jittered_outbox.dart';
import 'package:noct/generated/bridge.pb.dart';
import 'package:noct/generated/envelope.pb.dart';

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
  test(
    'live loopback relay, signed invites, hybrid delivery and resumed media',
    () async {
      final temp = await Directory.systemTemp.createTemp('noct-integration-');
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final random = Random.secure();
      final access = List.generate(32, (_) => random.nextInt(256));
      final path =
          Platform.environment['NOCT_SERVER'] ??
          (Platform.isWindows ? '../build/noct.exe' : '../build/noct');
      final proc = await Process.start(
        File(path).absolute.path,
        [],
        environment: {
          'NOCT_BIND': '127.0.0.1',
          'NOCT_PORT': '$port',
          'NOCT_PUBLIC_IP': '127.0.0.1',
          'NOCT_ACCESS_KEY': base64Url.encode(access).replaceAll('=', ''),
          'NOCT_TLS_MODE': 'selfsigned',
          'NOCT_EXPORT_CONFIG': '1',
          'NOCT_SITE': File('../deploy/decoy-site/index.html').absolute.path,
          'NOCT_DATA': temp.path,
          'NOCT_ECH_KEY_FILE': '',
          'NOCT_ECH_CONFIG_FILE': '',
        },
      );
      FlutterSecureStorage.setMockInitialValues({});
      final vault = VaultContainer(temp.path);
      final connections = <RelayClient>[];
      addTearDown(() async {
        for (final c in connections) {
          await c.close();
        }
        await vault.lock();
        proc.kill();
        await proc.exitCode;
        await temp.delete(recursive: true);
      });
      final record = await proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 8));
      final pin = base64Decode(record.split(' ').last);
      final exported = File('${temp.path}/client.noct');
      for (
        var attempt = 0;
        attempt < 80 && !await exported.exists();
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      final bootstrap = BridgeConfig.fromBuffer(
        base64Decode(await exported.readAsString()),
      );
      expect(bootstrap.pinnedSpkiSha256, pin);
      expect(bootstrap.accessKey, access);
      final cfg = BridgeConfig(
        host: '127.0.0.1',
        port: port,
        accessKey: access,
        pinnedSpkiSha256: pin,
        utlsProfile: 'firefox',
      );
      Uint8List code(int n) => utf8.encode('temp-profile-$n');
      await vault.create(List.generate(3, code));
      const identity = IdentityManager();
      Future<RelayClient> connect(int n) async {
        await vault.unlock(code(n));
        final s = RelayClient(await openChannel(cfg), identity);
        connections.add(s);
        await s.login();
        return s;
      }

      final b = await connect(1);
      final bob = await identity.pair();
      await b.publish();
      await b.close();
      final a = await connect(0);
      final alice = await identity.pair();
      expect((await a.config()).host, cfg.host);
      final bundle = await a.lookup(bob);
      expect(bundle!.pqOneTimeId, isNot(0));
      final item = await const DoubleRatchet().enqueue(
        ConfirmedPeer(bob, firstBundle: bundle),
        DecryptedPayload(messageId: List.filled(16, 42), text: 'offline'),
        DateTime.now().add(const Duration(hours: 1)),
      );
      await a.store(item);
      const share = BridgeShareService(identity);
      final codeString = await share.create(
        BridgeConfig(
          host: 'bridge.example.org',
          port: 443,
          utlsProfile: 'chrome',
          accessKey: access,
          upstream: 'relay.example.org',
        ),
        const Duration(hours: 1),
      );
      final imported = await share.import(codeString, alice.sublist(0, 32));
      expect(imported.config.inviteId.length, 16);
      expect(imported.config.accessKey, access);
      final publicRoute = BridgeConfig.fromBuffer(
        imported.invite.encodedConfig,
      );
      expect(publicRoute.hasAccessKey(), isFalse);
      expect(publicRoute.accessKeySha256.length, 32);
      final changed = BridgeProvisioning.fromBuffer(
        base64Url.decode(codeString),
      );
      changed.accessKey = [...access]..[0] ^= 1;
      await expectLater(
        share.import(
          base64UrlEncode(changed.writeToBuffer()),
          alice.sublist(0, 32),
        ),
        throwsFormatException,
      );
      await expectLater(
        share.import(codeString, bob.sublist(0, 32)),
        throwsFormatException,
      );
      final upload = await const MediaTransferService().preparePhoto(photo());
      expect(upload.total, greaterThan(1));
      await upload.resume(a);
      upload.offset = 0;
      await upload.resume(a);
      await a.close();
      final online = await connect(1);
      final packet = await online.inbox.first.timeout(
        const Duration(seconds: 5),
      );
      final opened = await const SealedSender().receive(
        ConfirmedPeer(alice),
        packet,
      );
      expect(opened?.text, 'offline');
      await online.received(packet.deliveryId);
      final result = await Download(upload.descriptor).resume(online);
      expect(result, (await const MediaSanitizer().sanitize(photo())).bytes);
      await vault.lock();
      await online.done.timeout(const Duration(seconds: 3));
      await expectLater(online.config(), throwsA(isA<NetworkUnavailable>()));
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
