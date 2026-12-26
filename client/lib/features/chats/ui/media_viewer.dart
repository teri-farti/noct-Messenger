import 'waveform_painter.dart';

import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/audio/voice_codec.dart';
import '../../../core/widgets/surfaces.dart';
import '../../../generated/media_call.pb.dart';

class RamPhoto extends StatefulWidget {
  final Uint8List bytes;
  const RamPhoto(this.bytes, {super.key});
  @override
  State<RamPhoto> createState() => _PhotoState();
}

class _PhotoState extends State<RamPhoto> {
  late final image = MemoryImage(widget.bytes);
  @override
  void dispose() {
    image.evict().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
    ),
    body: Center(
      child: InteractiveViewer(
        minScale: .5,
        maxScale: 6,
        child: Image(image: image),
      ),
    ),
  );
}

class VoicePlayer extends StatefulWidget {
  final VoiceMeta meta;
  final Future<Uint8List> Function() load;
  const VoicePlayer(this.meta, this.load, {super.key});
  @override
  State<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends State<VoicePlayer> {
  AudioPlayer? player;
  int position = 0;
  bool playing = false, busy = false;
  Future<void> _seek(double fraction) async {
    if (busy) return;
    if (player == null) await _play();
    final p = player;
    if (p == null || !mounted) return;
    final target = (fraction * widget.meta.durationMs).round();
    try {
      await p.seek(Duration(milliseconds: target));
      if (mounted) setState(() => position = target);
    } catch (_) {
      if (mounted) notice(context, 'Перемотка недоступна');
    }
  }

  Future<void> _play() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final current = player;
      if (current != null) {
        if (playing) {
          await current.pause();
        } else {
          await current.resume();
        }
        return;
      }
      final decoded = await decodeVoice(await widget.load(), widget.meta);
      if (!mounted) return;
      final p = player = AudioPlayer();
      p.onPositionChanged.listen((d) {
        if (mounted) setState(() => position = d.inMilliseconds);
      });
      p.onPlayerStateChanged.listen((s) {
        if (mounted) setState(() => playing = s == PlayerState.playing);
      });
      await p.setReleaseMode(ReleaseMode.stop);
      await p.play(BytesSource(decoded, mimeType: 'audio/wav'));
    } catch (_) {
      player?.dispose();
      player = null;
      if (mounted) notice(context, 'Запись недоступна');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: playing ? 'Пауза' : 'Слушать',
        onPressed: busy ? null : _play,
        icon: Icon(playing ? Icons.pause : Icons.play_arrow),
      ),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VoiceWaveform(
              widget.meta.waveform48,
              widget.meta.durationMs == 0
                  ? 0
                  : (position / widget.meta.durationMs).clamp(0, 1),
              widget.meta.voiceAnonymized,
              _seek,
            ),
            Text(
              '${position ~/ 1000} / ${widget.meta.durationMs ~/ 1000} с',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    ],
  );
}
