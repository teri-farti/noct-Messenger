import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/storage/vault_container.dart';
import '../../core/theme/noct_theme.dart';
import '../../providers.dart';
import '../chats/data/profile.dart';
import '../chats/ui/home_shell.dart';
import 'enrollment.dart';

Widget platformHome(Widget inspector) => const NativeEntry();

class NativeEntry extends ConsumerStatefulWidget {
  final String? directory;
  const NativeEntry({super.key, this.directory});
  @override
  ConsumerState<NativeEntry> createState() => _NativeEntryState();
}

class _NativeEntryState extends ConsumerState<NativeEntry>
    with WidgetsBindingObserver {
  VaultContainer? vault;
  Profile? profile;
  bool setup = false, busy = false, hidden = false;
  String? error;
  Map<String, dynamic> shell = {};
  final pin = TextEditingController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  Future<void> _init() async {
    try {
      final dir =
          widget.directory ?? (await getApplicationSupportDirectory()).path;
      if (!mounted) return;
      final store = ref.read(vaultProvider(dir));
      final exists = await File('$dir/vault.bin').exists();
      if (exists) await store.startup();
      shell = await store.shell();
      if (!mounted) return;
      ref
          .read(appearanceProvider.notifier)
          .select(NoctMode.values.byName(shell['theme'] ?? 'dark'));
      setState(() {
        setup = !exists;
        vault = store;
        error = null;
      });
    } catch (_) {
      if (mounted) setState(() => error = 'Защищённое хранилище недоступно');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    hidden =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (hidden) {
      pin.clear();
      if (profile != null) _lock();
    }
  }

  Future<void> _lock({bool calculator = false}) async {
    if (busy || profile == null) return;
    final messages = ref.read(messagesProvider), mesh = ref.read(meshProvider);
    ref.read(decoyProvider).stop();
    ref.read(routesProvider).backups.clear();
    messages.broadcast = null;
    setState(() {
      profile = null;
      busy = true;
    });
    try {
      await Future.wait([vault!.lock(), messages.stop(), mesh.stop()]);
    } catch (_) {
      error = 'Ошибка блокировки. Закройте приложение.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> _unlock(String code) async {
    if (code.isEmpty || busy || profile != null || hidden) return false;
    setState(() {
      busy = true;
      error = null;
    });
    final store = vault!;
    var opened = false;
    try {
      final decoy = await store.unlock(utf8.encode(code));
      opened = true;
      if (!mounted || hidden) return false;
      final db = ref.read(databaseProvider);
      final identity = ref.read(identityProvider);
      final data = await db.profile();
      final pair = await identity.pair();
      if (!mounted || hidden) return false;
      if (decoy)
        await ref
            .read(decoyProvider)
            .start(
              onError: (_) {
                if (mounted)
                  setState(() => error = 'Не удалось обновить заметки.');
              },
            );
      if (!mounted || hidden) return false;
      profile = Profile(store, db, decoy, data, shell, pair);
      return true;
    } catch (_) {
      error = 'Не удалось открыть профиль';
      return false;
    } finally {
      if (opened && profile == null) {
        if (mounted) ref.read(decoyProvider).stop();
        await store.lock();
      }
      if (mounted) {
        pin.clear();
        setState(() => busy = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pin.dispose();
    if (profile != null) unawaited(vault!.lock());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (vault == null)
      return Scaffold(
        body: Center(
          child: error == null
              ? const CircularProgressIndicator()
              : TextButton(onPressed: _init, child: Text(error!)),
        ),
      );
    if (setup) return Enrollment(vault!, () => setState(() => setup = false));
    final p = profile;
    if (p != null)
      return ScaffoldMessenger(
        key: ObjectKey(p),
        child: Navigator(
          onGenerateRoute: (_) =>
              MaterialPageRoute(builder: (_) => HomeShell(p, _lock)),
        ),
      );
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 280,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pin,
                obscureText: true,
                onSubmitted: _unlock,
                decoration: const InputDecoration(labelText: 'PIN'),
              ),
              Space.gap,
              FilledButton(
                onPressed: busy ? null : () => _unlock(pin.text),
                child: const Text('Открыть'),
              ),
              if (error != null) Text(error!),
            ],
          ),
        ),
      ),
    );
  }
}
