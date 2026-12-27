import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/audio/ui_sound_engine.dart';
import '../../../core/audio/voice_codec.dart';
import '../../../core/audio/voice_recorder_engine.dart';
import '../../../core/crypto/mlkem_ffi.dart' show secureZero;
import '../../../core/widgets/surfaces.dart';
import '../../../providers.dart';

class VoiceInput extends ConsumerStatefulWidget {
  final Future<void> Function(VoiceClip clip) send;
  final VoidCallback stopPlayback;
  final UiSoundEngine sounds;
  const VoiceInput(this.send, this.stopPlayback, this.sounds, {super.key});
  @override
  ConsumerState<VoiceInput> createState() => VoiceInputState();
}

class VoiceInputState extends ConsumerState<VoiceInput> {
  bool masked = false, locked = false, recording = false, busy = false;
  int run = 0;
  Timer? timer;
  int seconds = 0;
  late VoiceRecorderEngine recorder;
  VoiceWarp warp = const VoiceWarp();

  Future<void> _start() async {
    if (recording || busy) return;
    widget.stopPlayback();
    final current = ++run;
    setState(() {
      recording = true;
      seconds = 0;
    });
    try {
      // Keep the start cue out of the microphone stream.
      if (await widget.sounds.play(UiCue.record)) {
        await Future<void>.delayed(const Duration(milliseconds: 95));
      }
      if (!mounted || current != run) return;
      widget.sounds.recording(true);
      await recorder.start(() {
        if (mounted && run == current) _finish(false);
      });
      if (!mounted || current != run) return;
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => seconds++);
        if (seconds >= 120) _finish(true);
      });
    } catch (_) {
      if (mounted && current == run) {
        notice(context, 'Нет доступа к микрофону');
        await _finish(false);
      }
    }
  }

  Future<void> cancel() {
    // Invalidate pending encoding as well as a live microphone stream.
    if (busy) run++;
    return _finish(false);
  }

  Future<void> _finish(bool send) async {
    if (!recording) return;
    final current = ++run;
    timer?.cancel();
    setState(() {
      recording = locked = false;
      busy = true;
    });
    try {
      final clip = await recorder.finish(
        send: send,
        masked: masked,
        warp: warp,
      );
      if (!mounted || current != run) {
        if (clip != null) secureZero(clip.bytes);
        return;
      }
      widget.sounds.recording(false);
      if (clip == null) {
        widget.sounds.emit(UiCue.cancel);
      } else {
        await widget.send(clip);
      }
    } on NoSpeech {
      if (mounted)
        notice(context, 'Речь не обнаружена. Удерживайте микрофон для записи');
    } catch (_) {
      if (mounted && send) notice(context, 'Не удалось обработать запись');
    } finally {
      if (mounted) {
        widget.sounds.recording(false);
        setState(() => busy = false);
      }
    }
  }

  Future<void> _tune() async {
    var pitch = warp.pitch, formant = warp.formant;
    final result = await showModalBottomSheet<VoiceWarp>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, update) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Изменение голоса'),
                const Text('Даже с фильтром голос могут узнать.'),
                Text('Высота тона  ${((pitch - 1) * 100).round()}%'),
                Slider(
                  min: .82,
                  max: 1.18,
                  divisions: 36,
                  value: pitch,
                  onChanged: (v) => update(() => pitch = v),
                ),
                Text('Форманты  ${((formant - 1) * 100).round()}%'),
                Slider(
                  min: .82,
                  max: 1.18,
                  divisions: 36,
                  value: formant,
                  onChanged: (v) => update(() => formant = v),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(
                    ctx,
                    VoiceWarp(pitch: pitch, formant: formant),
                  ),
                  child: const Text('Применить'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && result != null) {
      setState(() {
        warp = result;
        masked = (warp.pitch - 1).abs() + (warp.formant - 1).abs() > .001;
      });
    }
  }

  @override
  void dispose() {
    run++;
    timer?.cancel();
    if (recording || busy) widget.sounds.recording(false);
    if (recording)
      recorder.finish(send: false, masked: false, warp: warp).ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    recorder = ref.watch(recorderProvider);
    if (busy)
      return const SizedBox.square(
        dimension: 32,
        child: CircularProgressIndicator(),
      );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (recording)
          SizedBox(
            width: 24,
            height: 24,
            child: StreamBuilder<double>(
              stream: recorder.levels,
              builder: (_, state) => Center(
                child: SizedBox(
                  width: 18,
                  height: 3 + (state.data ?? 0) * 21,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.error,
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (recording)
          Text(
            '${seconds}с',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (!recording)
          IconButton(
            tooltip: 'Анонимайзер • удерживайте для настройки',
            onLongPress: _tune,
            isSelected: masked,
            icon: const Icon(Icons.graphic_eq),
            selectedIcon: Icon(
              Icons.graphic_eq,
              color: Theme.of(context).colorScheme.secondary,
            ),
            onPressed: () {
              setState(() => masked = !masked);
              notice(
                context,
                masked
                    ? 'Тембр изменён. Голос всё ещё могут узнать.'
                    : 'Оригинальный голос',
              );
            },
          ),
        if (locked) ...[
          IconButton(
            onPressed: () => _finish(false),
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Отменить',
            enableFeedback: false,
          ),
          IconButton(
            onPressed: () => _finish(true),
            icon: const Icon(Icons.send),
            tooltip: 'Отправить запись',
            enableFeedback: false,
          ),
        ] else
          Tooltip(
            message: 'Удерживайте • ↑ закрепить • ← отменить',
            enableFeedback: false,
            child: GestureDetector(
              onLongPressStart: (_) => _start(),
              onLongPressMoveUpdate: (d) {
                if (!recording || locked) return;
                if (d.offsetFromOrigin.dx < -62) {
                  _finish(false);
                } else if (d.offsetFromOrigin.dy < -58) {
                  setState(() => locked = true);
                }
              },
              onLongPressEnd: (_) {
                if (!locked) _finish(true);
              },
              onLongPressCancel: () {
                if (!locked) _finish(false);
              },
              child: SizedBox.square(
                dimension: 46,
                child: Icon(
                  recording ? Icons.mic : Icons.mic_none,
                  color: recording ? Theme.of(context).colorScheme.error : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
