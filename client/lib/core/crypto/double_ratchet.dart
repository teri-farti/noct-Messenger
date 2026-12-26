import 'dart:convert';

import '../../generated/envelope.pb.dart';
import 'mlkem_ffi.dart';
import 'pqxdh.dart';

/// The native transaction advances the ratchet and persists the sealed outbox
/// item together. It never exports a root key, chain key or skipped key.
class DoubleRatchet {
  const DoubleRatchet();
  Future<SealedEnvelope> enqueue(
    ConfirmedPeer peer,
    DecryptedPayload payload,
    DateTime expires,
  ) async => SealedEnvelope.fromBuffer(
    await nativeBytes('send', {
      ...peer.fields,
      'data': base64Encode(payload.writeToBuffer()),
      'expires': expires.millisecondsSinceEpoch,
    }),
  );
}
