import 'dart:async';
import 'dart:math';

import 'package:fixnum/fixnum.dart';
import 'package:uuid/uuid.dart';

import '../../../core/crypto/double_ratchet.dart';
import '../../../core/crypto/identity_manager.dart';
import '../../../core/crypto/mlkem_ffi.dart';
import '../../../core/crypto/pqxdh.dart';
import '../../../core/crypto/sealed_sender.dart';
import '../../../core/network/bridge_manager.dart';
import '../../../core/network/relay_client.dart';
import '../../../core/network/stealth_client.dart';
import '../../../generated/bridge.pb.dart';
import '../../../generated/envelope.pb.dart';
import '../../../generated/media_call.pb.dart';
import 'jittered_outbox.dart';

class MessageEngine {
  final BridgeManager routes;
  final JitteredOutbox outbox;
  final IdentityManager identity;
  final _events =
      StreamController<(ConfirmedPeer, DecryptedPayload)>.broadcast();
  Stream<(ConfirmedPeer, DecryptedPayload)> get events => _events.stream;
  bool readReceipts = false;
  int _epoch = 0;
  RelayClient? _relay;
  RelayClient get relay => _relay ?? (throw StateError('Offline'));
  bool get online => _relay != null;
  MessageEngine(this.identity, this.routes, this.outbox);

  Future<void> run(
    BridgeConfig config,
    Future<ConfirmedPeer?> Function(List<int> identityPair) resolve, {
    String? proxy,
    bool bridgeOnly = false,
  }) async {
    final mount = currentMount;
    if (mount == 0) throw StateError('Vault locked');
    await stop();
    final epoch = ++_epoch;
    bool running() => epoch == _epoch && mount == currentMount;
    var attempt = 0;
    while (running()) {
      RelayClient? active;
      StreamSubscription<void>? inbox;
      try {
        final socket = await routes.connect(
          config,
          proxy: proxy,
          bridgeOnly: bridgeOnly,
        );
        if (!running()) {
          await socket.close();
          return;
        }
        active = RelayClient(socket, identity);
        await active.login();
        if (!running()) return;
        _relay = active;
        final current = active;
        inbox = current.inbox
            .asyncMap<void>((env) async {
              if (!running()) return;
              final candidate = await const SealedSender().sender(env);
              if (!running()) return;
              final peer = await resolve(candidate);
              if (peer != null && running()) {
                await accept(peer, env);
                if (!running()) return;
                await current.received(env.deliveryId);
                await current.publishIfNeeded();
              }
            })
            .listen(
              null,
              onError: (Object error) {
                if (running() && !_events.isClosed) _events.addError(error);
              },
            );
        _flush();
        await active.publish();
        attempt = 0;
        await active.done;
        final failure = active.failure;
        if (failure != null && failure is! NetworkUnavailable) throw failure;
      } on NetworkUnavailable {
        if (!running()) return;
      } finally {
        if (identical(_relay, active)) _relay = null;
        try {
          await inbox?.cancel();
        } finally {
          await active?.close();
        }
        if (epoch == _epoch) routes.disconnected();
      }
      if (running())
        await Future<void>.delayed(
          Duration(
            milliseconds: Random.secure().nextInt(
              min(60000, 1000 << min(6, attempt++)),
            ),
          ),
        );
    }
  }

  Future<void> stop() async {
    _epoch++;
    final current = _relay;
    _relay = null;
    await current?.close();
    routes.disconnected();
  }

  Future<void> dispose() async {
    await stop();
    await _events.close();
  }

  void _flush() {
    final active = _relay;
    if (active == null) return;
    final mount = currentMount;
    unawaited(
      outbox
          .drain(
            active.store,
            () => identical(active, _relay) && mount == currentMount,
          )
          .catchError((Object e) async {
            if (!_events.isClosed &&
                identical(active, _relay) &&
                currentMount == mount) {
              _events.addError(e);
            }
            await active.close();
          }),
    );
  }

  Future<void> accept(ConfirmedPeer peer, SealedEnvelope env) async {
    final mount = currentMount;
    final p = await const SealedSender().receive(peer, env);
    if (p != null && mount != 0 && currentMount == mount && !_events.isClosed) {
      _events.add((peer, p));
    }
  }

  Future<void> Function(SealedEnvelope item)? broadcast;
  Future<SealedEnvelope> _send(
    ConfirmedPeer peer,
    DecryptedPayload p,
    Duration ttl,
  ) async {
    final mount = currentMount;
    if (mount == 0) throw StateError('Locked');
    final now = DateTime.now();
    if (ttl <= Duration.zero || ttl > const Duration(days: 7))
      throw ArgumentError('TTL');
    p.messageId = const Uuid().v4obj().toBytes();
    p.sentUnixMs = Int64(now.millisecondsSinceEpoch);
    if (peer.firstBundle == null && !await outbox.db.hasSession(peer.pair)) {
      if (currentMount != mount) throw StateError('Profile changed');
      final bundle = await relay.lookup(peer.pair);
      if (bundle == null) throw StateError('No published keys');
      peer = ConfirmedPeer(peer.pair, firstBundle: bundle);
    }
    if (currentMount != mount) throw StateError('Profile changed');
    final item = await const DoubleRatchet().enqueue(peer, p, now.add(ttl));
    if (currentMount != mount) throw StateError('Profile changed');
    _flush();
    if (broadcast != null)
      unawaited(
        broadcast!(item).catchError((Object e) {
          if (!_events.isClosed) _events.addError(e);
        }),
      );
    return item;
  }

  Future<SealedEnvelope> text(
    ConfirmedPeer peer,
    String text, {
    Duration ttl = const Duration(days: 7),
  }) => _send(peer, DecryptedPayload(text: text), ttl);
  Future<SealedEnvelope> signal(ConfirmedPeer peer, CallSignal signal) =>
      _send(peer, DecryptedPayload(call: signal), const Duration(minutes: 2));
  Future<SealedEnvelope> media(
    ConfirmedPeer peer,
    MediaKeyDescriptor descriptor, {
    Duration ttl = const Duration(hours: 48),
  }) => _send(peer, DecryptedPayload(media: descriptor), ttl);
  Future<SealedEnvelope> destroy(ConfirmedPeer peer, List<int> id) => _send(
    peer,
    DecryptedPayload(destruct: SelfDestructSignal(messageId: id)),
    const Duration(days: 7),
  );
  Future<void> markRead(ConfirmedPeer peer, List<int> id) async {
    if (readReceipts)
      await _send(
        peer,
        DecryptedPayload(ack: DeliveryAck(deliveryId: id)),
        const Duration(days: 1),
      );
  }
}
