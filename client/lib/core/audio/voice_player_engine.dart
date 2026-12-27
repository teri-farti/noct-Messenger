import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import '../../generated/media_call.pb.dart';
import '../crypto/mlkem_ffi.dart' show secureZero;
import 'voice_codec.dart';

class AudioMixer {
  static Future<void>? _ready;
  static Future<void> start() => _ready ??= _init();
  static Future<void> _init() async {
    try {
      await SoLoud.instance.init(
        sampleRate: 48000,
        bufferSize: 256,
        // SoLoud only applies communication attributes on Android's regular
        // mixer. Short Android UI cues have a separate low-latency AudioTrack.
        lowLatency: kIsWeb || defaultTargetPlatform != TargetPlatform.android,
        androidAAudioAttributes: AndroidAAudioAttributes.voiceCommunication,
      );
    } catch (_) {
      _ready = null;
      rethrow;
    }
  }
}

typedef VoiceItem = ({
  int id,
  VoiceMeta meta,
  Future<Uint8List> Function() load,
});

/// A single transport per conversation. Queue order comes from the timeline,
/// independent of which bubbles are mounted in the scrolling list.
class VoicePlayerEngine extends ChangeNotifier {
  final VoiceItem? Function(int) next;
  final VoidCallback onFailure;
  VoicePlayerEngine(this.next, this.onFailure);
  final _mixer = SoLoud.instance;
  static const _channel = MethodChannel('noct/audio');
  static int _sourceId = 0;
  static const speeds = [1.0, 1.5, 2.0];
  int? current;
  int position = 0, _generation = 0;
  double speed = 1;
  bool busy = false, playing = false, _disposed = false;
  AudioSource? _source;
  SoundHandle? _handle;
  Timer? _timer;

  Future<void> _route(bool active) async {
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS))
      return;
    await _channel.invokeMethod<void>('voice', active);
  }

  void cycleSpeed() {
    speed = speeds[(speeds.indexOf(speed) + 1) % speeds.length];
    final h = _handle;
    if (h != null) _mixer.setRelativePlaySpeed(h, speed);
    notifyListeners();
  }

  Future<void> play(VoiceItem item, {double? seek}) async {
    if (_disposed || (busy && current == item.id)) return;
    final same = current == item.id && _handle != null;
    if (!same) _release();
    final generation = ++_generation;
    current = item.id;
    busy = true;
    notifyListeners();
    try {
      if (!same) {
        final bytes = await item.load();
        if (generation != _generation) return;
        final wav = await decodeVoice(bytes, item.meta);
        try {
          if (generation != _generation) return;
          await AudioMixer.start();
          if (generation != _generation) return;
          final source = await _mixer.loadMem('voice-${++_sourceId}.wav', wav);
          if (generation != _generation) {
            await _mixer.disposeSource(source);
            return;
          }
          _source = source;
          _handle = _mixer.play(
            source,
            paused: true,
            scale: speed,
            preservePitch: PreservePitchMode.speech,
          );
        } finally {
          secureZero(wav);
        }
      }
      final h = _handle!;
      if (seek != null) {
        final target = (item.meta.durationMs * seek.clamp(0, 1)).round();
        await _mixer.seek(h, Duration(milliseconds: target));
        if (generation != _generation) return;
        position = target;
      }
      if (!same || seek == null) {
        final resume = !playing;
        if (!resume) _mixer.setPause(h, true);
        await _route(resume);
        if (generation != _generation) return;
        if (resume) _mixer.setPause(h, false);
        playing = resume;
      }
      _timer?.cancel();
      if (playing) {
        _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
          if (busy || generation != _generation) return;
          if (!_mixer.getIsValidVoiceHandle(h)) {
            final following = next(item.id);
            stop();
            if (following != null) unawaited(play(following));
          } else {
            position = _mixer.getPosition(h).inMilliseconds;
            notifyListeners();
          }
        });
      }
    } catch (_) {
      if (generation == _generation) {
        stop();
        onFailure();
      }
    } finally {
      if (generation == _generation) {
        busy = false;
        notifyListeners();
      }
    }
  }

  void _release() {
    _timer?.cancel();
    final source = _source;
    if (source != null) {
      final h = _handle;
      if (h != null && _mixer.getIsValidVoiceHandle(h))
        _mixer.setPause(h, true);
      _mixer.disposeSource(source).ignore();
      _route(false).ignore();
    }
    _handle = null;
    _source = null;
    position = 0;
    current = null;
    playing = busy = false;
  }

  void stop() {
    _generation++;
    _release();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
