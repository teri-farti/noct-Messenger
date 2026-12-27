import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noct/core/crypto/mlkem_ffi.dart';
import 'package:noct/core/storage/vault_container.dart';
import 'package:noct/features/bridges/qr_card_widget.dart';
import 'package:noct/features/chats/ui/waveform_painter.dart';
import 'package:noct/features/stealth/calculation.dart';
import 'package:noct/features/stealth/decoy_calculator_screen.dart';
import 'package:noct/features/stealth/pin_lock_screen.dart';
import 'package:noct/features/onboarding/native_entry.dart';

void main() {
  test('precedence, decimal comma, unary minus and relative percent', () {
    expect(Calculation.evaluate('10−2×3'), '4');
    expect(Calculation.evaluate('2(3+4)÷4'), '3,5');
    expect(Calculation.evaluate('200+10%'), '220');
    expect(Calculation.evaluate('200×10%'), '20');
    expect(Calculation.evaluate('−(1,2+0,8)×4'), '-8');
    expect(() => Calculation.evaluate('6÷0'), throwsFormatException);
    expect(() => Calculation.evaluate('(1+2'), throwsFormatException);
  });
  test('large invitations can be scanned out of order', () {
    final data = 'q' * 5100;
    final chunks = InviteParts.split(data);
    final scanner = InviteParts();
    expect(scanner.accept(chunks.last), isNull);
    final output = chunks.reversed.map(scanner.accept).toList();
    expect(output.last, data);
  });
  testWidgets(
    'only standalone codes reach the vault and never enter calculation history',
    (tester) async {
      final codes = <String>[];
      tester.view.physicalSize = const Size(320, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: DecoyCalculatorScreen((code) async {
            codes.add(code);
            return false;
          }),
        ),
      );
      Future<void> type(String text) async {
        for (final key in text.split('')) {
          await tester.tap(find.text(key).last);
          await tester.pump();
        }
      }

      await type('123456+2=');
      expect(codes, isEmpty);
      expect(find.text('123456+2 = 123458'), findsOneWidget);
      await type('001234=');
      expect(codes, ['001234']);
      expect(find.textContaining('001234'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('shuffled keypad submits exactly what was entered', (
    tester,
  ) async {
    String? value;
    await tester.pumpWidget(
      MaterialApp(
        home: PinLockScreen(
          (v) async {
            value = v;
            return false;
          },
          shuffle: true,
          enabled: true,
        ),
      ),
    );
    for (final d in '023456'.split('')) {
      await tester.tap(find.text(d));
      await tester.pump();
    }
    await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
    await tester.pump();
    expect(value, '023456');
    expect(find.text('Не удалось открыть профиль'), findsOneWidget);
  });
  testWidgets('waveform supports seeking and masked voice indication', (
    tester,
  ) async {
    double? value;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceWaveform(List.filled(48, 120), .2, true, (n) => value = n),
        ),
      ),
    );
    await tester.tap(find.byType(TweenAnimationBuilder<double>).last);
    expect(value, closeTo(.5, .02));
    expect(find.byTooltip('Тембр изменён'), findsOneWidget);
  });
  testWidgets(
    'calculator mounts primary, hides nested settings on pause, panic opens only notes',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final dir = Directory.systemTemp.createTempSync('noct-stealth-');
      final vault = VaultContainer(dir.path);
      addTearDown(() async {
        await vault.lock();
        await dir.delete(recursive: true);
      });
      await tester.runAsync(() async {
        await vault.create(
          ['123456', '234567', '345678'].map(utf8.encode).toList(),
          profile: {'name': 'Primary'},
        );
        await vault.saveShell({'calculator': true, 'delay': 0});
      });
      Future<void> waitFor(Finder finder) async {
        // Native I/O runs on real worker threads, independently of pump time.
        final elapsed = Stopwatch()..start();
        while (elapsed.elapsed < const Duration(seconds: 30)) {
          await tester.runAsync(
            () async => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 45));
          if (finder.evaluate().isNotEmpty) return;
        }
        fail('Expected $finder after ${elapsed.elapsed}');
      }

      Future<void> type(String text) async {
        for (final key in text.split('')) {
          await tester.tap(find.text(key).last);
          await tester.pump();
        }
      }

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: NativeEntry(directory: dir.path)),
        ),
      );
      await waitFor(find.text('AC'));
      await type('123456=');
      await waitFor(find.text('Primary'));
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pump();
      await waitFor(find.text('Сеть и Anti-DPI'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await waitFor(find.text('AC'));
      expect(currentMount, 0);
      expect(find.text('Сеть и Anti-DPI'), findsNothing);
      await type('345678=');
      await waitFor(find.text('Shopping list'));
      expect(find.text('Primary'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await expectLater(
          vault.unlock(utf8.encode('123456')),
          throwsA(isA<NativeFailure>()),
        );
      });
    },
  );
}
