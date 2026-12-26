import 'dart:convert';

import '../../generated/envelope.pb.dart';
import '../crypto/mlkem_ffi.dart';

class SecureDb {
  const SecureDb();
  Future<List<SealedEnvelope>> pending() async => [
    for (final entry in await native('pending') as List)
      SealedEnvelope.fromBuffer(base64Decode(entry)),
  ];
  Future<void> acknowledge(List<int> id) async {
    await native('ack', {'id': base64Encode(id)});
  }
}
