import 'dart:convert';

import '../../generated/envelope.pb.dart';
import '../crypto/mlkem_ffi.dart';

class TimelineEntry {
  final int seq, expires;
  final bool sent;
  final DecryptedPayload payload;
  TimelineEntry(Map row)
    : seq = row['Seq'],
      expires = row['Expires'],
      sent = row['Sent'],
      payload = DecryptedPayload.fromBuffer(base64Decode(row['Data']));
}

class SecureDb {
  Future<List<TimelineEntry>> page(List<int> pair, {int before = 0}) async => [
    for (final row in await native('page', {
      'peer': base64Encode(pair),
      'handle': before,
    }) as List)
      TimelineEntry(row),
  ];
  Future<Map<String, dynamic>> profile() async =>
      jsonDecode(utf8.decode(await nativeBytes('profile')));
  Future<void> saveProfile(Map<String, dynamic> data) async {
    await native('saveProfile', {
      'data': base64Encode(utf8.encode(jsonEncode(data))),
    });
  }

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
