import 'package:flutter/foundation.dart' show kIsWeb;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../bridges/qr_card_widget.dart';

import '../../../core/audio/ui_sound_engine.dart';
import '../../../core/theme/noct_theme.dart';
import '../../../core/widgets/safety_grid_widget.dart';
import '../../../core/widgets/surfaces.dart';
import '../../../providers.dart';
import '../data/profile.dart';

class ContactScreen extends ConsumerStatefulWidget {
  final Profile profile;
  const ContactScreen(this.profile, {super.key});
  @override
  ConsumerState<ContactScreen> createState() => _ContactState();
}

class _ContactState extends ConsumerState<ContactScreen> {
  final input = TextEditingController(), name = TextEditingController();
  String? safety, id;
  bool busy = false;
  @override
  void dispose() {
    input.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final raw = input.text.trim();
    try {
      final pair = base64Decode(
        raw.replaceFirst(RegExp(r'^noct:contact:'), ''),
      );
      final number = await ref.read(identityProvider).safetyNumber(pair);
      if (mounted && raw == input.text.trim())
        setState(() {
          safety = number;
          id = base64Encode(pair);
        });
    } catch (_) {
      if (mounted) notice(context, 'Проверьте публичный ключ собеседника');
    }
  }

  Future<void> _save() async {
    final key = id, alias = name.text.trim(), p = widget.profile;
    if (key == null || busy) return;
    if (alias.isEmpty ||
        alias.length > 64 ||
        p.contacts.entries.any((e) => e.value == alias && e.key != key)) {
      notice(context, 'Выберите уникальное имя до 64 символов');
      return;
    }
    setState(() => busy = true);
    try {
      await p.save({
        'contacts': {...p.contacts, key: alias},
      });
      if (mounted) {
        p.sounds.emit(UiCue.verified);
        Navigator.pop(context, key);
      }
    } catch (_) {
      if (mounted) notice(context, 'Не удалось сохранить контакт');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final invite = 'noct:contact:${base64UrlEncode(widget.profile.pair)}';
    return SheetPage('Новый контакт', [
      const Section('Мой публичный ключ'),
      QrCardWidget.contact(invite),
      Space.gap,
      SelectableText(invite, style: Theme.of(context).textTheme.bodySmall),
      const Section('Добавить собеседника'),
      Field(
        'Инвайт или Base64',
        input,
        changed: (_) => setState(() {
          id = null;
          safety = null;
        }),
      ),
      if (kIsWeb || Platform.isAndroid || Platform.isIOS || Platform.isMacOS)
        OutlinedButton.icon(
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Сканировать QR'),
          onPressed: () async {
            final result = await openPage<String>(context, const ScanScreen());
            if (result != null && mounted) {
              setState(() {
                id = null;
                safety = null;
                input.text = result;
              });
              await _check();
            }
          },
        ),
      if (safety == null)
        FilledButton(onPressed: _check, child: const Text('Показать отпечаток'))
      else ...[
        Space.gap,
        Center(child: SafetyGridWidget(safety!)),
        Space.gap,
        const Text('Сверьте все цифры с собеседником по независимому каналу.'),
        SelectableText(safety!, style: Theme.of(context).textTheme.titleMedium),
        Space.gap,
        Field('Имя контакта', name),
        FilledButton(
          onPressed: busy ? null : _save,
          child: const Text('Я сверил номер • добавить'),
        ),
      ],
    ]);
  }
}

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});
  @override
  State<ScanScreen> createState() => _ScanState();
}

class _ScanState extends State<ScanScreen> {
  bool done = false;
  final parts = InviteParts();
  int read = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        read == 0 ? 'Сканировать QR' : 'Прочитано частей • ${parts.received}',
      ),
    ),
    body: MobileScanner(
      errorBuilder: (context, error) => Center(
        child: Padding(
          padding: Space.page,
          child: const Text(
            'Камера недоступна. Разрешите доступ в настройках устройства или вернитесь и вставьте код вручную.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
      onDetect: (capture) {
        final value = capture.barcodes.firstOrNull?.rawValue;
        if (!done && value != null) {
          final result = parts.accept(value);
          if (result == null) {
            setState(() => read = parts.received);
            return;
          }
          done = true;
          Navigator.pop(context, result);
        }
      },
    ),
  );
}
