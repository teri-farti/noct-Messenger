import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:noct/generated/bridge.pb.dart';
import 'package:noct/main.dart';
import 'package:noct/core/network/bootstrap.dart';

void main() {
  test(
    'direct bootstrap requires a pinned IP and never downgrades explicit ECH',
    () {
      final config = BridgeConfig(
        host: defaultServer,
        port: 443,
        utlsProfile: 'chrome',
        accessKey: List.filled(32, 3),
      );
      Map<String, dynamic> parse() =>
          parseBootstrap(base64Encode(config.writeToBuffer()));
      expect(parse, throwsFormatException);
      config.pinnedSpkiSha256 = List.filled(32, 4);
      expect(parse()['ech'], isFalse);
      config.echConfigList = [1, 2];
      expect(parse, throwsFormatException);
      config.host = 'relay.example.org';
      config.clearPinnedSpkiSha256();
      expect(parse()['ech'], isTrue);
      config.clearEchConfigList();
      expect(parse()['ech'], isFalse);
    },
  );
  test('inspect a serialized bridge without connecting', () {
    final config = BridgeConfig(
      host: 'example.org',
      port: 443,
      utlsProfile: 'chrome',
    );
    expect(
      inspectBridge(base64.encode(config.writeToBuffer())),
      'example.org:443 · chrome',
    );
    expect(inspectBridge('!'), 'Invalid bridge data');
  });
}
