import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';

import '../../../core/audio/voice_codec.dart';
import '../../../core/widgets/surfaces.dart';
import '../../../providers.dart';

class VoiceInput extends ConsumerStatefulWidget {
  final Future<void> Function(VoiceClip clip) send;
  const VoiceInput(this.send, {super.key});
  @override
  ConsumerState<VoiceInput> createState() => _VoiceInputState();
}

class _VoiceInputState extends ConsumerState<VoiceInput> {
  bool masked = false, locked = false, recording = false, busy = false;
  int run = 0;
  final raw = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? sub;
  Timer? timer;
  int seconds = 0;
  late AudioRecorder recorder;
  Future<void> _start() async {
    if (recording || busy) return;
    final current = ++run;
    setState(() {
      recording = true;
      seconds = 0;
    });
    try {
      if (!await recorder.hasPermission()) throw StateError('Permission');
      if (!mounted || current != run) return;
      final stream = await recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );
      if (!mounted || current != run) {
        await recorder.cancel();
        return;
      }
      sub = stream.listen((bytes) {
        if (raw.length + bytes.length <= 3840000) raw.add(bytes);
      }, onError: (_) => _finish(false));
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => seconds++);
        if (seconds >= 120) _finish(true);
      });
    } catch (_) {
      if (mounted && current == run) {
        notice(context, 'Нет доступа к микрофону');
        _finish(false);
      }
    }
  }

  Future<void> _finish(bool send) async {
    if (!recording) return;
    run++;
    timer?.cancel();
    setState(() {
      recording = false;
      locked = false;
      busy = true;
    });
    try {
      await recorder.stop();
      await sub?.cancel();
      sub = null;
      final pcm = raw.takeBytes();
      try {
        if (send && mounted) {
          if (pcm.length < 3200) {
            notice(context, 'Удерживайте микрофон для записи');
            return;
          }
          final clip = await encodeVoice(pcm, masked);
          if (mounted) await widget.send(clip);
        }
      } finally {
        pcm.fillRange(0, pcm.length, 0);
      }
    } catch (_) {
      if (mounted) notice(context, 'Не удалось обработать запись');
    } finally {
      raw.clear();
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    run++;
    timer?.cancel();
    sub?.cancel();
    if (recording) recorder.cancel().ignore();
    raw.clear();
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
          Text(
            '${seconds}с',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (!recording)
          IconButton(
            tooltip: 'Анонимайзер голоса',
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
          ),
          IconButton(
            onPressed: () => _finish(true),
            icon: const Icon(Icons.send),
            tooltip: 'Отправить запись',
          ),
        ] else
          Tooltip(
            message: 'Удерживайте • ↑ закрепить • ← отменить',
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
