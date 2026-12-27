import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noct/core/audio/voice_player_engine.dart';
import 'package:noct/features/chats/ui/voice_message_widget.dart';
import 'package:noct/generated/media_call.pb.dart';

void main() {
  testWidgets('one transport shares speed and drops a stale download on lock', (
    tester,
  ) async {
    final pending = Completer<Uint8List>();
    var failures = 0;
    final engine = VoicePlayerEngine((_) => null, () => failures++);
    final meta = VoiceMeta(
      durationMs: 2000,
      waveform48: Uint8List(48),
      codec: VoiceMeta_Codec.OPUS,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (int id in [1, 2])
                SizedBox(
                  width: 220,
                  child: VoiceMessageWidget((
                    id: id,
                    meta: meta,
                    load: () => pending.future,
                  ), engine),
                ),
            ],
          ),
        ),
      ),
    );
    for (final rate in ['1.5×', '2.0×', '1.0×']) {
      await tester.tap(find.byType(TextButton).first);
      await tester.pump();
      expect(find.text(rate), findsNWidgets(2));
    }
    await tester.tap(find.byTooltip('Слушать').first);
    await tester.pump();
    expect(engine.current, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byTooltip('Слушать').last);
    await tester.pump();
    expect(engine.current, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    engine.dispose();
    pending.complete(Uint8List(0));
    await tester.pump();
    expect(failures, 0);
    expect(engine.playing, isFalse);
    expect(engine.current, isNull);
  });
}
