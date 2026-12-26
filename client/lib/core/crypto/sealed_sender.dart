import 'dart:convert';

import '../../generated/envelope.pb.dart';
import 'mlkem_ffi.dart';
import 'pqxdh.dart';

class SealedSender {
  const SealedSender();
  Future<DecryptedPayload?> receive(
    ConfirmedPeer peer,
    SealedEnvelope envelope,
  ) async {
    final raw = await native('receive', {
      'peer': base64Encode(peer.pair),
      'data': base64Encode(envelope.writeToBuffer()),
    });
    return raw == null
        ? null
        : DecryptedPayload.fromBuffer(base64Decode(raw as String));
  }
}
