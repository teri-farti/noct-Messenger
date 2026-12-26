import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noct/core/audio/voice_codec.dart';
import 'package:noct/core/crypto/identity_manager.dart';
import 'package:noct/core/crypto/mlkem_ffi.dart';
import 'package:noct/core/storage/secure_db.dart';
import 'package:noct/core/storage/vault_container.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'PIN replacement checks all slots and preserves profile and policy',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final dir = Directory.systemTemp.createTempSync('noct-settings-');
      final store = VaultContainer(dir.path);
      addTearDown(() async {
        await store.lock();
        await dir.delete(recursive: true);
      });
      const db = SecureDb();
      final codes = ['123456', '234567', '345678'];
      await native('prepare', {
        'data': base64Encode([1, 2, 3]),
      });
      await store.create(
        codes.map(utf8.encode).toList(),
        profile: {'name': 'A'},
      );
      await store.startup();
      expect(await store.unlock(utf8.encode(codes[0])), false);
      final pair = await const IdentityManager().pair();
      expect((await db.profile())['name'], 'A');
      await db.saveProfile({'name': 'B'});
      await store.setPolicy(7, 14);
      await expectLater(
        store.replacePin(1, utf8.encode(codes[1]), utf8.encode(codes[2])),
        throwsA(isA<NativeFailure>()),
      );
      for (final i in [2, 1, 0]) {
        await store.replacePin(
          i,
          utf8.encode(codes[i]),
          utf8.encode('9${codes[i]}'),
        );
      }
      await store.lock();
      await store.startup();
      expect(await store.unlock(utf8.encode('9${codes[1]}')), true);
      expect(await db.profile(), isEmpty);
      await native('setActivity', {'activity': true});
      expect(await native('activity'), true);
      await expectLater(store.setPolicy(null, null), throwsStateError);
      await store.lock();
      expect(await store.unlock(utf8.encode('9${codes[0]}')), false);
      expect(await const IdentityManager().pair(), pair);
      expect((await db.profile())['name'], 'B');
      expect((await store.policy()).attempts, 7);
      await store.lock();
      expect(await store.unlock(utf8.encode('9${codes[2]}')), true);
      await store.lock();
      await expectLater(
        store.unlock(utf8.encode('9${codes[0]}')),
        throwsA(isA<NativeFailure>()),
      );
    },
  );
  test('timbre shift uses the recorded samples', () {
    final input = Int16List.fromList(List.generate(100, (i) => i * 100));
    final out = shapeVoice(input);
    expect(out.length, 80);
    expect(out[1], 125);
    expect(out[4], 500);
  });
  test('Opus frame stream round trips with 48 measured levels', () async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (call) async {
      expect(call.method, 'getTemporaryDirectory');
      return Directory('build').absolute.path;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    final samples = Int16List.fromList(
      List.generate(16000, (i) => (i * 221) % 24000 - 12000),
    );
    final clip = await encodeVoice(samples.buffer.asUint8List(), true);
    expect(clip.meta.waveform48.length, 48);
    expect(clip.meta.waveform48.any((n) => n > 0), isTrue);
    expect(clip.meta.voiceAnonymized, isTrue);
    expect(clip.meta.durationMs, 800);
    final wav = await decodeVoice(clip.bytes, clip.meta);
    expect(ascii.decode(wav.take(4).toList()), 'RIFF');
    expect(wav.length, 44 + 800 * 32);
  }, skip: !Platform.isWindows);
}
