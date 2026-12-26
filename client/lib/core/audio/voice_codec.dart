import '../worker.dart';

import 'dart:math';
import 'dart:typed_data';

import 'package:opus_dart/opus_dart.dart';

import 'opus_native.dart' if (dart.library.js_interop) 'opus_browser.dart';

import '../../generated/media_call.pb.dart';

typedef VoiceClip = ({Uint8List bytes, VoiceMeta meta});
const _rate = 16000, _frame = 320;
// A small resampling shift moves pitch and formants together. This changes
// duration and timbre and does not guarantee speaker anonymity.
Int16List shapeVoice(Int16List pcm) {
  final result = Int16List((pcm.length * 0.8).floor());
  for (var i = 0; i < result.length; i++) {
    final x = i * 1.25, lo = x.floor(), t = x - lo;
    result[i] = (pcm[lo] * (1 - t) + pcm[min(lo + 1, pcm.length - 1)] * t)
        .round();
  }
  return result;
}

Future<VoiceClip> encodeVoice(Uint8List raw, bool masked) async {
  await loadCodec();
  return runWorker(() async {
    if (raw.length < 640 || raw.length > _rate * 120 * 2 || raw.length.isOdd)
      throw const FormatException('PCM');
    await initCodec();
    final source = Int16List.sublistView(raw);
    final samples = masked ? shapeVoice(source) : source;
    final levels = Uint8List(48);
    final encoder = SimpleOpusEncoder(
      sampleRate: _rate,
      channels: 1,
      application: Application.voip,
    );
    final builder = BytesBuilder(copy: false);
    try {
      for (int i = 0; i < samples.length; i += _frame) {
        final frame = Int16List(_frame)
          ..setRange(0, min(samples.length - i, _frame), samples, i);
        for (int j = 0; j < _frame && i + j < samples.length; j++) {
          final band = (i + j) * 48 ~/ samples.length;
          levels[band] = max(
            levels[band],
            min(255, (sqrt(frame[j].abs() / 32768) * 255).round()),
          );
        }
        final packet = encoder.encode(input: frame);
        builder.add([packet.length >> 8, packet.length & 255]);
        builder.add(packet);
      }
      return (
        bytes: builder.takeBytes(),
        meta: VoiceMeta(
          durationMs: ((samples.length + 319) ~/ 320) * 20,
          waveform48: levels,
          codec: VoiceMeta_Codec.OPUS,
          voiceAnonymized: masked,
        ),
      );
    } finally {
      encoder.destroy();
      samples.fillRange(0, samples.length, 0);
      raw.fillRange(0, raw.length, 0);
    }
  });
}

Future<Uint8List> decodeVoice(Uint8List bytes, VoiceMeta meta) async {
  await loadCodec();
  return runWorker(() async {
    if (meta.codec != VoiceMeta_Codec.OPUS ||
        meta.durationMs > 120000 ||
        meta.durationMs == 0 ||
        meta.durationMs % 20 != 0 ||
        bytes.length > 8 << 20)
      throw const FormatException('Voice');
    await initCodec();
    final decoder = SimpleOpusDecoder(sampleRate: _rate, channels: 1);
    final length = meta.durationMs * 32;
    final wav = ByteData(44 + length)
      ..setUint32(0, 0x52494646)
      ..setUint32(4, 36 + length, Endian.little)
      ..setUint32(8, 0x57415645)
      ..setUint32(12, 0x666d7420)
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, _rate, Endian.little)
      ..setUint32(28, _rate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(36, 0x64617461)
      ..setUint32(40, length, Endian.little);
    final out = wav.buffer.asInt16List(44);
    int offset = 0;
    try {
      for (int i = 0; i < bytes.length;) {
        if (i + 2 > bytes.length)
          throw const FormatException('Truncated packet');
        final n = (bytes[i] << 8) | bytes[i + 1];
        i += 2;
        if (n == 0 || n > 1275 || i + n > bytes.length)
          throw const FormatException('Opus frame');
        final samples = decoder.decode(
          input: Uint8List.sublistView(bytes, i, i + n),
        );
        if (samples.length != _frame) throw const FormatException('Duration');
        out.setAll(offset, samples);
        offset += samples.length;
        i += n;
      }
      if (offset != out.length)
        throw const FormatException('Truncated recording');
      return wav.buffer.asUint8List();
    } finally {
      decoder.destroy();
    }
  });
}
