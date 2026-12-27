import 'dart:math';
import 'dart:typed_data';

const voiceRate = 16000, voiceFrame = 320, maxVoiceSeconds = 120;

double rms(Int16List samples, int from, int end) {
  double sum = 0;
  for (var j = from; j < end; j++) {
    sum += samples[j] * samples[j];
  }
  return end > from ? sqrt(sum / (end - from)) : 0;
}

/// Energy VAD in 10 ms blocks. Keep 60 ms of context and all internal pauses.
/// Returns a view so trimming doesn't duplicate the original recording.
Int16List trimVoice(Int16List pcm) {
  const block = voiceRate ~/ 100;
  final energy = <double>[
    for (var i = 0; i < pcm.length; i += block)
      rms(pcm, i, min(pcm.length, i + block)),
  ];
  if (energy.length < 3) return Int16List(0);
  final sorted = [...energy]..sort();
  final floor = sorted[sorted.length ~/ 8];
  final threshold = max(96.0, min(floor * 2.8, sorted.last * .32));
  int first = -1, last = -1, run = 0;
  for (var i = 0; i < energy.length; i++) {
    run = energy[i] >= threshold ? run + 1 : 0;
    if (run >= 3) {
      if (first < 0) first = i - 2;
      last = i;
    }
  }
  if (first < 0) return Int16List(0);
  return Int16List.sublistView(
    pcm,
    max(0, first - 6) * block,
    min(pcm.length, (last + 7) * block),
  );
}

Uint8List voiceWaveform(Int16List samples) {
  final levels = Uint8List(48);
  for (var i = 0; i < levels.length; i++) {
    final energy = rms(
      samples,
      i * samples.length ~/ 48,
      (i + 1) * samples.length ~/ 48,
    );
    levels[i] = (255 * sqrt(energy / 32768)).round().clamp(0, 255);
  }
  return levels;
}
