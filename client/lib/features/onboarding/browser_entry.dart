import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/crypto/mlkem_ffi.dart';
import '../../core/theme/noct_theme.dart';
import '../../core/widgets/surfaces.dart';
import '../../core/widgets/web_threat_model_banner.dart';
import '../../providers.dart';
import '../chats/data/profile.dart';
import '../chats/ui/home_shell.dart';

Widget platformHome(Widget inspector) => BrowserEntry(inspector);

class BrowserEntry extends ConsumerStatefulWidget {
  final Widget inspector;
  const BrowserEntry(this.inspector, {super.key});
  @override
  ConsumerState<BrowserEntry> createState() => _BrowserState();
}

class _BrowserState extends ConsumerState<BrowserEntry> {
  Profile? profile;
  bool busy = false;
  final name = TextEditingController();
  @override
  void dispose() {
    profile?.sounds.close();
    name.dispose();
    super.dispose();
  }

  Future<void> start() async {
    setState(() => busy = true);
    try {
      await native('startSession');
      if (!mounted) return;
      final pair = await ref.read(identityProvider).pair();
      if (!mounted) return;
      profile = Profile(
        null,
        ref.read(databaseProvider),
        false,
        {
          'name': name.text.trim().isEmpty ? 'Мои заметки' : name.text.trim(),
          'host': '',
        },
        {},
        pair,
      );
    } catch (_) {
      await native('lock');
      if (mounted)
        notice(
          context,
          'Модуль WebAssembly недоступен. Проверьте сборку клиента.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> lock({bool calculator = false}) async {
    profile?.sounds.close();
    final engine = ref.read(messagesProvider);
    setState(() {
      profile = null;
      busy = true;
      name.clear();
    });
    try {
      await Future.wait([native('lock'), engine.stop()]);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = profile;
    if (p != null)
      return ScaffoldMessenger(
        key: ObjectKey(p),
        child: Navigator(
          onGenerateRoute: (_) =>
              MaterialPageRoute(builder: (_) => HomeShell(p, lock)),
        ),
      );
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 510),
          child: ListView(
            shrinkWrap: true,
            padding: Space.page,
            children: [
              SvgPicture.asset('assets/vectors/noct.svg', height: 84),
              Space.gap,
              Text(
                'Noct Web',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.displaySmall,
              ),
              Space.gap,
              const WebThreatModelBanner(),
              Space.gap,
              const Text(
                'Временный профиль PQXDH. Ключи и переписка доступны до выхода или перезагрузки вкладки. Для связи укажите домен и ключ сервера в настройках. В браузере нет vault.bin и Panic PIN.',
              ),
              Space.gap,
              Field('Локальное имя', name),
              FilledButton(
                onPressed: busy ? null : start,
                child: const Text('Начать временный сеанс'),
              ),
              if (busy) const LinearProgressIndicator(),
              TextButton(
                onPressed: () => openPage(context, widget.inspector),
                child: const Text('Проверить конфигурацию моста'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
