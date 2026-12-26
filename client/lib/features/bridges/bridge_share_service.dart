import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:fixnum/fixnum.dart';
import 'package:uuid/uuid.dart';

import '../../generated/bridge.pb.dart';
import '../../core/crypto/identity_manager.dart';

Uint8List _signed(List<int> config, int expiry) => Uint8List.fromList([
  ...config,
  ...(ByteData(8)..setUint64(0, expiry)).buffer.asUint8List(),
]);

class VerifiedInvite {
  final BridgeInviteToken invite;
  final BridgeConfig config;
  bool get expired =>
      invite.expiresUnixMs.toInt() <= DateTime.now().millisecondsSinceEpoch;
  VerifiedInvite._(this.invite, this.config);
}

class BridgeShareService {
  final IdentityManager identity;
  const BridgeShareService(this.identity);
  Future<String> create(BridgeConfig endpoint, Duration lifetime) async {
    if (lifetime <= Duration.zero || lifetime > const Duration(days: 7))
      throw ArgumentError('Invite lifetime');
    final cfg = BridgeConfig.fromBuffer(endpoint.writeToBuffer())
      ..inviteId = const Uuid().v4obj().toBytes();
    _validate(cfg);
    final expiry = DateTime.now().add(lifetime).millisecondsSinceEpoch;
    final access = Uint8List.fromList(cfg.accessKey);
    cfg
      ..clearAccessKey()
      ..accessKeySha256 = sha256.convert(access).bytes;
    final raw = cfg.writeToBuffer();
    final signature = await identity.signInvite(_signed(raw, expiry));
    return base64UrlEncode(
      BridgeProvisioning(
        invite: BridgeInviteToken(
          encodedConfig: raw,
          expiresUnixMs: Int64(expiry),
          signatureEd25519: signature,
        ),
        accessKey: access,
      ).writeToBuffer(),
    );
  }

  Future<VerifiedInvite> import(String encoded, List<int> issuer) =>
      Isolate.run(() async {
        if (encoded.length > 11000 || issuer.length != 32)
          throw const FormatException('Invite');
        final share = BridgeProvisioning.fromBuffer(base64Url.decode(encoded));
        final inv = share.invite;
        final expires = inv.expiresUnixMs.toInt();
        final now = DateTime.now();
        if (expires <= now.millisecondsSinceEpoch ||
            expires > now.add(const Duration(days: 7)).millisecondsSinceEpoch ||
            !await Ed25519().verify(
              [
                ...ascii.encode('Noct/Invite/v1'),
                ..._signed(inv.encodedConfig, expires),
              ],
              signature: Signature(
                inv.signatureEd25519,
                publicKey: SimplePublicKey(issuer, type: KeyPairType.ed25519),
              ),
            ))
          throw const FormatException('Untrusted invite');
        final cfg = BridgeConfig.fromBuffer(inv.encodedConfig);
        if (cfg.hasAccessKey() ||
            share.accessKey.length != 32 ||
            !listEquals(
              cfg.accessKeySha256,
              sha256.convert(share.accessKey).bytes,
            )) {
          throw const FormatException('Invalid origin capability');
        }
        cfg.accessKey = share.accessKey;
        _validate(cfg);
        inv.freeze();
        cfg.freeze();
        return VerifiedInvite._(inv, cfg);
      });
  static void _validate(BridgeConfig c) {
    final host = RegExp(r'^[a-zA-Z0-9.-]{1,253}$');
    if (!host.hasMatch(c.host) ||
        !host.hasMatch(c.upstream) ||
        c.port != 443 ||
        c.inviteId.length != 16 ||
        c.accessKey.length != 32 ||
        c.echConfigList.length > 3502 ||
        !['chrome', 'firefox'].contains(c.utlsProfile))
      throw const FormatException('Bridge route');
  }
}
