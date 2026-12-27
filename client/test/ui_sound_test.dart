import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noct/core/audio/ogg_opus.dart';
import 'package:noct/core/audio/ui_sound_engine.dart';
import 'package:noct/core/audio/voice_codec.dart';
import 'package:noct/generated/media_call.pb.dart';

class _Output extends UiOutput {
  final history = <String>[];
  final playing = <UiCue>{};
  bool muted = false;
  Completer<bool>? query;

  @override
  Future<void> preload() async {}
  @override
  Future<bool> permitted(UiCue cue) => query?.future ?? Future.value(!muted);
  @override
  bool start(UiCue cue) {
    history.add(cue.name);
    playing.add(cue);
    return true;
  }

  @override
  void click() => history.add('click');
  @override
  void light() => history.add('light');
  @override
  void medium() => history.add('medium');
  @override
  void stop(UiCue cue) => playing.remove(cue);
  @override
  void stopAll() => playing.clear();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'calculator allows its own keys only, decoy rejects all effects',
    () async {
      final sink = _Output();
      for (final scope in [SoundScope.decoy, SoundScope.calculator]) {
        final audio = UiSoundEngine(scope, output: sink);
        for (final e in UiCue.values) {
          await audio.play(e);
        }
        expect(
          sink.history,
          scope == SoundScope.decoy ? isEmpty : equals(['click']),
        );
        audio.quiet(true);
        await audio.play(UiCue.calculator);
        audio.close();
      }
      expect(sink.history, ['click']);
    },
  );

  test(
    'quiet, capture, privacy curtain and OS mute block both channels',
    () async {
      final sink = _Output();
      final engine = UiSoundEngine(SoundScope.primary, output: sink);
      for (final block in [
        engine.quiet,
        engine.cover,
        engine.recording,
        (bool v) => sink.muted = v,
      ]) {
        block(true);
        for (final e in UiCue.values) {
          await engine.play(e);
        }
        block(false);
      }
      expect(sink.history, isEmpty);
      await engine.play(UiCue.reply);
      await engine.play(UiCue.record);
      await engine.play(UiCue.sentVoice);
      await engine.play(UiCue.send);
      expect(sink.history, [
        'click',
        'record',
        'medium',
        'sentVoice',
        'light',
        'send',
        'light',
      ]);
      engine.close();
    },
  );

  testWidgets('lock invalidates permission checks and pending second pulses', (
    tester,
  ) async {
    final sink = _Output();
    final engine = UiSoundEngine(SoundScope.primary, output: sink);
    engine.emit(UiCue.verified);
    await tester.pump();
    expect(sink.history, ['verified', 'light']);
    sink.query = Completer<bool>();
    engine.emit(UiCue.background);
    engine.close();
    sink.query!.complete(true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(sink.history, ['verified', 'light']);
    expect(sink.playing, isEmpty);
  });

  testWidgets('haptic intervals and ringtone teardown', (tester) async {
    final sink = _Output();
    final engine = UiSoundEngine(SoundScope.primary, output: sink);
    engine.emit(UiCue.cancel);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 44));
    expect(sink.history, ['cancel', 'light']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(sink.history.last, 'click');
    engine.emit(UiCue.verified);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 85));
    expect(sink.history.last, 'medium');
    engine.emit(UiCue.ring);
    engine.stopRing();
    await tester.pump();
    expect(sink.playing, isNot(contains(UiCue.ring)));
    engine.emit(UiCue.ring);
    await tester.pump();
    expect(sink.playing, contains(UiCue.ring));
    sink.muted = true;
    await tester.pump(const Duration(milliseconds: 250));
    expect(sink.playing, isNot(contains(UiCue.ring)));
    sink.muted = false;
    engine.emit(UiCue.ring);
    await tester.pump();
    engine.cover(true);
    expect(sink.playing, isEmpty);
    engine.close();
  });

  test('Android preloads PCM once and plays and stops by name only', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('noct/audio');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    final loaded = <String>{};
    var muted = false;
    messenger.setMockMethodCallHandler(
      paths,
      (_) async => Directory('build').absolute.path,
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'uiAllowed') return !muted;
      if (call.method == 'uiLoad') {
        final args = call.arguments as Map;
        final name = args['name'] as String;
        expect(loaded.add(name), isTrue);
        final cue = UiCue.values.singleWhere((c) => c.file == name);
        expect((args['pcm'] as Uint8List).length, cue.ms * 32);
      } else {
        expect(call.arguments, 'msg_recv_active');
      }
      return null;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(paths, null);
      messenger.setMockMethodCallHandler(channel, null);
    });
    final output = UiOutput();
    await output.preload();
    await output.preload();
    expect(loaded, hasLength(8));
    calls.clear();
    final engine = UiSoundEngine(SoundScope.primary, output: output);
    expect(await engine.play(UiCue.active), isTrue);
    muted = true;
    expect(await engine.play(UiCue.active), isFalse);
    engine.close();
    expect(calls, ['uiAllowed', 'uiPlay', 'uiAllowed', 'uiStop']);
  }, skip: !Platform.isWindows && !Platform.isLinux);

  test(
    'all bundled cues satisfy budgets, Ogg CRCs and exact lengths',
    () async {
      int total = 0, count = 0;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        paths,
        (_) async => Directory('build').absolute.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      for (final cue in UiCue.values.where((e) => e.file != null)) {
        final bytes = Uint8List.sublistView(
          await rootBundle.load('assets/sounds/${cue.file}.ogg'),
        );
        expect(bytes.length, lessThan(cue == UiCue.ring ? 40000 : 15000));
        total += bytes.length;
        count++;
        expect(readOgg(bytes, cue.ms * 16), isNotEmpty);
        if (Platform.isWindows || Platform.isLinux) {
          final wav = await decodeVoice(
            bytes,
            VoiceMeta(codec: VoiceMeta_Codec.OPUS, durationMs: cue.ms),
          );
          final pcm = Int16List.sublistView(wav, 44);
          expect(pcm.length, cue.ms * 16);
          expect(pcm.any((s) => s.abs() > 500), isTrue);
          expect(pcm.every((s) => s.abs() < 31000), isTrue);
          if (cue == UiCue.ring) {
            expect((pcm.first - pcm.last).abs(), lessThan(32));
          }
        }
      }
      expect(total, lessThan(100000));
      expect(count, 8);
    },
  );
}
