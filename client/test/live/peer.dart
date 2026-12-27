import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noct/core/crypto/double_ratchet.dart';
import 'package:noct/core/crypto/identity_manager.dart';
import 'package:noct/core/crypto/pqxdh.dart';
import 'package:noct/core/crypto/sealed_sender.dart';
import 'package:noct/core/network/relay_client.dart';
import 'package:noct/core/network/bridge_manager.dart';
import 'package:noct/features/chats/data/jittered_outbox.dart';
import 'package:noct/features/chats/data/message_engine.dart';
import 'package:noct/core/network/stealth_client.dart';
import 'package:noct/core/storage/secure_db.dart';
import 'package:noct/core/storage/vault_container.dart';
import 'package:noct/generated/bridge.pb.dart';
import 'package:noct/generated/envelope.pb.dart';
import 'package:noct/generated/media_call.pb.dart';

/// Each Flutter tester is a separate process with its own native vault.
/// Only ephemeral public identities are exchanged through the test directory.
void runPeer(String name, String other) {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('live relay • $name', () async {
    final dir = Platform.environment['NOCT_LIVE_DIR']!;
    final alice = name == 'alice';
    final cfg = BridgeConfig.fromBuffer(
      base64Decode(Platform.environment['NOCT_LIVE_CONFIG']!),
    )..utlsProfile = alice ? 'chrome' : 'firefox';
    final rng = Random.secure();
    List<int> random(int n) => List.generate(n, (_) => rng.nextInt(256));
    FlutterSecureStorage.setMockInitialValues({});
    final home = await Directory('$dir/$name').create();
    final vault = VaultContainer(home.path);
    addTearDown(vault.lock);
    final pin = base64Encode(random(24));
    await vault.create([
      utf8.encode(pin),
      for (var i = 0; i < 2; i++) utf8.encode(base64Encode(random(24))),
    ]);
    await vault.unlock(utf8.encode(pin));
    const identity = IdentityManager();
    Future<RelayClient> login() async {
      final watch = Stopwatch()..start();
      final client = RelayClient(await openChannel(cfg), identity);
      addTearDown(client.close);
      final tls = watch.elapsedMilliseconds;
      await client.login();
      print(
        '$name ${cfg.utlsProfile} Direct • TLS + WS ${tls}ms • login including PoW ${watch.elapsedMilliseconds - tls}ms',
      );
      return client;
    }

    final client = await login();
    await client.publish();
    await (await File('$dir/$name.tmp').writeAsBytes(await identity.pair()))
        .rename('$dir/$name.pub');
    final remote = File('$dir/$other.pub');
    while (!await remote.exists()) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final pair = await remote.readAsBytes();
    final incoming = StreamIterator(client.inbox);
    addTearDown(incoming.cancel);
    Future<DecryptedPayload> receive() async {
      expect(
        await incoming.moveNext().timeout(const Duration(seconds: 20)),
        isTrue,
      );
      final packet = incoming.current;
      final data = await const SealedSender().receive(
        ConfirmedPeer(pair),
        packet,
      );
      expect(data, isNotNull);
      await client.received(packet.deliveryId);
      return data!;
    }

    Future<List<int>> send(DecryptedPayload data, {bool first = false}) async {
      final bundle = first ? await client.lookup(pair) : null;
      if (first) {
        expect(bundle!.pqOneTimeKem768Pub, hasLength(1184));
        expect(bundle.oneTimePrekeyX25519, hasLength(32));
      }
      final packet = await const DoubleRatchet().enqueue(
        ConfirmedPeer(pair, firstBundle: bundle),
        data..messageId = random(16),
        DateTime.now().add(const Duration(minutes: 2)),
      );
      await client.store(packet);
      await const SecureDb().acknowledge(packet.deliveryId);
      return packet.deliveryId;
    }

    const message = 'Noct synthetic live smoke';
    if (alice) {
      final id = await send(DecryptedPayload(text: message), first: true);
      expect((await receive()).ack.deliveryId, id);
      final call = random(16);
      await send(
        DecryptedPayload(
          call: CallSignal(
            callId: call,
            kind: CallSignal_Kind.OFFER,
            parts: 1,
            sdp: 'v=0',
            forceTurn443: true,
          ),
        ),
      );
      final end = (await receive()).call;
      expect(end.callId, call);
      expect(end.kind, CallSignal_Kind.END);
    } else {
      final text = await receive();
      expect(text.text, message);
      await send(
        DecryptedPayload(ack: DeliveryAck(deliveryId: text.messageId)),
      );
      final offer = (await receive()).call;
      expect(offer.kind, CallSignal_Kind.OFFER);
      expect(offer.forceTurn443, isTrue);
      await send(
        DecryptedPayload(
          call: CallSignal(
            callId: offer.callId,
            kind: CallSignal_Kind.END,
            forceTurn443: true,
          ),
        ),
      );
    }
    // A serialized response fences RECEIVED before disconnect.
    expect((await client.config()).host, cfg.host);
    await client.close();
    await vault.lock();
    await vault.startup();
    await vault.unlock(utf8.encode(pin));
    final again = await login();
    final replay = <SealedEnvelope>[];
    final sub = again.inbox.listen(replay.add);
    await again.config();
    await Future<void>.delayed(const Duration(seconds: 2));
    await sub.cancel();
    expect(replay, isEmpty);
    await again.close();
    final routes = BridgeManager();
    addTearDown(routes.dispose);
    final engine = MessageEngine(
      identity,
      routes,
      JitteredOutbox(const SecureDb()),
    );
    final loop = engine.run(cfg, (_) async => null);
    addTearDown(() async {
      await engine.dispose();
      await loop;
    });
    final result = await engine.diagnose();
    expect(result, contains('TLS OK · Handshake OK'));
    expect(result, contains('Route: Direct'));
    print('$name • $result');
    final reconnect = routes.changes.firstWhere((s) => s == RouteStatus.direct);
    await engine.relay.close();
    await reconnect.timeout(const Duration(seconds: 15));
    expect(await engine.diagnose(), contains('Handshake OK'));
    print(
      '$name • PQXDH, DeliveryAck, call signaling and empty queue after re-login OK',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
