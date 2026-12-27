import 'dart:math';
import 'dart:typed_data';

import 'package:fftea/fftea.dart';

import '../crypto/mlkem_ffi.dart' show secureZero;

/// Ratios are independent. Changing a voice cannot guarantee anonymity.
class VoiceWarp {
  final double pitch, formant;
  const VoiceWarp({this.pitch = 1.14, this.formant = 1.08});
}

/// Takes ownership of this 16 kHz mono view, including on failure.
Int16List shapeVoice(Int16List pcm, [VoiceWarp warp = const VoiceWarp()]) {
  try {
    return _shape(pcm, warp);
  } finally {
    secureZero(Uint8List.sublistView(pcm));
  }
}

Int16List _shape(Int16List pcm, VoiceWarp warp) {
  final p = warp.pitch, f = warp.formant;
  if (!(p >= .8 && p <= 1.2 && f >= .8 && f <= 1.2)) {
    throw ArgumentError('Voice ratio');
  }
  final result = Int16List(pcm.length);
  if (pcm.isEmpty) return result;
  final filtered = Float32List(pcm.length);
  // Compensate for the envelope shift introduced by resampling.
  try {
    _warpEnvelope(pcm, filtered, f / p, p);
    final shifted = Float32List((pcm.length / p).ceil());
    try {
      for (var i = 0; i < shifted.length; i++) {
        final x = i * p, a = x.floor();
        shifted[i] =
            filtered[a] +
            (filtered[min(a + 1, pcm.length - 1)] - filtered[a]) * (x - a);
      }
      _restoreDuration(shifted, result);
      return result;
    } finally {
      secureZero(shifted.buffer.asUint8List());
    }
  } finally {
    secureZero(filtered.buffer.asUint8List());
  }
}

// Overlap-add with a sine window at analysis and synthesis. The smoothed
// magnitude envelope moves while harmonic frequencies and phases stay fixed.
void _warpEnvelope(Int16List pcm, Float32List out, double ratio, double pitch) {
  const size = 512, half = size ~/ 2;
  final fft = FFT(size);
  final bins = Float64x2List(size), env = Float64List(half + 1);
  final window = List.generate(size, (i) => sin(pi * (i + .5) / size));
  try {
    for (var start = -half; start < pcm.length; start += half) {
      for (var i = 0; i < size; i++) {
        final j = start + i;
        bins[i] = Float64x2(
          j < 0 || j >= pcm.length ? 0 : pcm[j] * window[i],
          0,
        );
      }
      fft.inPlaceFft(bins);
      for (var k = 0; k <= half; k++) {
        final b = bins[k];
        env[k] = sqrt(b.x * b.x + b.y * b.y);
      }
      // Two symmetric low-pass passes across frequency smooth the harmonics.
      for (var pass = 0; pass < 2; pass++) {
        for (var k = 1; k <= half; k++) {
          env[k] += .64 * (env[k - 1] - env[k]);
        }
        for (var k = half - 1; k >= 0; k--) {
          env[k] += .64 * (env[k + 1] - env[k]);
        }
      }
      for (var k = 1; k <= half; k++) {
        final at = min(half.toDouble(), k / ratio), a = at.floor();
        final target = env[a] + (env[min(a + 1, half)] - env[a]) * (at - a);
        // Limit boosts in spectral nulls, taper before the new Nyquist.
        final gain =
            ((target + 10) / (env[k] + 10)).clamp(.15, 6.0) *
            ((half - k * pitch) / 12).clamp(0.0, 1.0);
        final b = bins[k].scale(gain);
        bins[k] = b;
        bins[size - k] = Float64x2(b.x, -b.y);
      }
      fft.inPlaceInverseFft(bins);
      for (var i = max(0, -start); i < min(size, pcm.length - start); i++) {
        out[start + i] += bins[i].x * window[i];
      }
    }
  } finally {
    secureZero(bins.buffer.asUint8List());
    secureZero(env.buffer.asUint8List());
  }
}

// WSOLA. Match a 10 ms overlap near each expected analysis position. Search
// on a coarse grid then refine to sample precision. No cumulative drift.
void _restoreDuration(Float32List src, Int16List dst) {
  const hop = 160;
  final rate = src.length / dst.length;
  var prev = -hop;
  int limit(double sample) {
    final x = sample.abs();
    if (x < 26000) return sample.round();
    return (sample.sign * (26000 + 6600 * (1 - exp(-(x - 26000) / 6600))))
        .round();
  }

  for (var i = 0; i < dst.length; i += hop) {
    final expected = (i * rate).round();
    final count = min(hop, dst.length - i);
    final tail = prev + hop;
    var best = min(expected, max(0, src.length - count));
    final overlap = min(count, src.length - tail);
    if (i > 0 && overlap > 0 && rate != 1) {
      var score = double.negativeInfinity;
      void consider(int pos, int stride) {
        if (pos < 0 || pos + count > src.length) return;
        double dot = 0, power = 1, ref = 1;
        for (var j = 0; j < overlap; j += stride) {
          final a = src[tail + j], b = src[pos + j];
          dot += a * b;
          power += b * b;
          ref += a * a;
        }
        final match = dot / sqrt(power * ref) - .0003 * (pos - expected).abs();
        if (match > score) {
          best = pos;
          score = match;
        }
      }

      for (var k = -112; k <= 112; k += 4) {
        consider(expected + k, 3);
      }
      final coarse = best;
      score = double.negativeInfinity;
      for (var k = coarse - 3; k <= coarse + 3; k++) {
        consider(k, 1);
      }
    }
    for (var j = 0; j < count; j++) {
      var v = src[min(best + j, src.length - 1)];
      if (i > 0 && j < overlap) {
        v += (src[tail + j] - v) * (1 - j / overlap);
      }
      dst[i + j] = limit(v);
    }
    prev = best;
  }
}
