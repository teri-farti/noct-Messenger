import 'dart:convert';
import 'dart:typed_data';

import '../../generated/envelope.pb.dart';

/// Both public keys must have been confirmed out of band.
class ConfirmedPeer {
  final Uint8List pair;
  final PreKeyBundle? firstBundle;
  ConfirmedPeer(List<int> identity, {this.firstBundle})
    : pair = Uint8List.fromList(identity).asUnmodifiableView() {
    if (identity.length != 64)
      throw ArgumentError('Expected Ed25519 and X25519 public keys');
  }
  Map<String, Object> get fields => {
    'peer': base64Encode(pair),
    if (firstBundle != null)
      'bundle': base64Encode(firstBundle!.writeToBuffer()),
  };
}
