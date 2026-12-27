import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../../generated/bridge.pb.dart';
import 'channel.dart';

const isReducedThreatModel = true;

Future<RecordChannel> openChannel(
  BridgeConfig config, {
  String? proxy,
  BridgeInviteToken? invite,
}) async {
  if (proxy != null ||
      invite != null ||
      config.pinnedSpkiSha256.isNotEmpty ||
      config.echConfigList.isNotEmpty) {
    throw UnsupportedError(
      'Browser TLS cannot enforce these route requirements',
    );
  }
  if (config.accessKey.length != 32 || config.host.isEmpty || config.port == 0)
    throw const FormatException('Endpoint');
  final path = base64Url.encode(config.accessKey).replaceAll('=', '');
  final channel = WebSocketChannel.connect(
    Uri(scheme: 'wss', host: config.host, port: config.port, path: '/$path'),
  );
  try {
    await channel.ready.timeout(const Duration(seconds: 4));
    return _BrowserChannel(channel);
  } catch (_) {
    channel.sink.close().ignore();
    throw const NetworkUnavailable();
  }
}

class _BrowserChannel implements RecordChannel {
  final WebSocketChannel channel;
  _BrowserChannel(this.channel);
  @override
  Stream<Uint8List> get incoming => channel.stream.map((v) {
    if (v is! List<int> || v.length != 4096)
      throw const FormatException('Frame');
    return Uint8List.fromList(v);
  });
  @override
  Future<void> write(Uint8List frame) async {
    if (frame.length != 4096) throw ArgumentError('Frame');
    channel.sink.add(frame);
  }

  @override
  Future<void> close() async {
    await channel.sink.close();
  }
}
