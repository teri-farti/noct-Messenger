import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noct/core/crypto/double_ratchet.dart';
import 'package:noct/core/crypto/identity_manager.dart';
import 'package:noct/core/crypto/mlkem_ffi.dart';
import 'package:noct/core/crypto/pqxdh.dart';
import 'package:noct/core/crypto/sealed_sender.dart';
import 'package:noct/core/storage/panic_controller.dart';
import 'package:noct/core/storage/secure_db.dart';
import 'package:noct/core/storage/vault_container.dart';
import 'package:noct/generated/envelope.pb.dart';

Uint8List pin(int index) => utf8.encode('fixture-pin-$index');
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late VaultContainer vault;
  late File file;
  late DateTime clock;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('noct-test-');
    file = File('${dir.path}/vault.bin');
    clock = DateTime.now().toUtc();
    vault = VaultContainer(dir.path, clock: () => clock);
    await vault.create(List.generate(3, pin), attempts: 5, days: 7);
  });
  tearDown(() async {
    await vault.lock();
    await dir.delete(recursive: true);
  });
  const identity = IdentityManager();
  const sender = SealedSender();
  const ratchet = DoubleRatchet();
  const db = SecureDb();
  final denied = throwsA(isA<NativeFailure>());
  test(
    'PQXDH, reordered delivery, tampering, duplicate and DH reply across locks',
    () async {
      expect(await vault.unlock(pin(1)), isTrue);
      final b = await identity.pair();
      final bundles = await identity.bundles();
      expect(bundles, hasLength(100));
      expect(await vault.unlock(pin(0)), isFalse);
      final a = await identity.pair();
      final digits = await identity.safetyNumber(b);
      expect(digits, matches(RegExp(r'^\d{60} ')));
      expect(digits.split(' ').last.runes.length, 4);
      Future<SealedEnvelope> send(ConfirmedPeer peer, int n) => ratchet.enqueue(
        peer,
        DecryptedPayload(messageId: List.filled(16, n), text: 'text $n'),
        DateTime.now().add(const Duration(hours: 2)),
      );
      final bad = PreKeyBundle.fromBuffer(bundles.first.writeToBuffer())
        ..pqOneTimeSig = List.filled(64, 0);
      await expectLater(send(ConfirmedPeer(b, firstBundle: bad), 1), denied);
      final messages = [
        for (int j = 1; j <= 4; j++)
          await send(ConfirmedPeer(b, firstBundle: bundles.first), j),
      ];
      expect(await db.pending(), hasLength(4));
      await db.acknowledge(messages.first.deliveryId);
      expect(await db.pending(), hasLength(3));
      await db.acknowledgeMany(
        messages.skip(1).map((m) => m.deliveryId).toList(),
      );
      expect(await db.pending(), isEmpty);
      await vault.unlock(pin(1));
      expect(await identity.safetyNumber(a), digits);
      final changed = SealedEnvelope.fromBuffer(messages.last.writeToBuffer());
      changed.sealedBody.last ^= 1;
      await expectLater(sender.receive(ConfirmedPeer(a), changed), denied);
      for (final j in [3, 0, 2, 1]) {
        expect(
          (await sender.receive(ConfirmedPeer(a), messages[j]))?.text,
          'text ${j + 1}',
        );
      }
      expect(await sender.receive(ConfirmedPeer(a), messages.first), isNull);
      expect(await sender.sender(messages.first), a);
      expect(await db.history(a, sent: false), hasLength(4));
      expect(await identity.bundles(), hasLength(99));
      final answer = await send(ConfirmedPeer(a), 5);
      await vault.unlock(pin(0));
      expect((await sender.receive(ConfirmedPeer(b), answer))?.text, 'text 5');
      expect(await db.history(b, sent: true), hasLength(4));
      final lateItem = await send(ConfirmedPeer(b), 6);
      final recall = await ratchet.enqueue(
        ConfirmedPeer(b),
        DecryptedPayload(
          messageId: List.filled(16, 7),
          destruct: SelfDestructSignal(messageId: lateItem.deliveryId),
        ),
        DateTime.now().add(const Duration(hours: 1)),
      );
      await vault.unlock(pin(1));
      expect(
        (await sender.receive(ConfirmedPeer(a), recall))?.hasDestruct(),
        isTrue,
      );
      expect(await sender.receive(ConfirmedPeer(a), lateItem), isNull);
      expect(
        (await db.history(a, sent: false)).map((p) => p.text),
        isNot(contains('text 6')),
      );
    },
  );
  test('single file, no public header, decoy update, panic', () async {
    expect(file.lengthSync(), 64 << 20);
    final sample = await file
        .openRead(0, 65536)
        .fold(<int>[], (a, b) => a..addAll(b));
    expect(sample.toSet().length, 256);
    expect(latin1.decode(sample), isNot(contains('SQLite format')));
    await vault.unlock(pin(1));
    final b = await identity.pair();
    await vault.lock();
    final before = file.lastModifiedSync();
    await vault.unlock(pin(1));
    await native('note');
    expect(await db.notes(), hasLength(3));
    await vault.lock();
    expect(file.lastModifiedSync().isAfter(before), isTrue);
    expect(dir.listSync(), hasLength(1));
    expect(await vault.unlock(pin(2)), isTrue);
    expect(await identity.pair(), b);
    await expectLater(vault.unlock(pin(0)), denied);
    expect(await vault.unlock(pin(1)), isTrue);
  });
  test(
    'attempt counter survives lock and erases only enrolled primary',
    () async {
      for (var n = 0; n < 5; n++) {
        await expectLater(vault.unlock(pin(6)), denied);
        await vault.lock();
      }
      await expectLater(vault.unlock(pin(0)), denied);
      expect(await vault.unlock(pin(1)), isTrue);
    },
  );
  test('inactivity tolerates clock steps and rollback', () {
    final p = PanicController(lastReal: 0, observed: 0, days: 2);
    const day = 86400000;
    expect(p.expired(10 * day), isFalse);
    expect(p.expired(day), isFalse);
    expect(p.expired(0), isFalse);
    final restored = PanicController.fromMap(p.toJson());
    expect(restored.expired(2 * day), isFalse);
    expect(restored.expired(2 * day, trustedUtc: 2 * day), isTrue);
  });
  test('confirmed inactivity on startup erases only primary', () async {
    await vault.unlock(pin(0));
    await vault.lock();
    clock = clock.add(const Duration(days: 8));
    await vault.startup(trustedUtc: clock);
    await expectLater(vault.unlock(pin(0)), denied);
    expect(await vault.unlock(pin(1)), isTrue);
    expect(await db.notes(), isNotEmpty);
  });
}
