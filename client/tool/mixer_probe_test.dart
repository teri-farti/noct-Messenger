// Optional device-backed smoke test. Mutes the process mixer only.
// Dispatch timing ends at the mixer call and excludes hardware latency.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noct/core/audio/ui_sound_engine.dart';
import 'package:noct/core/audio/voice_player_engine.dart';
import 'package:noct/generated/media_call.pb.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('exercise host mixer without acoustic output', () async {
    debugDefaultTargetPlatformOverride = Platform.isWindows
        ? TargetPlatform.windows
        : TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          paths,
          (_) async => Directory('build').absolute.path,
        );
    final mixer = SoLoud.instance;
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(paths, null),
    );
    await AudioMixer.start();
    mixer.setGlobalVolume(0);
    final ui = UiOutput();
    await ui.preload();
    final engine = UiSoundEngine(SoundScope.primary, output: ui);
    addTearDown(() {
      engine.close();
      mixer.deinit();
    });
    final times = <int>[];
    for (var i = 0; i < 32; i++) {
      final w = Stopwatch()..start();
      final ok = await engine.play(UiCue.active);
      w.stop();
      expect(ok, isTrue);
      times.add(w.elapsedMicroseconds);
      await Future<void>.delayed(const Duration(milliseconds: 35));
    }
    times.sort();
    debugPrint('warm dispatch p95 ${times[30]} us, worst ${times.last} us');
    final player = VoicePlayerEngine((_) => null, () => fail('Cannot play'));
    final clip = await rootBundle.load('assets/sounds/call_ringtone.ogg');
    final item = (
      id: 1,
      meta: VoiceMeta(codec: VoiceMeta_Codec.OPUS, durationMs: 3600),
      load: () async => Uint8List.sublistView(clip),
    );
    await player.play(item);
    expect(player.playing, isTrue);
    player.cycleSpeed();
    await player.play(item, seek: .5);
    expect(player.position, 1800);
    await player.play(item);
    expect(player.playing, isFalse);
    player.dispose();
    final short = await rootBundle.load('assets/sounds/key_verified.ogg');
    final meta = VoiceMeta(codec: VoiceMeta_Codec.OPUS, durationMs: 350);
    final events = <int>[];
    VoiceItem make(int id) => (
      id: id,
      meta: meta,
      load: () async {
        events.add(id);
        return Uint8List.sublistView(short);
      },
    );
    final chain = VoicePlayerEngine(
      (i) => i < 3 ? make(i + 1) : null,
      () => fail('chain'),
    );
    chain.cycleSpeed();
    chain.cycleSpeed();
    await chain.play(make(1));
    for (var i = 0; i < 60 && chain.current != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(events, [1, 2, 3]);
    expect(chain.current, isNull);
    chain.dispose();
  }, skip: !Platform.isWindows && !Platform.isLinux);
}
