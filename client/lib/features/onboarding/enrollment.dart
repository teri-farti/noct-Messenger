import 'dart:convert';
import 'dart:math';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/crypto/mlkem_ffi.dart';
import '../../core/network/bootstrap.dart';
import '../../core/storage/vault_container.dart';
import '../../core/theme/noct_theme.dart';
import '../../core/widgets/entropy_canvas_painter.dart';
import '../../core/widgets/surfaces.dart';
import '../settings/ui/pin_options.dart';

class Enrollment extends StatefulWidget {
  final VaultContainer vault;
  final VoidCallback done;
  const Enrollment(this.vault, this.done, {super.key});
  @override
  State<Enrollment> createState() => _EnrollmentState();
}

class _EnrollmentState extends State<Enrollment> {
  final name = TextEditingController(),
      host = TextEditingController(text: defaultServer),
      source = TextEditingController();
  Map<String, dynamic> connection = {};
  final pins = List.generate(4, (_) => TextEditingController());
  final samples = <int>[];
  final scroll = ScrollController();
  bool step = false, busy = false, extra = false, notes = false;
  int size = 64, attempts = 0, days = 0;
  String? error;
  @override
  void dispose() {
    for (final c in [name, host, source, ...pins]) {
      c.dispose();
    }
    scroll.dispose();
    samples.clear();
    if (!finished) native('cancelSetup').ignore();
    super.dispose();
  }

  bool finished = false;
  Future<void> _submit() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (!step) {
        connection = source.text.trim().isEmpty
            ? {}
            : parseBootstrap(source.text);
        if (connection.isNotEmpty) host.text = connection['host'];
        if (name.text.trim().isEmpty ||
            name.text.length > 64 ||
            !RegExp(r'^[a-zA-Z0-9.-]{1,253}$').hasMatch(host.text.trim()))
          throw const FormatException(
            'Проверьте имя и адрес сервера без протокола и порта.',
          );
        await native('prepare', {
          'data': base64Encode(utf8.encode(jsonEncode(samples))),
        });
        samples.clear();
        if (mounted) {
          scroll.jumpTo(0);
          setState(() => step = true);
        }
        return;
      }
      final codes = [for (final c in pins.take(extra ? 3 : 1)) c.text];
      if (codes.any((p) => !pinPattern.hasMatch(p)) ||
          codes.toSet().length != codes.length ||
          pins[3].text != codes.first)
        throw const FormatException(
          'Используйте разные PIN из 6–32 цифр и повторите основной PIN.',
        );
      final profile = <String, dynamic>{
        'name': name.text.trim(),
        'host': host.text.trim(),
        ...connection,
      };
      if (!extra) {
        // Random setup credentials are accessible only from the encrypted primary
        // profile and replaced the first time the user assigns these optional PINs.
        final rng = Random.secure();
        for (final i in [1, 2]) {
          final seed = base64Encode(List.generate(32, (_) => rng.nextInt(256)));
          profile['setup$i'] = seed;
          codes.add(seed);
        }
      }
      await widget.vault.create(
        codes.map(utf8.encode).toList(),
        mib: size,
        attempts: attempts == 0 ? null : attempts,
        days: days == 0 ? null : days,
        activity: extra && notes,
        profile: profile,
      );
      finished = true;
      if (mounted) widget.done();
    } on FormatException catch (e) {
      error = e.message;
    } on NativeFailure catch (e) {
      error = e.code == 'space'
          ? 'Для vault.bin освободите не менее $size МБ.'
          : 'Не удалось создать хранилище. Проверьте права на запись.';
    } catch (_) {
      error = 'Не удалось подготовить профиль. Проверьте доступ к хранилищу и свободное место.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: AbsorbPointer(
              absorbing: busy,
              child: ListView(
                controller: scroll,
                shrinkWrap: true,
                padding: Space.page,
                children: [
                  Row(
                    children: [
                      SvgPicture.asset('assets/vectors/noct.svg', width: 42),
                      const SizedBox(width: 8),
                      Text('Noct', style: theme.textTheme.headlineSmall),
                      const Spacer(),
                      Text(
                        step ? '02   /   02' : '01   /   02',
                        style: theme.textTheme.labelMedium,
                      ),
                    ],
                  ),
                  const SizedBox(height: 26),
                  LinearProgressIndicator(
                    value: busy
                        ? null
                        : step
                        ? 1
                        : .5,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    step ? 'Ключ к профилю' : 'Ваше устройство',
                    style: theme.textTheme.displaySmall,
                  ),
                  Space.gap,
                  if (!step) ...[
                    const Text(
                      'Проведите пальцем по полю, чтобы добавить случайность при генерации ключей PQXDH.',
                    ),
                    Space.gap,
                    EntropyCanvas(
                      onSample: (s) {
                        if (samples.length < 2048) samples.addAll(s);
                      },
                    ),
                    Space.gap,
                    Field('Локальное имя', name),
                    if (source.text.trim().isEmpty)
                      Field('Адрес сервера', host),
                    Field(
                      'Приватная конфигурация client.noct',
                      source,
                      obscure: true,
                      changed: (_) => setState(() {}),
                    ),
                    Text(
                      source.text.trim().isEmpty
                          ? 'Без конфигурации профиль работает локально. Подключить сервер можно позже в настройках сети.'
                          : 'Адрес и параметры TLS будут взяты из client.noct.',
                    ),
                    Space.gap,
                    Choice('Контейнер vault.bin', size, const {
                      64: '64 МБ',
                      128: '128 МБ',
                    }, (n) => setState(() => size = n)),
                  ] else ...[
                    const Text(
                      'От 6 до 32 цифр. Выберите длинный PIN и запомните его. Восстановление недоступно.',
                    ),
                    Space.gap,
                    Field(
                      pinLabels.first,
                      pins[0],
                      obscure: true,
                      digits: true,
                    ),
                    Field(
                      'Повторите основной PIN',
                      pins[3],
                      obscure: true,
                      digits: true,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Ложный и тревожный PIN'),
                      value: extra,
                      onChanged: (v) => setState(() => extra = v),
                    ),
                    if (extra) ...[
                      const Text(
                        'Ложный открывает второй профиль. Тревожный стирает доступ к основному и открывает второй.',
                      ),
                      Space.gap,
                      for (final i in [1, 2])
                        Field(
                          pinLabels[i],
                          pins[i],
                          obscure: true,
                          digits: true,
                        ),
                      SwitchListTile(
                        title: const Text('Обновлять заметки второго профиля'),
                        value: notes,
                        onChanged: (v) => setState(() => notes = v),
                      ),
                    ],
                    PinOptions(
                      attempts,
                      days,
                      (a, d) => setState(() {
                        attempts = a;
                        days = d;
                      }),
                    ),
                  ],
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  Space.gap,
                  FilledButton(
                    onPressed: busy ? null : _submit,
                    child: Text(
                      step ? 'Создать хранилище' : 'Создать ключи PQXDH',
                    ),
                  ),
                  if (step)
                    TextButton(
                      onPressed: () => setState(() => step = false),
                      child: const Text('Назад'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
