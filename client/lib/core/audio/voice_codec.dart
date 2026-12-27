import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:opus_dart/opus_dart.dart';

import '../../generated/media_call.pb.dart';
import '../crypto/mlkem_ffi.dart' show secureZero;
import '../worker.dart';
import 'ogg_opus.dart';
import 'opus_native.dart' if (dart.library.js_interop) 'opus_browser.dart';
import 'voice_analysis.dart';
import 'voice_anonymizer_dsp.dart';

export 'voice_anonymizer_dsp.dart';

typedef VoiceClip = ({Uint8List bytes, VoiceMeta meta});

class NoSpeech implements Exception {
  const NoSpeech();
}

/// Takes ownership of [raw]. Wipe both the caller's and worker's copies,
/// including codec initialization failure, cancelled UI and rejected input.
Future<VoiceClip> encodeVoice(
  Uint8List raw,
  bool masked, {
  VoiceWarp warp = const VoiceWarp(),
}) async {
  try {
    await loadCodec();
    if (kIsWeb) return await _encode(raw, masked, warp);
    final input = TransferableTypedData.fromList([raw]);
    secureZero(raw);
    return await runWorker(
      () => _encode(input.materialize().asUint8List(), masked, warp),
    );
  } finally {
    secureZero(raw);
  }
}

Future<VoiceClip> _encode(Uint8List raw, bool masked, VoiceWarp warp) async {
  Int16List? samples;
  try {
    if (raw.length > voiceRate * maxVoiceSeconds * 2 || raw.length.isOdd) {
      throw const FormatException('PCM');
    }
    final speech = trimVoice(Int16List.sublistView(raw));
    if (speech.isEmpty) throw const NoSpeech();
    samples = masked ? shapeVoice(speech, warp) : speech;
    if (masked) secureZero(raw);
    await initCodec();
    final ogg = OggVoiceWriter();
    final encoder = VoiceEncoder();
    try {
      final frame = encoder.input;
      final durationMs = (samples.length + 15) ~/ 16;
      // Flush the encoder delay. The final granule trims zero padding.
      for (int i = 0; i < durationMs * 16 + preSkip ~/ 3; i += voiceFrame) {
        final n = (samples.length - i).clamp(0, voiceFrame);
        if (n > 0) frame.setRange(0, n, samples, i);
        frame.fillRange(n, voiceFrame, 0);
        ogg.add(encoder.encode());
      }
      return (
        bytes: ogg.finish(durationMs * 16),
        meta: VoiceMeta(
          durationMs: durationMs,
          waveform48: voiceWaveform(samples),
          codec: VoiceMeta_Codec.OPUS,
          voiceAnonymized: masked,
        ),
      );
    } finally {
      encoder.destroy();
    }
  } finally {
    if (samples != null && masked) secureZero(samples.buffer.asUint8List());
    secureZero(raw);
  }
}

Future<Uint8List> decodeVoice(Uint8List bytes, VoiceMeta meta) async {
  if (meta.codec != VoiceMeta_Codec.OPUS ||
      meta.durationMs > 120000 ||
      meta.durationMs == 0 ||
      bytes.length > 8 << 20) {
    throw const FormatException('Voice');
  }
  await loadCodec();
  final ms = meta.durationMs;
  return runWorker(() async {
    await initCodec();
    return decodeOpusWav(bytes, ms);
  });
}

/// Produces a memory-only WAV for the mixer. Caller wipes it after loadMem.
Uint8List decodeOpusWav(Uint8List bytes, int ms) {
  final ogg = isOgg(bytes);
  if (ms < 1 || ms > 120000 || !ogg && ms % 20 != 0) {
    throw const FormatException('Duration');
  }
  final length = ms * 32;
  final wav = ByteData(44 + length)
    ..setUint32(0, 0x52494646)
    ..setUint32(4, 36 + length, Endian.little)
    ..setUint32(8, 0x57415645)
    ..setUint32(12, 0x666d7420)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, voiceRate, Endian.little)
    ..setUint32(28, voiceRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461)
    ..setUint32(40, length, Endian.little);
  final out = wav.buffer.asInt16List(44);
  final decoder = BufferedOpusDecoder(
    sampleRate: voiceRate,
    channels: 1,
    maxOutputBufferSizeBytes: voiceFrame * 2,
  );
  var offset = 0, skip = ogg ? preSkip ~/ 3 : 0;
  try {
    final packets = ogg
        ? readOgg(bytes, out.length)
        : legacyVoicePackets(bytes);
    for (final packet in packets) {
      if (offset >= out.length) throw const FormatException('Excess audio');
      decoder.inputBuffer.setAll(0, packet);
      decoder.inputBufferIndex = packet.length;
      final samples = decoder.decode();
      if (samples.length != voiceFrame) throw const FormatException('Frame');
      final n = min(samples.length - skip, out.length - offset);
      out.setRange(offset, offset + n, samples, skip);
      skip = 0;
      offset += n;
    }
    if (offset != out.length)
      throw const FormatException('Truncated recording');
    return wav.buffer.asUint8List();
  } catch (_) {
    secureZero(wav.buffer.asUint8List());
    rethrow;
  } finally {
    secureZero(decoder.inputBuffer);
    secureZero(decoder.outputBuffer);
    decoder.destroy();
  }
}
