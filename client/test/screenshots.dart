// Run from client/ with flutter test --no-pub test/screenshots.dart.
// Loads local UI fonts, never a user profile. No camera, microphone or network.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noct/core/crypto/identity_manager.dart';
import 'package:noct/core/crypto/pqxdh.dart';
import 'package:noct/core/media/media_sanitizer.dart';
import 'package:noct/core/network/route_status.dart';
import 'package:noct/core/storage/panic_controller.dart';
import 'package:noct/core/storage/secure_db.dart';
import 'package:noct/core/storage/vault_container.dart';
import 'package:noct/core/theme/noct_theme.dart';
import 'package:noct/features/calls/data/call_engine.dart';
import 'package:noct/features/calls/ui/call_screen.dart';
import 'package:noct/features/chats/data/profile.dart';
import 'package:noct/features/chats/ui/chat_screen.dart';
import 'package:noct/features/chats/ui/home_shell.dart';
import 'package:noct/features/settings/ui/settings_screen.dart';
import 'package:noct/features/stealth/decoy_calculator_screen.dart';
import 'package:noct/generated/envelope.pb.dart';
import 'package:noct/generated/media_call.pb.dart';
import 'package:noct/providers.dart';

final photoId = List.filled(16, 11);

class _History extends SecureDb {
  @override
  Future<List<TimelineEntry>> page(List<int> pair, {int before = 0}) async {
    final r = Random(27);
    final entries = <TimelineEntry>[];
    void add(bool sent, DecryptedPayload p) {
      final id = entries.length;
      entries.add(
        TimelineEntry({
          'Seq': id + 1,
          'Sent': sent,
          'Expires': DateTime(2099, 12, 28, 18, 40 + id).millisecondsSinceEpoch,
          'Data': base64Encode(
            (p..messageId = List.filled(16, id)).writeToBuffer(),
          ),
        }),
      );
    }

    add(false, DecryptedPayload(text: 'Какой кадр возьмём для афиши?'));
    add(true, DecryptedPayload(text: 'Мне нравится «Восход Земли». Вот он.'));
    add(
      true,
      DecryptedPayload(
        media: MediaKeyDescriptor(mediaId: photoId, metadataStripped: true),
      ),
    );
    add(
      false,
      DecryptedPayload(
        media: MediaKeyDescriptor(
          mediaId: List.filled(16, 22),
          voice: VoiceMeta(
            waveform48: List.generate(
              48,
              (i) => 24 + (sin(i * .28).abs() * (80 + r.nextInt(148))).round(),
            ),
            durationMs: 14000,
            voiceAnonymized: true,
            codec: VoiceMeta_Codec.OPUS,
          ),
        ),
      ),
    );
    add(
      true,
      DecryptedPayload(text: 'Тогда заголовок оставим сверху, на тёмном фоне.'),
    );
    add(false, DecryptedPayload(text: 'Отлично! Пришлю макет к семи.'));
    return entries.reversed.toList();
  }
}

class _Vault extends VaultContainer {
  _Vault() : super('demo');
  @override
  Future<PanicController> policy() async =>
      PanicController(lastReal: 0, observed: 0, attempts: 7, days: 30);
}

class _Identity extends IdentityManager {
  @override
  Future<String> safetyNumber(List<int> peer) async => 'demo 🌙🌲🚀🐳';
}

class _Call implements CallEngine {
  @override
  final peer = ConfirmedPeer(List.filled(64, 3));
  @override
  bool get hideIp => true;
  @override
  Future<void> start({required bool caller}) async {}
  @override
  Future<void> hangUp() async {}
  @override
  Future<(String, String)> metrics() async =>
      ('TURN/443 Anonymous Relay', 'RTT  42 мс     •     Потери  0');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('render six Noct screens with synthetic data', (tester) async {
    final fonts =
        Platform.environment['NOCT_SCREEN_FONTS'] ?? 'C:/Windows/Fonts';
    Future<void> font(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(
          Future.value(
            ByteData.sublistView(File('$fonts/$f').readAsBytesSync()),
          ),
        );
      }
      await loader.load();
    }

    late Uint8List photo;
    await tester.runAsync(() async {
      await font('Roboto', ['segoeui.ttf', 'segoeuib.ttf']);
      await font('Symbols', ['seguisym.ttf']);
      await font('Emoji', ['seguiemj.ttf']);
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
      final file = File('test/fixtures/earthrise.jpg');
      photo = (await const MediaSanitizer().sanitize(await file.readAsBytes()))
          .bytes;
    });
    const mic = MethodChannel('com.llfbandit.record/messages');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(mic, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(mic, null));
    const mobile = Size(420, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final db = _History();
    final call = _Call();
    final CallOptions options = (
      peer: call.peer,
      turn: null,
      relay: true,
      callId: null,
    );
    final contacts = {
      for (final (i, alias) in [
        'Лера',
        'Марк',
        'Саша',
        'Илья',
        'Ася',
        'Мира',
        'Никита',
      ].indexed)
        base64Encode(List.filled(64, 3 + i)): alias,
    };
    final profile = Profile(
      _Vault(),
      db,
      false,
      {
        'name': 'Избранное',
        'contacts': contacts,
        'pinned': contacts.keys.take(2).toList(),
      },
      {'quiet': true},
      List.filled(64, 2),
    );
    Future<void> show(
      Widget screen, {
      Size size = mobile,
      NoctMode mode = NoctMode.dark,
    }) async {
      tester.view.physicalSize = size;
      final original = NoctTheme.of(mode);
      final theme = original.copyWith(
        textTheme: original.textTheme.apply(
          fontFamily: 'Roboto',
          fontFamilyFallback: const ['Symbols', 'Emoji'],
        ),
        primaryTextTheme: original.primaryTextTheme.apply(
          fontFamily: 'Roboto',
          fontFamilyFallback: const ['Symbols', 'Emoji'],
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            databaseProvider.overrideWithValue(db),
            identityProvider.overrideWithValue(_Identity()),
            routeStatusProvider.overrideWith(
              (ref) => Stream.value(RouteStatus.direct),
            ),
            callProvider(options).overrideWithValue(call),
          ],
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              home: screen,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> capture(String name, {double ratio = 2}) async {
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: ratio);
        final raw = await image.toByteData(format: ui.ImageByteFormat.png);
        final dest = File('../docs/screenshots/$name.png');
        await dest.parent.create(recursive: true);
        await dest.writeAsBytes(raw!.buffer.asUint8List());
        print('$name ${image.width} × ${image.height}');
        image.dispose();
      });
    }

    await show(
      HomeShell(profile, ({bool calculator = false}) async {}),
      size: const Size(1160, 780),
    );
    await tester.tap(find.text('Лера'));
    await tester.pump();
    final chat = tester.state<ChatScreenState>(find.byType(ChatScreen));
    chat.cache[base64Encode(photoId)] = photo;
    await tester.pump();
    await tester.runAsync(() async {
      await precacheImage(
        ResizeImage(MemoryImage(photo), width: 560),
        chat.context,
      );
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('EXIF'), findsOneWidget);
    expect(find.textContaining('PQXDH Verified'), findsWidgets);
    await capture('desktop_chat_dark', ratio: 1.75);
    await show(
      HomeShell(profile, ({bool calculator = false}) async {}),
      mode: NoctMode.black,
    );
    if (find.byTooltip('Закрыть').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('Закрыть'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Поиск'), findsOneWidget);
    expect(find.byType(ChatScreen), findsNothing);
    await capture('mobile_chats_amoled');
    await tester.tap(find.text('Лера'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final mobileChat = tester.state<ChatScreenState>(find.byType(ChatScreen));
    mobileChat.cache[base64Encode(photoId)] = (await tester.runAsync(
      () async => (await const MediaSanitizer().sanitize(
        await File('test/fixtures/earthrise.jpg').readAsBytes(),
      )).bytes,
    ))!;
    mobileChat.update(DecryptedPayload());
    await tester.pump();
    await tester.runAsync(() async {
      await precacheImage(
        ResizeImage(MemoryImage(mobileChat.cache.values.single), width: 560),
        mobileChat.context,
      );
    });
    await tester.pump();
    expect(
      find.byTooltip('Анонимайзер • удерживайте для настройки'),
      findsOneWidget,
    );
    await capture('mobile_chat_amoled');
    await show(DecoyCalculatorScreen((_) async => false, quiet: true));
    for (final button in ['1', '2', '8', '×', '2', '4', '=']) {
      await tester.tap(find.text(button).last);
      await tester.pump();
    }
    await capture('stealth_calculator');
    await show(
      SettingsScreen(profile, () async {}),
      size: const Size(460, 892),
    );
    expect(find.text('Dead Man’s Switch'), findsOneWidget);
    await capture('security_settings');
    await show(CallScreen(options, 'Лера', const Stream.empty()));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('TURN/443 Anonymous Relay'), findsOneWidget);
    await capture('encrypted_call');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
