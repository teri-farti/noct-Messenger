import 'dart:convert';
import 'dart:io';

import '../../generated/bridge.pb.dart';

const defaultServer = '94.249.171.83';

/// An operator-provisioned capability, never obtained from the untrusted site.
Map<String, dynamic> parseBootstrap(String source) {
  try {
    if (source.length > 96000) throw const FormatException();
    final cfg = BridgeConfig.fromBuffer(base64Decode(source.trim()));
    final ip = InternetAddress.tryParse(cfg.host) != null;
    if (cfg.accessKey.length != 32 ||
        cfg.port != 443 ||
        !RegExp(r'^[a-zA-Z0-9.-]{1,253}$').hasMatch(cfg.host) ||
        !['chrome', 'firefox'].contains(cfg.utlsProfile) ||
        cfg.upstream.isNotEmpty ||
        cfg.inviteId.isNotEmpty ||
        cfg.pinnedSpkiSha256.length != (ip ? 32 : 0) ||
        cfg.echConfigList.length > 65537 ||
        ip && cfg.echConfigList.isNotEmpty) {
      throw const FormatException();
    }
    return {
      'host': cfg.host,
      'tls': cfg.utlsProfile,
      'access': base64Encode(cfg.accessKey),
      'pin': base64Encode(cfg.pinnedSpkiSha256),
      'ech': cfg.echConfigList.isNotEmpty,
      'config': base64Encode(cfg.echConfigList),
    };
  } catch (_) {
    throw const FormatException(
      'Проверьте содержимое client.noct и SPKI сервера.',
    );
  }
}
