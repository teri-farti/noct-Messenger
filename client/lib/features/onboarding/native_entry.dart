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
import '../stealth/decoy_calculator_screen.dart';
import '../stealth/pin_lock_screen.dart';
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
  bool setup = false, busy = false, hidden = false, locking = false;
  String? error;
  Map<String, dynamic> shell = {};
  Timer? deadline;
  final away = Stopwatch();
  DateTime? leftAt;
  bool curtain = false, calculator = false, interrupted = false;
  int get delay => shell['delay'] ?? 0;
  bool get expired =>
      away.elapsed.inSeconds >= delay ||
      (leftAt != null && DateTime.now().difference(leftAt!).inSeconds >= delay);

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
      await Directory(dir).create(recursive: true);
      final exists = await File('$dir/vault.bin').exists();
      if (exists) await store.startup();
      shell = await store.shell();
      if (!mounted) return;
      ref
          .read(appearanceProvider.notifier)
          .select(NoctMode.values.byName(shell['theme'] ?? 'dark'));
      setState(() {
        setup = !exists;
        calculator = shell['calculator'] == true;
        vault = store;
        error = null;
      });
    } catch (_) {
      if (mounted) setState(() => error = 'Защищённое хранилище недоступно');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final background =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (state == AppLifecycleState.resumed) {
      deadline?.cancel();
      if (hidden && profile != null && expired) unawaited(_lock());
      away
        ..stop()
        ..reset();
      leftAt = null;
      setState(() {
        hidden = false;
        curtain = false;
      });
      return;
    }
    if (!curtain) setState(() => curtain = true);
    if (!background || hidden) return;
    hidden = true;
    interrupted = true;
    if (profile != null) {
      away
        ..reset()
        ..start();
      leftAt = DateTime.now();
      if (delay == 0 || state == AppLifecycleState.detached) {
        unawaited(_lock());
      } else {
        deadline = Timer(Duration(seconds: delay), () {
          if (mounted && hidden) unawaited(_lock());
        });
      }
    }
  }

  Future<void> _lock({bool calculator = false}) async {
    if (busy || profile == null) return;
    profile?.sounds.close();
    final messages = ref.read(messagesProvider), mesh = ref.read(meshProvider);
    ref.read(decoyProvider).stop();
    ref.read(routesProvider).backups.clear();
    messages.broadcast = null;
    setState(() {
      this.calculator = calculator || shell['calculator'] == true;
      profile = null;
      error = null;
      locking = busy = true;
    });
    try {
      await Future.wait([vault!.lock(), messages.stop(), mesh.stop()]);
    } catch (_) {
      error = 'Ошибка блокировки. Закройте приложение.';
    } finally {
      if (mounted) setState(() => locking = busy = false);
    }
  }

  Future<bool> _unlock(String code) async {
    if (code.isEmpty || busy || profile != null || hidden) return false;
    setState(() {
      busy = true;
      error = null;
    });
    interrupted = false;
    final store = vault!;
    var opened = false;
    try {
      final decoy = await store.unlock(utf8.encode(code));
      opened = true;
      if (!mounted || hidden || interrupted) return false;
      final db = ref.read(databaseProvider);
      final identity = ref.read(identityProvider);
      final data = await db.profile();
      final pair = await identity.pair();
      if (!mounted || hidden || interrupted) return false;
      if (decoy)
        await ref
            .read(decoyProvider)
            .start(
              onError: (_) {
                if (mounted)
                  setState(() => error = 'Не удалось обновить заметки.');
              },
            );
      if (!mounted || hidden || interrupted) return false;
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
        setState(() => busy = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    deadline?.cancel();
    profile?.sounds.close();
    if (profile != null) unawaited(vault!.lock());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ExcludeSemantics(
        excluding: curtain,
        child: TickerMode(enabled: !curtain, child: _content()),
      ),
      if (curtain)
        const Positioned.fill(
          child: AbsorbPointer(child: ColoredBox(color: Colors.black)),
        ),
    ],
  );
  Widget _content() {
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
    // Do not accept input that _unlock would discard during asynchronous teardown.
    if (locking) return const Center(child: CircularProgressIndicator());
    if (calculator)
      return DecoyCalculatorScreen(_unlock, quiet: shell['quiet'] == true);
    return PinLockScreen(
      _unlock,
      shuffle: shell['shuffle'] == true,
      enabled: !busy,
    );
  }
}
