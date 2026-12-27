import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:noct/core/audio/voice_codec.dart';
import 'package:noct/core/crypto/identity_manager.dart';
import 'package:noct/core/crypto/double_ratchet.dart';
import 'package:noct/core/crypto/pqxdh.dart';
import 'package:noct/core/crypto/sealed_sender.dart';
import 'package:noct/core/media/media_transfer_service.dart';
import 'package:noct/core/network/relay_client.dart';
import 'package:noct/core/network/bridge_manager.dart';
import 'package:noct/generated/media_call.pb.dart';
import 'package:noct/core/network/stealth_client.dart';
import 'package:noct/core/storage/secure_db.dart';
import 'package:noct/core/storage/vault_container.dart';
import 'package:noct/features/bridges/bridge_share_service.dart';
import 'package:noct/generated/bridge.pb.dart';
import 'package:noct/generated/envelope.pb.dart';

class _InterruptedReceipt implements RelayClient {
  final RelayClient relay;
  _InterruptedReceipt(this.relay);
  @override
  Future<MediaChunkUpload> download(List<int> id, int index) =>
      relay.download(id, index);
  @override
  Future<void> complete(List<int> id) async => throw const NetworkUnavailable();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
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

      for (var n = 0; n < 16; n++) {
        final route = BridgeConfig.fromBuffer(cfg.writeToBuffer())
          ..utlsProfile = n.isEven ? 'firefox' : 'chrome';
        final channel = await openChannel(route);
        try {
          expect(
            await channel.incoming.first.timeout(const Duration(seconds: 5)),
            hasLength(4096),
          );
        } finally {
          await channel.close();
        }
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
      // The transport signals an unavailable direct socket. The fallback is
      // stubbed to avoid publishing or contacting a real invitation endpoint.
      final calls = <String>[];
      final manager = BridgeManager(
        open: (config, {proxy, invite}) async {
          calls.add(config.host);
          if (invite == null) throw const NetworkUnavailable();
          expect(invite, imported.invite);
          return a.channel;
        },
      )..backups.add(imported);
      addTearDown(manager.dispose);
      final timer = Stopwatch()..start();
      expect(await manager.connect(cfg), same(a.channel));
      expect(timer.elapsed, lessThan(const Duration(seconds: 5)));
      expect(manager.status, RouteStatus.bridge);
      expect(calls, [cfg.host, imported.config.host]);
      expect(manager.backups, isEmpty);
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
      const transfer = MediaTransferService();
      final picture = img.Image(width: 20, height: 20);
      picture.exif.imageIfd.model = 'fixture-device';
      picture.exif.gpsIfd.gpsLatitude = 31.5;
      final jpeg = img.encodeJpg(picture);
      expect(img.decodeJpg(jpeg)!.exif.gpsIfd.gpsLatitude, isNotNull);
      final upload = await transfer.preparePhoto(jpeg);
      await upload.resume(a);
      upload.offset = 0;
      await upload.resume(a);

      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        paths,
        (_) async => Directory('build').absolute.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      final pcm = Int16List.fromList(
        List.generate(16000, (i) => (9000 * sin(2 * pi * i / 80)).round()),
      );
      final clip = await encodeVoice(pcm.buffer.asUint8List(), true);
      expect(pcm, everyElement(0));
      final voice = await transfer.prepareVoice(
        Uint8List(16)..[0] = 1,
        clip.bytes,
        clip.meta,
      );
      await voice.resume(a);
      final file = Uint8List(10 << 20);
      for (int i = 0; i < file.length; i++) {
        file[i] = (i * 37 + i ~/ 4096) & 255;
      }
      final big = await transfer.prepareFile(Uint8List(16)..[0] = 2, file);
      final half = big.total ~/ 2;
      await big.resume(a, paused: () => big.offset == half);
      expect(big.offset, half);
      await a.close();
      await expectLater(big.resume(a), throwsA(isA<NetworkUnavailable>()));
      expect(big.offset, half);
      final resumed = await connect(0);
      await big.resume(resumed);
      expect(big.offset, big.total);
      final uploads = [upload, voice, big];
      for (var i = 0; i < uploads.length; i++) {
        final env = await const DoubleRatchet().enqueue(
          ConfirmedPeer(bob),
          DecryptedPayload(
            messageId: List.filled(16, 43 + i),
            media: uploads[i].descriptor,
          ),
          DateTime.now().add(const Duration(hours: 1)),
        );
        await resumed.store(env);
      }
      final recall = await const DoubleRatchet().enqueue(
        ConfirmedPeer(bob),
        DecryptedPayload(
          messageId: List.filled(16, 46),
          destruct: SelfDestructSignal(messageId: item.deliveryId),
        ),
        DateTime.now().add(const Duration(hours: 1)),
      );
      await resumed.store(recall);
      await resumed.close();
      final online = await connect(1);
      final packets = await online.inbox
          .take(5)
          .toList()
          .timeout(const Duration(seconds: 10));
      final opened = <int, DecryptedPayload>{};
      packets.sort((a, b) => a.deliveryId.first.compareTo(b.deliveryId.first));
      for (final packet in packets) {
        final payload = await const SealedSender().receive(
          ConfirmedPeer(alice),
          packet,
        );
        opened[packet.deliveryId.first] = payload!;
        await online.received(packet.deliveryId);
      }
      expect(opened[42]!.text, 'offline');
      expect(opened[46]!.hasDestruct(), isTrue);
      expect(
        (await const SecureDb().history(
          alice,
          sent: false,
        )).any((m) => m.text == 'offline'),
        isFalse,
      );
      Future<Uint8List> fetch(int n) async {
        final d = opened[n]!.media;
        final download = Download(d);
        if (n == 43) {
          await expectLater(
            download.resume(_InterruptedReceipt(online)),
            throwsA(isA<NetworkUnavailable>()),
          );
        }
        final bytes = await download.resume(online);
        await expectLater(online.download(d.mediaId, 0), throwsFormatException);
        return bytes;
      }

      final image = img.decodePng(await fetch(43))!;
      expect(image.exif.imageIfd.model, isNull);
      expect(image.exif.gpsIfd.gpsLatitude, isNull);
      expect(opened[44]!.media.voice.voiceAnonymized, isTrue);
      final wav = await decodeVoice(await fetch(44), opened[44]!.media.voice);
      expect(wav.length, 32044);
      expect(sha256.convert(await fetch(45)), sha256.convert(file));
      await vault.lock();
      await online.done.timeout(const Duration(seconds: 3));
      await expectLater(online.config(), throwsA(isA<NetworkUnavailable>()));
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
