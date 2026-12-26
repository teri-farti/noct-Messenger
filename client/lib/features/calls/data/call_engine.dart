import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:uuid/uuid.dart';

import '../../../core/crypto/pqxdh.dart';
import '../../../generated/media_call.pb.dart';
import '../../chats/data/message_engine.dart';

typedef Kind = CallSignal_Kind;

class TurnAccount {
  final String host, user, credential;
  TurnAccount(this.host, this.user, this.credential) {
    if (!RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(host) ||
        user.isEmpty ||
        credential.isEmpty)
      throw ArgumentError('Invalid TURN account');
  }
  Map<String, dynamic> configuration(bool hideIp) => {
    'iceTransportPolicy': hideIp ? 'relay' : 'all',
    'iceServers': [
      {
        'urls': ['turns:$host:443?transport=tcp'],
        'username': user,
        'credential': credential,
      },
    ],
    'sdpSemantics': 'unified-plan',
    'iceCandidatePoolSize': 0,
  };
}

String? relayCandidate(String candidate) {
  final fields = candidate.trim().split(RegExp(r'\s+'));
  if (fields.length < 8 ||
      fields[6] != 'typ' ||
      fields[7] != 'relay' ||
      !fields.first.startsWith('candidate:'))
    return null;
  return fields.take(8).join(' ');
}

String relaySdp(String sdp) {
  final result = <String>[];
  for (final line in sdp.split(RegExp(r'\r?\n'))) {
    if (line.isEmpty || line.startsWith('a=remote-candidates:')) continue;
    if (line.startsWith('a=candidate:')) {
      final c = relayCandidate(line.substring(2));
      if (c != null) result.add('a=$c');
    } else if (line.startsWith('c=IN ')) {
      result.add('c=IN IP4 0.0.0.0');
    } else if (line.startsWith('o=')) {
      result.add(line.replaceFirst(RegExp(r'IN IP[46] .*'), 'IN IP4 0.0.0.0'));
    } else if (line.startsWith('a=rtcp:')) {
      result.add('a=rtcp:9 IN IP4 0.0.0.0');
    } else {
      result.add(line);
    }
  }
  return '${result.join('\r\n')}\r\n';
}

class CallEngine {
  final MessageEngine messages;
  final TurnAccount turn;
  final ConfirmedPeer peer;
  final bool hideIp;
  final List<int> id;
  final List<RTCIceCandidate> _waiting = [];
  final Map<int, String> _parts = {};
  int? _count;
  bool _remote = false;
  RTCPeerConnection? _connection;
  MediaStream? _microphone;
  final _audio = StreamController<MediaStream>.broadcast();
  Stream<MediaStream> get remoteAudio => _audio.stream;
  CallEngine(
    this.messages,
    this.turn,
    this.peer, {
    this.hideIp = true,
    List<int>? callId,
  }) : id = List.unmodifiable(callId ?? const Uuid().v4obj().toBytes()) {
    if (id.length != 16) throw ArgumentError('Call ID');
  }
  // Only invoked after local user consent, including for incoming offers.
  Future<void> start({required bool caller}) async {
    if (_connection != null) throw StateError('Already started');
    final pc = _connection = await createPeerConnection(
      turn.configuration(hideIp),
    );
    try {
      pc.onTrack = (e) {
        if (e.streams.isNotEmpty && !_audio.isClosed)
          _audio.add(e.streams.first);
      };
      pc.onIceCandidate = (c) {
        final raw = c.candidate;
        if (raw == null || raw.isEmpty) return;
        final candidate = hideIp ? relayCandidate(raw) : raw;
        if (candidate == null) return;
        unawaited(
          _emit(
            CallSignal(
              kind: Kind.ICE,
              iceCandidate: candidate,
              sdpMid: c.sdpMid,
              sdpMlineIndex: c.sdpMLineIndex,
            ),
          ).catchError((Object e) {
            if (!_audio.isClosed) _audio.addError(e);
          }),
        );
      };
      final stream = _microphone = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': false,
      });
      for (final track in stream.getAudioTracks()) {
        await pc.addTrack(track, stream);
      }
      if (caller) await _local(await pc.createOffer(), Kind.OFFER);
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<void> _emit(CallSignal s) async {
    s.callId = id;
    s.forceTurn443 = hideIp;
    await messages.signal(peer, s);
  }

  Future<void> _local(RTCSessionDescription description, Kind kind) async {
    await _connection!.setLocalDescription(description);
    final text = hideIp ? relaySdp(description.sdp!) : description.sdp!;
    final count = (text.length + 1699) ~/ 1700;
    if (count > 32) throw const FormatException('SDP too large');
    for (var j = 0; j < count; j++) {
      await _emit(
        CallSignal(
          kind: kind,
          part: j,
          parts: count,
          sdp: text.substring(j * 1700, min((j + 1) * 1700, text.length)),
        ),
      );
    }
  }

  Future<void> receive(ConfirmedPeer sender, CallSignal signal) async {
    if (!listEquals(sender.pair, peer.pair) ||
        !listEquals(signal.callId, id) ||
        signal.forceTurn443 && !hideIp)
      throw const FormatException('Unexpected call');
    final pc = _connection;
    if (pc == null) throw StateError('Call has not been accepted');
    switch (signal.kind) {
      case Kind.END:
        await close();
        return;
      case Kind.ICE:
        final candidate = signal.forceTurn443
            ? relayCandidate(signal.iceCandidate)
            : signal.iceCandidate;
        if (candidate == null ||
            candidate.length > 1024 ||
            _waiting.length >= 128)
          throw const FormatException('ICE');
        final ice = RTCIceCandidate(
          candidate,
          signal.sdpMid,
          signal.sdpMlineIndex,
        );
        if (_remote) {
          await pc.addCandidate(ice);
        } else {
          _waiting.add(ice);
        }
        return;
      case Kind.OFFER:
      case Kind.ANSWER:
        if (_remote ||
            signal.parts < 1 ||
            signal.parts > 32 ||
            signal.part >= signal.parts ||
            signal.sdp.length > 1700 ||
            (_count != null && _count != signal.parts))
          throw const FormatException('SDP');
        _count = signal.parts;
        _parts[signal.part] = signal.sdp;
        if (_parts.length != _count) return;
        final raw = List.generate(_count!, (i) => _parts[i]!).join();
        final offer = signal.kind == Kind.OFFER;
        await pc.setRemoteDescription(
          RTCSessionDescription(raw, offer ? 'offer' : 'answer'),
        );
        _remote = true;
        for (final c in _waiting) {
          await pc.addCandidate(c);
        }
        _waiting.clear();
        if (offer) await _local(await pc.createAnswer(), Kind.ANSWER);
        return;
      default:
        throw const FormatException('Unknown signal');
    }
  }

  Future<void> hangUp() async {
    try {
      await _emit(CallSignal(kind: Kind.END));
    } finally {
      await close();
    }
  }

  Future<void> close() async {
    final pc = _connection;
    _connection = null;
    if (pc != null) {
      pc.onIceCandidate = null;
      pc.onTrack = null;
    }
    for (final track in _microphone?.getTracks() ?? <MediaStreamTrack>[]) {
      await track.stop();
    }
    await _microphone?.dispose();
    _microphone = null;
    await pc?.close();
    await pc?.dispose();
    await _audio.close();
  }
}
