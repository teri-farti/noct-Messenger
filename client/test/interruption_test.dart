import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:noct/core/audio/voice_recorder_engine.dart';
import 'package:noct/core/audio/voice_codec.dart';
import 'package:noct/core/storage/secure_db.dart';
import 'package:record/record.dart';

class _Microphone implements AudioRecorder {
  final stream = StreamController<Uint8List>(sync: true);
  final stopping = Completer<void>();
  bool permission = true;
  int stops = 0;
  bool disposed = false;
  @override
  Future<bool> hasPermission({bool request = true}) async => permission;
  @override
  Future<Stream<Uint8List>> startStream(RecordConfig config) async =>
      stream.stream;
  @override
  Future<String?> stop() async {
    stops++;
    await stopping.future;
    return null;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    if (stream.hasListener)
      await stream.close();
    else
      unawaited(stream.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Elapsed implements Stopwatch {
  @override
  int elapsedMilliseconds = 0;
  @override
  void start() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('denied microphone leaves no live recorder or pending stop', () async {
    final mic = _Microphone()..permission = false;
    final recorder = VoiceRecorderEngine(microphone: mic);
    await expectLater(recorder.start(() {}), throwsStateError);
    expect(recorder.active, isFalse);
    await recorder.dispose();
    expect(mic.stops, 0);
  });
  test('mic interruption, concurrent cancellation and disposal share a single stop', () async {
    final mic = _Microphone();
    final recorder = VoiceRecorderEngine(microphone: mic);
    final interrupted = Completer<void>();
    await recorder.start(() => interrupted.complete());
    final pcm = Uint8List(640)..fillRange(0, 640, 19);
    mic.stream.add(pcm);
    expect(pcm, everyElement(0));
    await mic.stream.close();
    await interrupted.future.timeout(const Duration(seconds: 1));
    final finish = recorder.finish(
      send: false,
      masked: true,
      warp: const VoiceWarp(),
    );
    final closing = recorder.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(mic.disposed, isFalse);
    expect(mic.stops, 1);
    mic.stopping.complete();
    expect(await finish, isNull);
    await closing;
    expect(mic.disposed, isTrue);
    expect(recorder.active, isFalse);
    expect(() => recorder.start(() {}), throwsStateError);
  });
  test(
    'displayed deadlines advance with elapsed time through wall clock jumps',
    () {
      var wall = DateTime.utc(2026, 1, 1);
      final elapsed = _Elapsed();
      final clock = TimelineClock(wall: () => wall, elapsed: elapsed);
      final deadline = clock.now + 30000;
      wall = wall.add(const Duration(days: 2));
      elapsed.elapsedMilliseconds = 10000;
      expect(deadline - clock.now, 20000);
      wall = wall.subtract(const Duration(days: 3));
      elapsed.elapsedMilliseconds = 30000;
      expect(deadline - clock.now, 0);
    },
  );
}
