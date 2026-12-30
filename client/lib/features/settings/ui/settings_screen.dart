import 'package:flutter/foundation.dart' show kIsWeb;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/crypto/mlkem_ffi.dart';
import '../../../core/theme/noct_theme.dart';
import '../../../core/widgets/surfaces.dart';
import '../../../providers.dart';
import '../../chats/data/profile.dart';
import 'network_screen.dart';
import 'pin_options.dart';

const appVersion = '1.2.0';

class SettingsScreen extends ConsumerStatefulWidget {
  final Profile profile;
  final Future<void> Function() connect;
  const SettingsScreen(this.profile, this.connect, {super.key});
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsState();
}

class _SettingsState extends ConsumerState<SettingsScreen> {
  Profile get p => widget.profile;
  int attempts = 0, days = 0;
  bool activity = false, ready = false, busy = false;
  @override
  void initState() {
    super.initState();
    if (!kIsWeb) _load();
  }

  Future<void> _load() async {
    try {
      if (p.decoy) {
        activity = await native('activity') as bool;
      } else {
        final policy = await p.vault!.policy();
        attempts = policy.attempts ?? 0;
        days = policy.days ?? 0;
      }
      if (mounted) setState(() => ready = true);
    } catch (_) {
      if (mounted) notice(context, 'Проверьте доступ к хранилищу');
    }
  }

  Future<void> _run(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (_) {
      if (mounted)
        notice(
          context,
          'Изменения не применены. Проверьте настройки устройства.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget toggle(String title, String key, {String? subtitle}) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    value: p.shell[key] == true,
    onChanged: (v) => _run(() async {
      if (key == 'icon')
        await const MethodChannel('noct/privacy').invokeMethod<void>('icon', v);
      await p.appearance(key, v);
    }),
  );
  @override
  Widget build(BuildContext context) => SheetPage('Настройки', [
    Text(p.name, style: Theme.of(context).textTheme.headlineSmall),
    ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.hub_outlined),
      title: const Text('Сеть и Anti-DPI'),
      subtitle: Text(
        kIsWeb
            ? 'WebSocket, TLS и звонки'
            : 'uTLS Chrome / Firefox · ECH · Карманный мост (QR) · TURN/443',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => openPage(context, NetworkScreen(p, widget.connect)),
    ),
    if (busy || !ready && !kIsWeb) const LinearProgressIndicator(),
    if (ready && p.decoy)
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Фоновая активность'),
        subtitle: const Text(
          'Обновлять бытовые заметки раз в неделю при открытом профиле',
        ),
        value: activity,
        onChanged: (v) => _run(() async {
          final scheduler = ref.read(decoyProvider);
          await native('setActivity', {'activity': v});
          activity = v;
          if (!mounted) return;
          scheduler.stop();
          if (v)
            await scheduler.start(
              onError: (_) {
                if (mounted) notice(context, 'Заметки не обновлены');
              },
            );
        }),
      )
    else if (ready) ...[
      const Section('Двойное дно и Panic'),
      for (final i in [0, 1, 2])
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(pinLabels[i]),
          subtitle: Text(
            p.data['setup$i'] != null
                ? 'Настроить'
                : i == 2
                ? 'Стирает доступ к основному профилю'
                : 'Изменить',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await openPage(context, ChangePin(p, i));
            if (mounted) setState(() {});
          },
        ),
      PinOptions(
        attempts,
        days,
        (a, d) => setState(() {
          attempts = a;
          days = d;
        }),
      ),
      FilledButton.tonal(
        onPressed: busy
            ? null
            : () => _run(() async {
                await p.vault!.setPolicy(
                  attempts == 0 ? null : attempts,
                  days == 0 ? null : days,
                );
                if (mounted) notice(context, 'Политика сохранена');
              }),
        child: const Text('Применить правила'),
      ),
    ],
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Тихий режим Noct'),
      subtitle: const Text('Отключить звуки интерфейса, рингтон и вибрацию'),
      value: p.shell['quiet'] == true,
      onChanged: busy
          ? null
          : (enabled) => _run(() async {
              if (enabled) p.sounds.quiet(true);
              try {
                await p.appearance('quiet', enabled);
              } finally {
                p.sounds.quiet(p.shell['quiet'] == true);
              }
            }),
    ),
    const Section('Внешний вид и стелс'),
    Choice(
      'Тема',
      ref.watch(appearanceProvider),
      {for (final mode in NoctMode.values) mode: mode.label},
      (v) => _run(() async {
        await p.appearance('theme', v.name);
        if (mounted) ref.read(appearanceProvider.notifier).select(v);
      }),
    ),
    if (!kIsWeb) ...[
      toggle(
        'Калькулятор',
        'calculator',
        subtitle: 'Введите цифровой PIN и нажмите =. Любое число из 6–32 цифр без операций считается попыткой входа. Для старых текстовых кодов сначала задайте цифровые PIN.',
      ),
      if (Platform.isAndroid || Platform.isIOS)
        toggle(
          'Иконка калькулятора',
          'icon',
          subtitle: Platform.isIOS
              ? 'Имя приложения сохранится'
              : 'Иконка и имя в меню приложений',
        ),
      toggle('Перемешивать клавиши PIN', 'shuffle'),
      Choice<int>('Блокировка при сворачивании', p.shell['delay'] ?? 0, const {
        0: 'Мгновенно',
        30: '30 секунд',
        300: '5 минут',
      }, (n) => _run(() => p.appearance('delay', n))),
    ],
    Space.gap,
    const Center(child: Text('Noct $appVersion')),
  ]);
}

class ChangePin extends StatefulWidget {
  final Profile profile;
  final int index;
  const ChangePin(this.profile, this.index, {super.key});
  @override
  State<ChangePin> createState() => _ChangePinState();
}

class _ChangePinState extends State<ChangePin> {
  final old = TextEditingController(),
      next = TextEditingController(),
      again = TextEditingController();
  bool busy = false;
  @override
  void dispose() {
    for (final c in [old, next, again]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.index, p = widget.profile;
    final setup = p.data['setup$i'] as String?;
    return SheetPage(pinLabels[i], [
      if (i == 2)
        const Text(
          'Ввод тревожного PIN при входе необратимо закроет доступ к основному профилю.',
        ),
      Space.gap,
      if (setup == null) Field('Текущий код этого слота', old, obscure: true),
      Field('Новый PIN • 6–32 цифры', next, obscure: true, digits: true),
      Field('Повторите PIN', again, obscure: true, digits: true),
      FilledButton(
        onPressed: busy
            ? null
            : () async {
                if (!pinPattern.hasMatch(next.text) ||
                    again.text != next.text) {
                  notice(context, 'Проверьте новый PIN');
                  return;
                }
                setState(() => busy = true);
                try {
                  await p.vault!.replacePin(
                    i,
                    utf8.encode(setup ?? old.text),
                    utf8.encode(next.text),
                  );
                  if (setup != null && mounted) await p.save({'setup$i': null});
                  if (context.mounted) Navigator.pop(context);
                } catch (_) {
                  if (context.mounted)
                    notice(
                      context,
                      'Проверьте старый код. Все PIN должны отличаться.',
                    );
                } finally {
                  if (mounted) setState(() => busy = false);
                }
              },
        child: const Text('Сохранить PIN'),
      ),
    ]);
  }
}
