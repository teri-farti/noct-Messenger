import 'dart:async';
import 'dart:math';

import '../../features/bridges/bridge_share_service.dart';
import '../../generated/bridge.pb.dart';
import 'stealth_client.dart';

import 'route_status.dart';
export 'route_status.dart';

typedef ChannelOpener = Future<RecordChannel> Function(
  BridgeConfig config, {
  String? proxy,
  BridgeInviteToken? invite,
});

class BridgeManager {
  final ChannelOpener _open;
  BridgeManager({ChannelOpener open = openChannel}) : _open = open;
  final _changes = StreamController<RouteStatus>.broadcast();
  final List<VerifiedInvite> backups = [];
  int _revision = 0;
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
    bool deferReady = false,
  }) async {
    final revision = ++_revision;
    Future<RecordChannel> connected(
      RecordChannel channel,
      RouteStatus status,
    ) async {
      if (revision != _revision) {
        await channel.close();
        throw const NetworkUnavailable();
      }
      _selected = status;
      if (!deferReady) ready();
      return channel;
    }

    _set(RouteStatus.reconnecting);
    try {
      if (!bridgeOnly) {
        try {
          final socket = await _open(direct, proxy: proxy);
          return await connected(socket, RouteStatus.direct);
        } on NetworkUnavailable {
          /* Only transport failures permit another route. */
        }
      }
      backups.removeWhere((i) => i.expired);
      backups.shuffle(Random.secure());
      while (revision == _revision && backups.isNotEmpty) {
        final route = backups.removeLast();
        try {
          final socket = await _open(
            route.config,
            proxy: proxy,
            invite: route.invite,
          );
          return await connected(socket, RouteStatus.bridge);
        } on NetworkUnavailable {
          continue;
        }
      }
      throw const NetworkUnavailable();
    } catch (_) {
      if (revision == _revision) _set(RouteStatus.offline);
      rethrow;
    }
  }

  RouteStatus _selected = RouteStatus.offline;
  void ready() => _set(_selected);
  void disconnected() {
    _revision++;
    _set(RouteStatus.offline);
  }

  Future<void> dispose() => _changes.close();
}
