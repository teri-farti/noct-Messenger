import 'package:flutter/foundation.dart' show kIsWeb;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridges/qr_card_widget.dart';

import '../../../core/network/bootstrap.dart';
import '../../../core/theme/noct_theme.dart';
import '../../../core/widgets/surfaces.dart';
import '../../../generated/bridge.pb.dart';
import '../../../providers.dart';
import '../../chats/data/profile.dart';
import '../../chats/ui/contact_screen.dart';

class NetworkScreen extends ConsumerStatefulWidget {
  final Profile p;
  final Future<void> Function() connect;
  const NetworkScreen(this.p, this.connect, {super.key});
  @override
  ConsumerState<NetworkScreen> createState() => _NetworkState();
}

class _NetworkState extends ConsumerState<NetworkScreen> {
  late final data = {...widget.p.data};
  late final fields = {
    for (final key in [
      'host',
      'pin',
      'access',
      'config',
      'turnHost',
      'user',
      'turnKey',
      'bridgeHost',
      'bridgePin',
      'invite',
      'issuer',
      'source',
    ])
      key: TextEditingController(
        text: key == 'host' ? widget.p.host : data[key],
      ),
  };
  bool busy = false;
  String field(String key) => fields[key]!.text.trim();
  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Widget input(String k, String label, {bool obscure = false}) =>
      Field(label, fields[k]!, obscure: obscure);
  Widget toggle(String k, String title, {String? hint}) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: hint == null ? null : Text(hint),
    value: data[k] ?? k == 'relay',
    onChanged: (v) => setState(() => data[k] = v),
  );
  void validate() {
    for (final key in fields.keys) {
      if (!{'invite', 'issuer', 'source'}.contains(key)) data[key] = field(key);
    }
    final ip = !kIsWeb && InternetAddress.tryParse(field('host')) != null;
    if (!RegExp(r'^[a-zA-Z0-9.-]{1,253}$').hasMatch(field('host')))
      throw const FormatException('Введите домен или IP без порта.');
    if (field('access').isNotEmpty &&
        base64Decode(field('access')).length != 32)
      throw const FormatException('Нужен 32-байтный ключ доступа.');
    if ((ip && field('access').isNotEmpty || field('pin').isNotEmpty) &&
        base64Decode(field('pin')).length != 32)
      throw const FormatException('Для IP нужен SPKI SHA-256 в Base64.');
    if (!ip && field('pin').isNotEmpty)
      throw const FormatException(
        'Для домена используется системное хранилище сертификатов.',
      );
    if (data['ech'] == true && field('config').isEmpty) {
      data['ech'] = false;
    }
    if (data['ech'] == true && (ip || base64Decode(field('config')).isEmpty)) {
      throw const FormatException('Для ECH нужны домен и ECHConfigList.');
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted)
        notice(
          context,
          e.source == null ? e.message : 'Неверный формат Base64',
        );
    } catch (_) {
      if (mounted) notice(context, 'Проверьте конфигурацию и доступ к сети');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void importConfig() {
    try {
      final cfg = parseBootstrap(field('source'));
      for (final k in ['host', 'access', 'pin', 'config']) {
        fields[k]!.text = cfg[k];
      }
      fields['source']!.clear();
      setState(() {
        data.addAll(cfg);
      });
    } catch (_) {
      notice(context, 'Проверьте конфигурацию сервера');
    }
  }

  Future<void> save() async {
    diagnosis = null;
    validate();
    final routes = ref.read(routesProvider);
    if (field('invite').isNotEmpty) {
      final inv = await ref
          .read(bridgeShareProvider)
          .import(field('invite'), base64Decode(field('issuer')));
      if (data['ech'] == true && inv.config.echConfigList.isEmpty)
        throw const FormatException('Приглашение без ECH');
      routes.backups.add(inv);
      fields['invite']!.clear();
    }
    if (data['bridges'] == true && routes.backups.isEmpty)
      throw const FormatException('Сначала импортируйте подписанный мост.');
    if (data['ech'] == true &&
        routes.backups.any((r) => r.config.echConfigList.isEmpty))
      throw const FormatException('Для выбранного моста ECH недоступен');
    if (!mounted) return;
    await widget.p.save(data);
    if (!mounted) return;
    await widget.connect();
    if (mounted) notice(context, 'Настройки сохранены');
  }

  Future<void> check() async {
    final engine = ref.read(messagesProvider);
    final p = widget.p;
    if (p.data['bridges'] != true && p.config.accessKey.length != 32) {
      throw const FormatException('Сначала примените конфигурацию сервера.');
    }
    if (!engine.online) await widget.connect();
    if (!mounted) return;
    final result = await engine.diagnose();
    if (mounted) setState(() => diagnosis = result);
  }

  String? diagnosis;

  Future<void> share() async {
    validate();
    final cfg = BridgeConfig(
      host: field('bridgeHost'),
      port: 443,
      utlsProfile: data['tls'] ?? 'chrome',
      upstream: field('host'),
      accessKey: base64Decode(field('access')),
      pinnedSpkiSha256: base64Decode(field('bridgePin')),
      upstreamSpkiSha256: base64Decode(field('pin')),
      echConfigList: data['ech'] == true ? base64Decode(field('config')) : null,
    );
    final invite = await ref
        .read(bridgeShareProvider)
        .create(cfg, const Duration(hours: 24));
    if (mounted)
      await openPage(
        context,
        SheetPage('Карманный мост', [
          const Text(
            'Передайте лично. Приглашение содержит доступ к серверу и действует 24 часа.',
          ),
          Space.gap,
          QrCardWidget.bridge(invite, ech: cfg.echConfigList.isNotEmpty),
          Space.gap,
          SelectableText(invite),
          const Section('Ключ издателя Ed25519'),
          SelectableText(base64Encode(widget.p.pair.take(32).toList())),
        ]),
      );
  }

  @override
  Widget build(BuildContext context) => SheetPage('Сеть и Anti-DPI', [
    OutlinedButton.icon(
      onPressed: busy ? null : () => run(check),
      icon: const Icon(Icons.network_check),
      label: const Text('Проверить подключение'),
    ),
    Text(
      busy ? 'Подождите…' : diagnosis ?? 'Проверяются сохранённые настройки.',
    ),
    const Section('Сервер • TLS 1.3'),
    if (!kIsWeb) ...[
      input('source', 'Доверенный BridgeConfig • Base64', obscure: true),
      TextButton(
        onPressed: importConfig,
        child: const Text('Заполнить из конфигурации'),
      ),
    ],
    input('host', 'Домен или IP'),
    if (!kIsWeb) input('pin', 'SPKI SHA-256 • Base64'),
    input('access', 'Ключ доступа • Base64', obscure: true),
    if (!kIsWeb) ...[
      Choice<String>('uTLS', data['tls'] ?? 'chrome', const {
        'chrome': 'Chrome',
        'firefox': 'Firefox',
      }, (v) => setState(() => data['tls'] = v)),
      toggle(
        'ech',
        'ECH',
        hint:
            'Без ECHConfigList используется uTLS без ECH. Для ECH нужен домен.',
      ),
      if (data['ech'] == true) input('config', 'ECHConfigList • Base64'),
      toggle(
        'mesh',
        'Локальный эфир',
        hint: 'Устройства в этой сети смогут обнаружить ваш клиент.',
      ),
      const Section('Мосты'),
      toggle(
        'bridges',
        'Только через мост',
        hint: 'Одноразовые приглашения действуют в текущем сеансе.',
      ),
      input('invite', 'Приглашение', obscure: true),
      if (kIsWeb || Platform.isAndroid || Platform.isIOS || Platform.isMacOS)
        TextButton.icon(
          onPressed: () async {
            final raw = await openPage<String>(context, const ScanScreen());
            if (mounted && raw != null) fields['invite']!.text = raw;
          },
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Сканировать мост'),
        ),
      input('issuer', 'Проверенный Ed25519 издателя • Base64'),
      input('bridgeHost', 'Домен моста'),
      input('bridgePin', 'SPKI моста • Base64'),
      OutlinedButton.icon(
        onPressed: busy ? null : () => run(share),
        icon: const Icon(Icons.qr_code),
        label: const Text('Поделиться мостом по QR'),
      ),
    ],
    const Section('Звонки'),
    toggle(
      'relay',
      'Всегда скрывать IP в звонках (TURN/443)',
      hint: 'При отключении собеседник может узнать ваш IP.',
    ),
    input('turnHost', 'TURN-сервер'),
    input('user', 'Пользователь TURN'),
    input('turnKey', 'Пароль TURN', obscure: true),
    if (busy) const LinearProgressIndicator(),
    Space.gap,
    FilledButton(
      onPressed: busy ? null : () => run(save),
      child: const Text('Применить и подключиться'),
    ),
    TextButton(
      onPressed: busy ? null : () => run(ref.read(messagesProvider).stop),
      child: const Text('Отключить сервер'),
    ),
  ]);
}
