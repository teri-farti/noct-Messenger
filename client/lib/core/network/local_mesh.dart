import 'dart:async';
import 'dart:io';

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:nsd/nsd.dart';
import 'package:uuid/uuid.dart';

import '../../generated/bridge.pb.dart';
import '../../generated/envelope.pb.dart';

/// DNS-SD identifies possible endpoints only. The receiver authenticates the
/// sealed envelope before recording delivery, as on the public relay.
class LocalMesh {
  static const _type = '_noct._tcp';
  Registration? _registration;
  Discovery? _discovery;
  ServerSocket? _server;
  final _inbox = StreamController<SealedEnvelope>.broadcast();
  Stream<SealedEnvelope> get inbox => _inbox.stream;
  List<Service> get endpoints => _discovery?.services ?? const [];
  int _active = 0;
  static bool local(InternetAddress ip) {
    final b = ip.rawAddress;
    return ip.isLoopback ||
        ip.isLinkLocal ||
        b.length == 4 &&
            (b[0] == 10 ||
                b[0] == 172 && b[1] >= 16 && b[1] <= 31 ||
                b[0] == 192 && b[1] == 168);
  }

  Future<int> start({bool discover = true}) async {
    if (_server != null) throw StateError('Already bound');
    final s = _server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    s.listen((socket) {
      if (!local(socket.remoteAddress) || _active >= 12) {
        socket.destroy();
        return;
      }
      unawaited(_receive(socket));
    }, onError: _inbox.addError);
    if (discover) {
      try {
        _registration = await register(
          Service(name: const Uuid().v4(), type: _type, port: s.port),
        );
        _discovery = await startDiscovery(_type, ipLookupType: IpLookupType.v4);
      } catch (_) {
        await stop();
        rethrow;
      }
    }
    return s.port;
  }

  Future<void> _receive(Socket socket) async {
    _active++;
    try {
      final bytes = BytesBuilder(copy: false);
      await for (final part in socket.timeout(const Duration(seconds: 3))) {
        if (bytes.length + part.length > 4200) return;
        bytes.add(part);
      }
      final p = LocalMeshPacket.fromBuffer(bytes.takeBytes());
      final env = SealedEnvelope.fromBuffer(p.sealedEnvelope);
      if (p.hopsLeft != 0 ||
          p.packetId.length != 16 ||
          !listEquals(p.packetId, env.deliveryId) ||
          p.sealedEnvelope.length > 4090 ||
          env.expiresUnixMs.toInt() <= DateTime.now().millisecondsSinceEpoch)
        return;
      if (!_inbox.isClosed) _inbox.add(env);
    } on Exception {
      return;
    } finally {
      socket.destroy();
      _active--;
    }
  }

  Future<void> send(InternetAddress host, int port, SealedEnvelope env) async {
    if (!local(host) ||
        env.deliveryId.length != 16 ||
        env.writeToBuffer().length > 4090)
      throw ArgumentError('Local route');
    final s = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 2),
    );
    try {
      s.add(
        LocalMeshPacket(
          packetId: env.deliveryId,
          sealedEnvelope: env.writeToBuffer(),
        ).writeToBuffer(),
      );
      await s.flush();
      await s.close();
    } finally {
      s.destroy();
    }
  }

  Future<void> stop() async {
    await _server?.close();
    _server = null;
    final d = _discovery;
    _discovery = null;
    final r = _registration;
    _registration = null;
    try {
      if (d != null) await stopDiscovery(d);
    } finally {
      if (r != null) await unregister(r);
    }
  }

  Future<void> dispose() async {
    await stop();
    await _inbox.close();
  }
}
