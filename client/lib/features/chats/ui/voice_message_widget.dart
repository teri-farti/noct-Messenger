import 'package:material_ui/material_ui.dart';

import '../../../core/audio/voice_player_engine.dart';
import 'waveform_painter.dart';

class VoiceMessageWidget extends StatelessWidget {
  final VoiceItem item;
  final VoicePlayerEngine player;
  const VoiceMessageWidget(this.item, this.player, {super.key});

  String _time(int ms) =>
      '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final meta = item.meta, active = player.current == item.id;
      final playing = active && player.playing, busy = active && player.busy;
      final pos = active ? player.position : 0;
      return Row(
        children: [
          IconButton(
            tooltip: playing ? 'Пауза' : 'Слушать',
            onPressed: busy ? null : () => player.play(item),
            icon: busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(playing ? Icons.pause : Icons.play_arrow),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VoiceWaveform(
                  meta.waveform48,
                  meta.durationMs == 0
                      ? 0
                      : (pos / meta.durationMs).clamp(0, 1),
                  meta.voiceAnonymized,
                  (f) => player.play(item, seek: f),
                ),
                Text(
                  '${_time(pos)} / ${_time(meta.durationMs)}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: player.cycleSpeed,
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            child: Text('${player.speed.toStringAsFixed(1)}×'),
          ),
        ],
      );
    },
  );
}
