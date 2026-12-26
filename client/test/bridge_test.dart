import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:noct/generated/bridge.pb.dart';
import 'package:noct/main.dart';

void main() {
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
