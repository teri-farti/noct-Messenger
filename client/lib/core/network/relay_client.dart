import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:protobuf/protobuf.dart';

import '../../generated/bridge.pb.dart';
import '../../generated/envelope.pb.dart';
import '../../generated/media_call.pb.dart';
import '../crypto/identity_manager.dart';
import '../crypto/mlkem_ffi.dart';
import 'channel.dart';

typedef Op = RelayControl_Operation;

Uint8List address(List<int> pair) => Uint8List.fromList(
  sha256.convert([...ascii.encode('Noct/Address/v1'), ...pair]).bytes,
);

final _random = Random.secure();
Uint8List frame(int kind, [GeneratedMessage? body]) {
  final data = body?.writeToBuffer() ?? Uint8List(0);
  if (data.length > 4090 || kind < 0 || kind > 6 || (kind == 0) != data.isEmpty)
    throw const FormatException('Frame');
  final result = Uint8List(4096);
  result.setAll(0, [
    78,
    67,
    1,
    kind,
    data.length >> 8,
    data.length & 255,
    ...data,
  ]);
  for (int n = data.length + 6; n < 4096; n++) {
    result[n] = _random.nextInt(256);
  }
  return result;
}

class RelayClient {
  final RecordChannel channel;
  final IdentityManager identity;
  final _inbox = StreamController<SealedEnvelope>();
  final _done = Completer<void>();
  final _challenge = Completer<RelayControl>();
  Object? _failure;
  Completer<GeneratedMessage>? _response;
  late final StreamSubscription<Uint8List> _input;
  Future<void> _tail = Future.value();
  final _mediaInterval = Stopwatch();
  bool _closed = false;
  RelayClient(this.channel, this.identity) {
    _challenge.future.ignore();
    _input = channel.incoming.listen(
      (raw) {
        try {
          _parse(raw);
        } catch (e) {
          _failed(e);
        }
      },
      onError: _failed,
      onDone: () => _failed(const NetworkUnavailable()),
    );
  }
  Stream<SealedEnvelope> get inbox => _inbox.stream;
  Future<void> get done => _done.future;
  Object? get failure => _failure;
  void _failed(Object error) {
    if (_closed) return;
    _failure = error;
    if (!_challenge.isCompleted) _challenge.completeError(error);
    if (_response?.isCompleted == false) _response!.completeError(error);
    unawaited(close());
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_challenge.isCompleted)
      _challenge.completeError(const NetworkUnavailable());
    if (_response?.isCompleted == false)
      _response!.completeError(const NetworkUnavailable());
    try {
      await channel.close();
    } finally {
      unawaited(_input.cancel());
      unawaited(_inbox.close());
      if (!_done.isCompleted) _done.complete();
    }
  }

  void _parse(Uint8List raw) {
    if (raw.length != 4096 || raw[0] != 78 || raw[1] != 67 || raw[2] != 1)
      throw const FormatException('Record');
    final n = ByteData.sublistView(raw).getUint16(4);
    final body = Uint8List.sublistView(raw, 6, n + 6);
    if (raw[3] == 0 && n == 0) {
      unawaited(channel.write(frame(0)).catchError(_failed));
      return;
    }
    if (n == 0) throw const FormatException('Empty');
    if (raw[3] == 2) {
      _inbox.add(SealedEnvelope.fromBuffer(body));
      return;
    }
    final GeneratedMessage value = switch (raw[3]) {
      1 => PreKeyBundle.fromBuffer(body),
      3 => MediaChunkUpload.fromBuffer(body),
      6 => RelayControl.fromBuffer(body),
      _ => throw const FormatException('Kind'),
    };
    if (value is RelayControl && value.op == Op.CHALLENGE) {
      _challenge.complete(value);
      return;
    }
    if (_response == null || _response!.isCompleted)
      throw const FormatException('Unexpected response');
    _response!.complete(value);
  }

  // Requests are serialized because prekey responses do not carry request IDs.
  Future<GeneratedMessage> _ask(int k, GeneratedMessage msg) {
    final result = _tail.then((_) async {
      // Leave space for receipts under the relay's 128 records/s limit,
      // including on low-latency links. Count the previous round trip.
      if (k == 3 || msg is RelayControl && msg.op == Op.FETCH) {
        if (_mediaInterval.isRunning) {
          final wait = 10000 - _mediaInterval.elapsedMicroseconds;
          if (wait > 0)
            await Future<void>.delayed(Duration(microseconds: wait));
        }
        _mediaInterval
          ..reset()
          ..start();
      }
      if (_closed) throw const NetworkUnavailable();
      final slot = _response = Completer<GeneratedMessage>();
      try {
        final replies = await Future.wait<Object?>([
          slot.future.timeout(const Duration(seconds: 15)),
          channel.write(frame(k, msg)),
        ], eagerError: true);
        return replies.first as GeneratedMessage;
      } catch (_) {
        await close();
        rethrow;
      } finally {
        _response = null;
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<RelayControl> _expect(
    int kind,
    GeneratedMessage msg,
    Op op, {
    List<int>? id,
  }) async {
    final v = await _ask(kind, msg);
    if (v is! RelayControl || v.op != op || id != null && !listEquals(id, v.id))
      throw const FormatException('Unexpected reply');
    return v;
  }

  Future<void> login() async {
    final c = await _challenge.future.timeout(const Duration(seconds: 8));
    final pair = await identity.pair();
    final counter = await native('work', {
      'peer': base64Encode(pair),
      'data': base64Encode(c.id),
      'size': c.offset,
    }) as int;
    await _expect(
      6,
      RelayControl(
        op: Op.LOGIN,
        id: pair,
        proof: await identity.authenticate(c.id),
        counter: Int64(counter),
      ),
      Op.READY,
      id: address(pair),
    );
  }

  Future<void> publish() async {
    await native('published');
    for (final b in await identity.bundles()) {
      await _expect(1, b, Op.PUBLISHED);
    }
  }

  Future<void> publishIfNeeded() async {
    if (await native('refilled') == true) await publish();
  }

  Future<BridgeConfig> config() async => BridgeConfig.fromBuffer(
    (await _expect(6, RelayControl(op: Op.CONFIG), Op.CONFIG)).id,
  );
  Future<PreKeyBundle?> lookup(List<int> pair) async {
    final v = await _ask(6, RelayControl(op: Op.LOOKUP, id: address(pair)));
    if (v is RelayControl && v.op == Op.MISSING) return null;
    if (v is! PreKeyBundle ||
        !listEquals([...v.identityEd25519, ...v.identityX25519], pair))
      throw const FormatException('Identity changed');
    return v;
  }

  Future<void> store(SealedEnvelope env) async {
    await _expect(2, env, Op.STORED, id: env.deliveryId);
  }

  Future<void> received(List<int> id) =>
      channel.write(frame(6, RelayControl(op: Op.RECEIVED, id: id)));
  Future<int> upload(MediaChunkUpload chunk) async =>
      (await _expect(3, chunk, Op.OFFSET, id: chunk.mediaId)).offset;
  Future<MediaChunkUpload> download(List<int> id, int index) async {
    final v = await _ask(6, RelayControl(op: Op.FETCH, id: id, offset: index));
    if (v is! MediaChunkUpload ||
        !listEquals(id, v.mediaId) ||
        v.index != index)
      throw const FormatException('Missing chunk');
    return v;
  }

  Future<void> complete(List<int> id) =>
      channel.write(frame(6, RelayControl(op: Op.COMPLETE, id: id)));
}
