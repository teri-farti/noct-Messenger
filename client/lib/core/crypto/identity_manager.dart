import 'dart:convert';
import 'dart:typed_data';

import '../../generated/envelope.pb.dart';
import 'mlkem_ffi.dart';

class IdentityManager {
  const IdentityManager();
  Future<Uint8List> pair() => nativeBytes('pair');
  Future<String> safetyNumber(List<int> peer) async =>
      await native('safety', {'peer': base64Encode(peer)}) as String;
  Future<List<PreKeyBundle>> bundles() async => [
    for (final b in await native('bundles') as List)
      PreKeyBundle.fromBuffer(base64Decode(b)),
  ];
  Future<Uint8List> authenticate(List<int> nonce) =>
      nativeBytes('Auth', {'data': base64Encode(nonce)});
  Future<Uint8List> signInvite(List<int> bytes) =>
      nativeBytes('Invite', {'data': base64Encode(bytes)});
}
