import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/crypto/pqxdh.dart';
import '../../core/storage/vault_container.dart';
import '../../generated/bridge.pb.dart';
import '../../generated/envelope.pb.dart';
import '../../providers.dart';

Widget platformHome(Widget inspector) => const NativeEntry();

class NativeEntry extends ConsumerStatefulWidget {
  const NativeEntry({super.key, this.directory});
  final String? directory;
  @override
  ConsumerState<NativeEntry> createState() => _NativeEntryState();
}

class _NativeEntryState extends ConsumerState<NativeEntry>
    with WidgetsBindingObserver {
  final pins = List.generate(3, (_) => TextEditingController());
  VaultContainer? vault;
  bool setup = false,
      busy = false,
      opened = false,
      large = false,
      activity = false;
  bool isHidden = false;
  int attempts = 0, days = 0;
  String? error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_init());
  }

  Future<void> _init() async {
    try {
      final dir =
          widget.directory ?? (await getApplicationSupportDirectory()).path;
      if (!mounted) return;
      final store = ref.read(vaultProvider(dir));
      final exists = await File('$dir/vault.bin').exists();
      if (exists) await store.startup();
      if (mounted)
        setState(() {
          setup = !exists;
          vault = store;
        });
    } catch (_) {
      if (mounted)
        setState(() => error = 'Cannot access secure storage on this device.');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    isHidden =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (isHidden) {
      for (final c in pins) {
        c.clear();
      }
      if (opened) unawaited(_lock());
    }
  }

  Future<void> _lock() async {
    if (busy || !opened) return;
    setState(() {
      opened = false;
      busy = true;
    });
    ref.read(decoyProvider).stop();
    try {
      await vault!.lock();
    } catch (_) {
      error = 'Vault lock failed. Close the app.';
    } finally {
      if (mounted) {
        await ref.read(messagesProvider).stop();
        if (mounted) setState(() => busy = false);
      }
    }
  }

  Future<void> _submit() async {
    if (busy || vault == null || pins.first.text.isEmpty) return;
    final store = vault!;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (setup) {
        final values = pins.map((c) => c.text).toList();
        if (values.toSet().length != 3 ||
            values.any((p) => p.length < 6 || utf8.encode(p).length > 128)) {
          setState(
            () => error =
                'Use three different PINs with at least six characters.',
          );
          return;
        }
        await store.create(
          values.map(utf8.encode).toList(),
          mib: large ? 128 : 64,
          activity: activity,
          attempts: attempts == 0 ? null : attempts,
          days: days == 0 ? null : days,
        );
        setup = false;
        return;
      }
      final notes = await store.unlock(utf8.encode(pins.first.text));
      if (!mounted || isHidden) {
        await store.lock();
        return;
      }
      if (notes) {
        await ref
            .read(decoyProvider)
            .start(
              onError: (_) {
                if (mounted) setState(() => error = 'Scheduled notes stopped.');
              },
            );
      }
      if (!mounted || isHidden) {
        await store.lock();
        return;
      }
      opened = true;
    } catch (_) {
      error = setup ? 'Could not create the vault.' : 'Unable to unlock.';
    } finally {
      if (mounted) {
        for (final c in pins) {
          c.clear();
        }
        setState(() => busy = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final c in pins) {
      c.dispose();
    }
    if (opened) unawaited(vault!.lock());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (opened) return _Profile(onLock: _lock);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(28),
              children: [
                Text('Noct', style: Theme.of(context).textTheme.displaySmall),
                const SizedBox(height: 12),
                if (vault != null) ...[
                  Text(
                    setup ? 'Create a private vault' : 'Unlock',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (setup)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text(
                        'Use three different PINs. The panic PIN permanently erases access to your primary profile and opens your other profile. There is no PIN recovery.',
                      ),
                    ),
                  for (var j = 0; j < (setup ? 3 : 1); j++)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: TextField(
                        controller: pins[j],
                        obscureText: true,
                        enabled: !busy,
                        autocorrect: false,
                        enableSuggestions: false,
                        onSubmitted: j == (setup ? 2 : 0)
                            ? (_) => _submit()
                            : null,
                        decoration: InputDecoration(
                          labelText: setup
                              ? [
                                  'Primary PIN',
                                  'Second profile PIN',
                                  'Panic PIN',
                                ][j]
                              : 'PIN',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  if (setup) ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(large ? '128 MiB vault' : '64 MiB vault'),
                      value: large,
                      onChanged: busy ? null : (v) => setState(() => large = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Schedule local notes in the second profile',
                      ),
                      value: activity,
                      onChanged: busy
                          ? null
                          : (v) => setState(() => activity = v),
                    ),
                    const Text(
                      'Optional automatic erasure permanently removes access to your primary profile. Both rules are off by default.',
                    ),
                    DropdownButton<int>(
                      isExpanded: true,
                      value: attempts,
                      items: [
                        for (final n in [0, 5, 6, 7, 8, 9, 10])
                          DropdownMenuItem(
                            value: n,
                            child: Text(
                              n == 0
                                  ? 'Failed PIN limit off'
                                  : 'Erase after $n failed PINs',
                            ),
                          ),
                      ],
                      onChanged: busy
                          ? null
                          : (n) => setState(() => attempts = n ?? 0),
                    ),
                    DropdownButton<int>(
                      isExpanded: true,
                      value: days,
                      items: [
                        for (final n in [0, 7, 14, 30, 60, 90])
                          DropdownMenuItem(
                            value: n,
                            child: Text(
                              n == 0
                                  ? 'Inactivity limit off'
                                  : 'Erase after $n days of inactivity',
                            ),
                          ),
                      ],
                      onChanged: busy
                          ? null
                          : (n) => setState(() => days = n ?? 0),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: busy ? null : _submit,
                    child: Text(setup ? 'Create vault' : 'Unlock vault'),
                  ),
                ],
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (busy || vault == null && error == null)
                  const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Profile extends ConsumerStatefulWidget {
  final Future<void> Function() onLock;
  const _Profile({required this.onLock});
  @override
  ConsumerState<_Profile> createState() => _ProfileState();
}

class _ProfileState extends ConsumerState<_Profile> {
  final endpoint = TextEditingController(),
      contact = TextEditingController(),
      draft = TextEditingController();
  int page = 0;
  List<String> notes = [];
  List<(bool, DecryptedPayload)> history = [];
  String? fingerprint, error, publicId;
  ConfirmedPeer? verified;
  bool busy = false;
  Timer? _timer;
  StreamSubscription<(ConfirmedPeer, DecryptedPayload)>? _messages;
  @override
  void initState() {
    super.initState();
    final messages = ref.read(messagesProvider);
    _messages = messages.events.listen(
      (_) => unawaited(_refresh()),
      onError: (_) => _report('Could not authenticate or deliver a message.'),
    );
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (verified != null) unawaited(_refresh());
    });
  }

  void _report(String value) {
    if (mounted) setState(() => error = value);
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final db = ref.read(databaseProvider);
    final peer = verified;
    try {
      final pair =
          publicId ?? base64Encode(await ref.read(identityProvider).pair());
      final listing = await db.notes();
      final rows = <(bool, DecryptedPayload)>[];
      if (peer != null) {
        for (final sent in [true, false]) {
          for (final p in await db.history(peer.pair, sent: sent)) {
            if (p.hasText()) rows.add((sent, p));
          }
        }
        rows.sort((a, b) => a.$2.sentUnixMs.compareTo(b.$2.sentUnixMs));
      }
      if (mounted && identical(verified, peer))
        setState(() {
          publicId = pair;
          notes = listing;
          history = rows;
        });
    } catch (_) {
      _report('Cannot read this profile.');
    }
  }

  Future<void> _check() async {
    try {
      final raw = contact.text.trim();
      final v = await ref
          .read(identityProvider)
          .safetyNumber(base64Decode(raw));
      if (mounted && contact.text.trim() == raw)
        setState(() {
          fingerprint = v;
          error = null;
        });
    } catch (_) {
      _report('Enter the complete public identity of your contact.');
    }
  }

  Future<void> _connect() async {
    try {
      final cfg = BridgeConfig.fromBuffer(base64Decode(endpoint.text.trim()));
      if (cfg.accessKey.length != 32 || cfg.host.isEmpty || cfg.port == 0)
        throw const FormatException('Endpoint');
      endpoint.clear();
      setState(() => error = null);
      await ref
          .read(messagesProvider)
          .run(
            cfg,
            (candidate) async =>
                listEquals(candidate, verified?.pair) ? verified : null,
          );
    } catch (_) {
      _report('Connection failed. Check the relay settings and certificate.');
    }
  }

  Future<void> _save() async {
    if (busy || draft.text.trim().isEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (page == 0) {
        await ref.read(databaseProvider).addNote(draft.text);
      } else {
        await ref.read(messagesProvider).text(verified!, draft.text);
      }
      if (mounted) {
        draft.clear();
        await _refresh();
      }
    } catch (_) {
      _report(
        'Could not save. The first message needs published keys and a connection.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _messages?.cancel();
    for (final c in [endpoint, contact, draft]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final route = ref.watch(routeStatusProvider).value?.name ?? 'offline';
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Noct'),
        actions: [
          Text(route),
          IconButton(
            tooltip: 'Lock',
            onPressed: widget.onLock,
            icon: const Icon(Icons.lock_outline),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: page,
        onDestinationSelected: busy
            ? null
            : (index) => setState(() {
                page = index;
                draft.clear();
                error = null;
              }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.notes), label: 'Notes'),
          NavigationDestination(icon: Icon(Icons.chat_outlined), label: 'Chat'),
          NavigationDestination(icon: Icon(Icons.dns_outlined), label: 'Relay'),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.all(22),
              children: [
                if (error != null)
                  Text(error!, style: TextStyle(color: colors.error)),
                if (page == 2) ...[
                  Text(
                    'Your public identity',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  SelectableText(publicId ?? ''),
                  const SizedBox(height: 24),
                  TextField(
                    controller: endpoint,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Trusted BridgeConfig (Base64)',
                    ),
                  ),
                  FilledButton(
                    onPressed: _connect,
                    child: const Text('Connect'),
                  ),
                  TextButton(
                    onPressed: ref.read(messagesProvider).stop,
                    child: const Text('Disconnect'),
                  ),
                ] else ...[
                  if (page == 1) ...[
                    TextField(
                      controller: contact,
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: (_) => setState(() {
                        verified = null;
                        fingerprint = null;
                        history = [];
                      }),
                      decoration: const InputDecoration(
                        labelText: 'Contact public identity (Base64)',
                      ),
                    ),
                    if (fingerprint == null)
                      TextButton(
                        onPressed: _check,
                        child: const Text('Show safety number'),
                      )
                    else ...[
                      SelectableText(fingerprint!),
                      if (verified == null)
                        FilledButton(
                          onPressed: () {
                            setState(
                              () => verified = ConfirmedPeer(
                                base64Decode(contact.text.trim()),
                              ),
                            );
                            unawaited(_refresh());
                          },
                          child: const Text(
                            'I verified this number with my contact',
                          ),
                        ),
                    ],
                  ],
                  if (page == 0 || verified != null) ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            enabled: !busy,
                            controller: draft,
                            minLines: 1,
                            maxLines: 4,
                            decoration: InputDecoration(
                              labelText: page == 0 ? 'Private note' : 'Message',
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: page == 0 ? 'Save' : 'Send',
                          onPressed: busy ? null : _save,
                          icon: Icon(page == 0 ? Icons.add : Icons.send),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (page == 0)
                      for (final note in notes)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(note),
                          ),
                        )
                    else
                      for (final row in history)
                        Align(
                          alignment: row.$1
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Card(
                            color: row.$1
                                ? colors.primaryContainer
                                : colors.surfaceContainerHigh,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(row.$2.text),
                            ),
                          ),
                        ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
