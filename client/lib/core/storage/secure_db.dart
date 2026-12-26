import 'dart:convert';

import '../../generated/envelope.pb.dart';
import '../crypto/mlkem_ffi.dart';

class SecureDb {
  const SecureDb();
  Future<List<String>> notes() async =>
      (await native('notes') as List).cast<String>();
  Future<void> addNote(String text) async {
    await native('addNote', {'data': base64Encode(utf8.encode(text))});
  }

  Future<bool> hasSession(List<int> pair) async =>
      await native('hasSession', {'peer': base64Encode(pair)}) as bool;
  Future<List<DecryptedPayload>> history(
    List<int> pair, {
    required bool sent,
  }) async => [
    for (final row in await native(sent ? 'sent' : 'inbox', {
      'peer': base64Encode(pair),
    }) as List)
      DecryptedPayload.fromBuffer(base64Decode(row)),
  ];
  Future<List<SealedEnvelope>> pending() async => [
    for (final entry in await native('pending') as List)
      SealedEnvelope.fromBuffer(base64Decode(entry)),
  ];
  Future<void> acknowledge(List<int> id) async {
    await native('ack', {'id': base64Encode(id)});
  }
}
