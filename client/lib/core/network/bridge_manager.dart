import 'dart:async';
import 'dart:math';

import '../../features/bridges/bridge_share_service.dart';
import '../../generated/bridge.pb.dart';
import 'stealth_client.dart';

enum RouteStatus { direct, bridge, localMesh, reconnecting, offline }

class BridgeManager {
  final _changes = StreamController<RouteStatus>.broadcast();
  final List<VerifiedInvite> backups = [];
  RouteStatus _status = RouteStatus.offline;
  RouteStatus get status => _status;
  Stream<RouteStatus> get changes => _changes.stream;
  void _set(RouteStatus s) {
    _status = s;
    if (!_changes.isClosed) _changes.add(s);
  }

  void mesh(bool enabled) =>
      _set(enabled ? RouteStatus.localMesh : RouteStatus.offline);
  Future<RecordChannel> connect(
    BridgeConfig direct, {
    String? proxy,
    bool bridgeOnly = false,
  }) async {
    _set(RouteStatus.reconnecting);
    try {
      if (!bridgeOnly) {
        try {
          final socket = await openChannel(direct, proxy: proxy);
          _set(RouteStatus.direct);
          return socket;
        } on NetworkUnavailable {
          /* Only transport failures permit another route. */
        }
      }
      backups.removeWhere((i) => i.expired);
      backups.shuffle(Random.secure());
      while (backups.isNotEmpty) {
        final route = backups.removeLast();
        try {
          final socket = await openChannel(
            route.config,
            proxy: proxy,
            invite: route.invite,
          );
          _set(RouteStatus.bridge);
          return socket;
        } on NetworkUnavailable {
          continue;
        }
      }
      throw const NetworkUnavailable();
    } catch (_) {
      _set(RouteStatus.offline);
      rethrow;
    }
  }

  void disconnected() => _set(RouteStatus.offline);
  Future<void> dispose() => _changes.close();
}
