import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:record/record.dart';

import '../crypto/mlkem_ffi.dart' show secureZero;
import 'voice_analysis.dart';
import 'voice_codec.dart';

class VoiceRecorderEngine {
  final AudioRecorder _mic;
  VoiceRecorderEngine({AudioRecorder? microphone})
    : _mic = microphone ?? AudioRecorder();
  final _levels = StreamController<double>.broadcast();
  Stream<double> get levels => _levels.stream;
  StreamSubscription<Uint8List>? _subscription;
  Timer? _meter;
  Uint8List? _buffer;
  int _used = 0;
  double _peak = 0;
  Future<void>? _opening;
  Future<VoiceClip?>? _finishing;
  bool _closed = false;
  bool get active => _buffer != null;

  static const config = RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: voiceRate,
    numChannels: 1,
    autoGain: true,
    echoCancel: true,
    noiseSuppress: true,
    streamBufferSize: 640,
    androidConfig: AndroidRecordConfig(
      audioSource: AndroidAudioSource.voiceCommunication,
      audioManagerMode: AudioManagerMode.modeInCommunication,
    ),
  );

  Future<void> start(void Function() onFailure) {
    if (_closed || active || _finishing != null)
      throw StateError('Recorder busy');
    _buffer = Uint8List(voiceRate * maxVoiceSeconds * 2);
    _used = 0;
    _peak = 0;
    return _opening = _open(onFailure).whenComplete(() {
      _opening = null;
    });
  }

  Future<void> _open(void Function() onFailure) async {
    try {
      if (!await _mic.hasPermission()) throw StateError('Microphone');
    } catch (_) {
      final buffer = _buffer;
      _buffer = null;
      if (buffer != null) secureZero(buffer);
      rethrow;
    }
    if (!active || _closed) return;
    final stream = await _mic.startStream(config);
    if (!active || _closed) {
      await _mic.cancel();
      return;
    }
    void interrupted() {
      if (active && !_closed) onFailure();
    }

    _subscription = stream.listen(
      _append,
      onError: (Object _) => interrupted(),
      onDone: interrupted,
    );
    _meter = Timer.periodic(const Duration(microseconds: 16667), (_) {
      _levels.add(_peak);
      _peak *= .77;
    });
  }

  void _append(Uint8List bytes) {
    try {
      final buffer = _buffer;
      if (buffer == null) return;
      final n = min(bytes.length, buffer.length - _used);
      buffer.setRange(_used, _used + n, bytes);
      final start = _used ~/ 2;
      _used += n;
      final level = rms(Int16List.sublistView(buffer), start, _used ~/ 2);
      _peak = max(_peak, sqrt(level / 32768));
    } finally {
      secureZero(bytes);
    }
  }

  Future<VoiceClip?> finish({
    required bool send,
    required bool masked,
    required VoiceWarp warp,
  }) {
    if (_finishing != null) return _finishing!;
    return _finishing = _finish(send, masked, warp).whenComplete(() {
      _finishing = null;
    });
  }

  Future<VoiceClip?> _finish(bool send, bool masked, VoiceWarp warp) async {
    final buffer = _buffer;
    if (buffer == null) return null;
    _buffer = null;
    _meter?.cancel();
    _meter = null;
    final sub = _subscription;
    _subscription = null;
    try {
      await _opening;
      if (sub != null) {
        try {
          await _mic.stop();
        } finally {
          await sub.cancel();
        }
      }
      if (!send || _closed) return null;
      if (_used < 3200) throw const NoSpeech();
      // Pass only the used range to the worker.
      final pcm = Uint8List.sublistView(buffer, 0, _used & ~1);
      return await encodeVoice(pcm, masked, warp: warp);
    } finally {
      secureZero(buffer);
    }
  }

  Future<void> dispose() async {
    _closed = true;
    try {
      await finish(send: false, masked: false, warp: const VoiceWarp());
    } finally {
      await _levels.close();
      await _mic.dispose();
    }
  }
}
