import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import '../../generated/media_call.pb.dart';
import '../crypto/mlkem_ffi.dart' show secureZero;
import 'voice_codec.dart';
import 'voice_player_engine.dart';

enum UiCue {
  send('msg_send', 80),
  active('msg_recv_active', 120),
  background('msg_recv_bg', 280),
  record('voice_start', 90),
  sentVoice('voice_stop', 90),
  cancel('voice_cancel', 100),
  verified('key_verified', 350),
  ring('call_ringtone', 3600),
  reply(null, 0),
  calculator(null, 0);

  const UiCue(this.file, this.ms);
  final String? file;
  final int ms;
}

enum SoundScope { primary, decoy, calculator }

/// One instance per unlock. Closing the owner invalidates outstanding async
/// checks, repeat timers and delayed haptics, even after another unlock.
class UiSoundEngine {
  final SoundScope scope;
  final UiOutput _output;
  bool _quiet, _closed = false, _covered = false, _recording = false;
  int _epoch = 0, _ring = 0;
  Timer? _monitor;
  UiSoundEngine(this.scope, {bool quiet = false, UiOutput? output})
    : _quiet = quiet,
      _output = output ?? UiOutput();

  bool _allowed(UiCue event) =>
      !_closed &&
      !_quiet &&
      !_covered &&
      !_recording &&
      (event == UiCue.calculator
          ? scope == SoundScope.calculator
          : scope == SoundScope.primary);

  void warmUp() {
    if (_allowed(UiCue.send)) _output.preload().ignore();
  }

  void quiet(bool enabled) {
    _quiet = enabled;
    if (enabled) {
      _silence();
    } else {
      warmUp();
    }
  }

  void cover(bool hidden) {
    _covered = hidden;
    if (hidden) _silence();
  }

  void recording(bool active) {
    _recording = active;
    if (active) _silence();
  }

  void close() {
    _closed = true;
    _silence();
  }

  void _silence() {
    _epoch++;
    stopRing();
    _output.stopAll();
  }

  void stopRing() {
    _ring++;
    _monitor?.cancel();
    _monitor = null;
    _output.stop(UiCue.ring);
  }

  void emit(UiCue cue) => play(cue).ignore();

  Future<bool> play(UiCue cue) async {
    if (!_allowed(cue)) return false;
    final ringing = cue == UiCue.ring;
    if (ringing) stopRing();
    final epoch = _epoch, ring = _ring;
    bool valid() =>
        epoch == _epoch && _allowed(cue) && (!ringing || ring == _ring);
    try {
      if (ringing) await _output.preload();
      if (!valid() || !await _output.permitted(cue) || !valid()) return false;
      final played = cue.file != null && _output.start(cue);
      if (ringing && played) {
        _monitor = Timer.periodic(const Duration(milliseconds: 250), (_) async {
          final ok = await _output.permitted(cue).catchError((_) => false);
          if (valid() && !ok) stopRing();
        });
      }
      switch (cue) {
        case UiCue.send:
        case UiCue.sentVoice:
          _output.light();
        case UiCue.record:
          _output.medium();
        case UiCue.cancel:
        case UiCue.verified:
          _output.light();
          await Future<void>.delayed(
            Duration(milliseconds: cue == UiCue.cancel ? 45 : 85),
          );
          if (valid() && await _output.permitted(cue) && valid()) {
            if (cue == UiCue.cancel) {
              _output.click();
            } else {
              _output.medium();
            }
          }
        case UiCue.reply:
        case UiCue.calculator:
          _output.click();
        case UiCue.active:
        case UiCue.background:
        case UiCue.ring:
          break;
      }
      return played;
    } catch (_) {
      // Unavailable session, mixer or mute state must not disrupt messaging.
      return false;
    }
  }
}

/// Only the eight public assets are shared. Never cache user audio here.
class UiOutput {
  static const _channel = MethodChannel('noct/audio');
  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static final _androidReady = <UiCue>{};
  final _androidPlaying = <UiCue>{};
  static final _sources = <UiCue, AudioSource>{};
  static Future<void>? _loading;
  final _handles = <UiCue, SoundHandle>{};

  Future<void> preload() => _loading ??= _load();
  static Future<void> _load() async {
    try {
      for (final cue in UiCue.values) {
        if (cue.file == null ||
            _sources.containsKey(cue) ||
            _androidReady.contains(cue))
          continue;
        final data = await rootBundle.load('assets/sounds/${cue.file}.ogg');
        final wav = await decodeVoice(
          Uint8List.sublistView(data),
          VoiceMeta(codec: VoiceMeta_Codec.OPUS, durationMs: cue.ms),
        );
        try {
          if (_android) {
            await _channel.invokeMethod<void>('uiLoad', {
              'name': cue.file,
              'pcm': Uint8List.sublistView(wav, 44),
            });
            _androidReady.add(cue);
            continue;
          }
          await AudioMixer.start();
          _sources[cue] = await SoLoud.instance.loadMem(
            'ui-${cue.file}.wav',
            wav,
          );
        } finally {
          secureZero(wav);
        }
      }
    } catch (_) {
      _loading = null;
      rethrow;
    }
  }

  Future<bool> permitted(UiCue cue) async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS))
      return true;
    return await _channel.invokeMethod<bool>('uiAllowed', cue.file != null) ??
        false;
  }

  void click() => HapticFeedback.selectionClick().ignore();
  void light() => HapticFeedback.lightImpact().ignore();
  void medium() => HapticFeedback.mediumImpact().ignore();

  bool start(UiCue cue) {
    if (_android) {
      if (!_androidReady.contains(cue)) return false;
      _androidPlaying.add(cue);
      _channel.invokeMethod<void>('uiPlay', cue.file).ignore();
      return true;
    }
    final source = _sources[cue];
    if (source == null) return false;
    stop(cue);
    _handles[cue] = SoLoud.instance.play(source, looping: cue == UiCue.ring);
    return true;
  }

  void stop(UiCue cue) {
    if (_androidPlaying.remove(cue)) {
      _channel.invokeMethod<void>('uiStop', cue.file).ignore();
      return;
    }
    final handle = _handles.remove(cue);
    if (handle == null) return;
    final mixer = SoLoud.instance;
    if (mixer.isInitialized && mixer.getIsValidVoiceHandle(handle)) {
      mixer.setPause(handle, true);
      mixer.stop(handle).ignore();
    }
  }

  void stopAll() {
    for (final cue in [..._handles.keys, ..._androidPlaying]) {
      stop(cue);
    }
  }
}
