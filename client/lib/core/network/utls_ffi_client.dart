import 'dart:convert';
import 'dart:typed_data';

import '../../generated/bridge.pb.dart';
import '../crypto/mlkem_ffi.dart';
import 'channel.dart';

const isReducedThreatModel = false;

Future<RecordChannel> openChannel(
  BridgeConfig config, {
  String? proxy,
  BridgeInviteToken? invite,
}) async {
  try {
    final handle = await native('connect', {
      'data': base64Encode(config.writeToBuffer()),
      'proxy': proxy ?? '',
      if (invite != null) 'invite': base64Encode(invite.writeToBuffer()),
    });
    return UtlsFfiClient._(handle as int);
  } on NativeFailure catch (e) {
    if (e.code == 'network') throw const NetworkUnavailable();
    rethrow;
  }
}

class UtlsFfiClient implements RecordChannel {
  final int _id;
  bool _closed = false;
  UtlsFfiClient._(this._id);
  @override
  late final Stream<Uint8List> incoming = _read();
  Stream<Uint8List> _read() async* {
    while (!_closed) {
      try {
        final frame = await nativeBytes('read', {'handle': _id});
        if (_closed) return;
        yield frame;
      } on NativeFailure catch (e) {
        if (_closed) return;
        if (e.code == 'network') throw const NetworkUnavailable();
        rethrow;
      }
    }
  }

  @override
  Future<void> write(Uint8List frame) async {
    if (_closed) throw StateError('Closed');
    try {
      await native('write', {'handle': _id, 'data': base64Encode(frame)});
    } on NativeFailure catch (e) {
      if (e.code == 'network') throw const NetworkUnavailable();
      rethrow;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await native('close', {'handle': _id});
  }
}
