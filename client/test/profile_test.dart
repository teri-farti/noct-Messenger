import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noct/features/onboarding/native_entry.dart';
import 'package:noct/core/storage/vault_container.dart';

void main() {
  testWidgets(
    'enroll, unlock, edit notes and lock without leaving the vault mounted',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final dir = Directory.systemTemp.createTempSync('noct-ui-');
      addTearDown(() async {
        await VaultContainer(dir.path).lock();
        await dir.delete(recursive: true);
      });
      tester.view.physicalSize = const Size(720, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> waitFor(String label) async {
        for (var n = 0; n < 150; n++) {
          await tester.runAsync(
            () async => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (find.text(label).evaluate().isNotEmpty) return;
        }
        fail('Did not see $label');
      }

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: NativeEntry(directory: dir.path)),
        ),
      );
      await waitFor('Создать ключи PQXDH');
      await tester.enterText(find.byType(TextField).first, 'Локальное имя');
      await tester.tap(find.text('Создать ключи PQXDH'));
      await waitFor('Создать хранилище');
      await tester.tap(find.text('Ложный и тревожный PIN'));
      await tester.pumpAndSettle();
      for (var j = 0; j < 4; j++) {
        await tester.enterText(
          find.byType(TextField).at(j),
          ['123456', '123456', '234567', '345678'][j],
        );
      }
      await tester.ensureVisible(find.text('Создать хранилище'));
      await tester.tap(find.text('Создать хранилище'));
      await waitFor('Открыть');
      await tester.enterText(find.byType(TextField), '234567');
      await tester.tap(find.text('Открыть'));
      await waitFor('Shopping list');
      await tester.enterText(find.byType(TextField).last, 'My groceries');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.add));
      await waitFor('My groceries');
      await tester.tap(find.byIcon(Icons.lock_outline).last);
      await waitFor('Открыть');
      await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      expect(find.text('My groceries'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
