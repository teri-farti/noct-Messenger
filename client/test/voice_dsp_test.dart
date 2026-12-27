import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noct/core/audio/ogg_opus.dart';
import 'package:noct/core/audio/voice_analysis.dart';
import 'package:noct/core/audio/voice_codec.dart';
import 'package:noct/generated/media_call.pb.dart';

Int16List tone(int n, int hz, {double level = 9000}) => Int16List.fromList(
  List.generate(n, (i) => (level * sin(2 * pi * hz * i / voiceRate)).round()),
);

double energyAt(Int16List samples, int hz) {
  double x = 0, y = 0;
  for (int i = 1600; i < samples.length - 1600; i++) {
    final phase = 2 * pi * hz * i / voiceRate;
    x += samples[i] * cos(phase);
    y += samples[i] * sin(phase);
  }
  return x * x + y * y;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('VAD removes edges, preserves 60 ms margins and internal pauses', () {
    final input = Int16List(16000)
      ..setAll(3200, tone(3200, 200))
      ..setAll(9600, tone(3200, 200));
    expect(trimVoice(input).length, 9600 + 2 * 960);
    expect(trimVoice(Int16List(16000)..[500] = 32000), isEmpty);
    expect(trimVoice(tone(3200, 100, level: 30)), isEmpty);
    expect(trimVoice(tone(3200, 250)).length, 3200);
  });
  test('48 measured bins separate quiet and loud segments', () {
    final levels = voiceWaveform(
      Int16List(4800)
        ..fillRange(1600, 3200, 2048)
        ..fillRange(3200, 4800, -32768),
    );
    expect(levels.take(16), everyElement(0));
    expect(levels.skip(16).take(16), everyElement(64));
    expect(levels.skip(32), everyElement(255));
  });
  test('DSP clears only its PCM view, including rejected settings', () {
    final raw = Int16List.fromList([7, 42, -42, 8]);
    expect(
      () => shapeVoice(
        Int16List.sublistView(raw, 1, 3),
        const VoiceWarp(pitch: 2),
      ),
      throwsArgumentError,
    );
    expect(raw, [7, 0, 0, 8]);
  });
  test('pitch changes frequency, preserves duration and avoids clipping', () {
    for (final ratio in [.85, 1.15]) {
      final src = tone(16017, 200, level: 32767);
      final out = shapeVoice(src, VoiceWarp(pitch: ratio, formant: 1));
      expect(out.length, src.length);
      expect(out.every((s) => s.abs() < 32767), isTrue);
      expect(
        energyAt(out, (200 * ratio).round()),
        greaterThan(20 * energyAt(out, 200)),
      );
    }
  });
  test('formant warp moves envelope peak without moving harmonics', () {
    // Synthetic voiced vowel with a 100 Hz fundamental and 1500 Hz resonance.
    final v = Int16List(16000);
    for (int h = 1; h <= 30; h++) {
      final partial = tone(
        v.length,
        h * 100,
        level: 400 + 3200 * exp(-pow(h - 15, 2) / 4) + (h == 1 ? 1800 : 0),
      );
      for (int i = 0; i < v.length; i++) {
        v[i] += partial[i];
      }
    }
    final original = energyAt(v, 1500) / energyAt(v, 1700);
    final out = shapeVoice(v, const VoiceWarp(pitch: 1, formant: 1.16));
    expect(energyAt(out, 100), greaterThan(100 * energyAt(out, 116)));
    expect(original, greaterThan(1));
    expect(v, everyElement(0));
    expect(energyAt(out, 1700), greaterThan(energyAt(out, 1500)));
  });
  test(
    'one minute of Ogg stays below budget, decodes and rejects corruption',
    () async {
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        paths,
        (_) async => Directory('build').absolute.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      final src = tone(60 * voiceRate, 250);
      final clip = await encodeVoice(src.buffer.asUint8List(), false);
      expect(src.every((n) => n == 0), isTrue);
      expect(clip.meta.durationMs, 60000);
      expect(clip.bytes.length, lessThan(180000));
      expect(clip.bytes.length, 154793);
      final packet = readOgg(clip.bytes, 60 * voiceRate).first;
      final legacy = Uint8List.fromList([0, packet.length, ...packet]);
      final oldMeta = VoiceMeta.fromBuffer(clip.meta.writeToBuffer())
        ..durationMs = 20;
      expect((await decodeVoice(legacy, oldMeta)).length, 44 + 640);
      final wav = await decodeVoice(clip.bytes, clip.meta);
      expect(wav.length, 44 + 60 * voiceRate * 2);
      expect(rms(Int16List.sublistView(wav, 44), 0, 1600), greaterThan(500));
      clip.bytes[75] ^= 1;
      await expectLater(
        decodeVoice(clip.bytes, clip.meta),
        throwsFormatException,
      );
      final bad = Uint8List(99)..fillRange(0, 99, 5);
      await expectLater(encodeVoice(bad, true), throwsFormatException);
      expect(bad, everyElement(0));
    },
    skip: !Platform.isWindows && !Platform.isLinux,
  );
}
