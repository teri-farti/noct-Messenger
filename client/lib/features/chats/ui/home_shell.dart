import 'package:flutter/foundation.dart' show kIsWeb, listEquals;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/audio/ui_sound_engine.dart';
import '../../../core/crypto/sealed_sender.dart';
import '../../../core/crypto/pqxdh.dart';
import '../../../core/theme/noct_theme.dart';
import '../../../core/widgets/surfaces.dart';
import '../../../core/widgets/web_threat_model_banner.dart';
import '../../../generated/media_call.pb.dart';
import '../../../providers.dart';
import '../../settings/ui/settings_screen.dart';
import '../../calls/ui/call_screen.dart';
import '../../calls/data/call_engine.dart';
import '../data/profile.dart';
import 'chat_list_screen.dart';
import 'chat_screen.dart';
import 'contact_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  final Profile profile;
  final Future<void> Function({bool calculator}) lock;
  const HomeShell(this.profile, this.lock, {super.key});
  @override
  ConsumerState<HomeShell> createState() => _HomeState();
}

class _HomeState extends ConsumerState<HomeShell> with WidgetsBindingObserver {
  Profile get p => widget.profile;
  final search = FocusNode();
  var chat = GlobalKey<ChatScreenState>();
  final unread = <String>{};
  String? selected;
  double width = 332;
  StreamSubscription? events, local;
  StreamController<CallSignal>? signals;
  String? calling;
  List<int>? _incoming;
  BuildContext? _prompt;
  bool _withdrawn = false;
  int buffered = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    p.sounds.warmUp();
    if (p.decoy) selected = '';
    HardwareKeyboard.instance.addHandler(_keys);
    events = ref
        .read(messagesProvider)
        .events
        .listen(
          (event) {
            if (!mounted) return;
            final (peer, payload) = event;
            final id = base64Encode(peer.pair);
            if (calling == null && (payload.hasText() || payload.hasMedia())) {
              final active =
                  selected == id &&
                  chat.currentState != null &&
                  ModalRoute.of(context)?.isCurrent == true;
              p.sounds.emit(active ? UiCue.active : UiCue.background);
            }
            if (payload.hasCall()) {
              final s = payload.call;
              if (calling == null && s.kind == Kind.OFFER) {
                _call(peer, s);
              } else if (calling == id &&
                  s.kind == Kind.END &&
                  _incoming != null &&
                  listEquals(s.callId, _incoming)) {
                _withdrawn = true;
                p.sounds.stopRing();
                final dialog = _prompt;
                if (dialog != null &&
                    dialog.mounted &&
                    ModalRoute.of(dialog)?.isCurrent == true) {
                  Navigator.pop(dialog, false);
                }
              } else if (calling == id && buffered++ < 256) {
                signals?.add(s);
              }
            } else if (id == selected) {
              chat.currentState?.update(payload);
            } else if (payload.hasText() || payload.hasMedia()) {
              setState(() => unread.add(id));
            }
          },
          onError: (_) {
            if (mounted)
              notice(context, 'Не удалось подтвердить или доставить сообщение');
          },
        );
    _connect().catchError((Object e) {
      if (mounted) notice(context, 'Проверьте параметры сети');
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    p.sounds.cover(state != AppLifecycleState.resumed);
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      chat.currentState?.stopAudio().ignore();
    }
  }

  Future<void> _connect() async {
    final engine = ref.read(messagesProvider),
        mesh = ref.read(meshProvider),
        routes = ref.read(routesProvider);
    engine.broadcast = null;
    await local?.cancel();
    if (!kIsWeb) await mesh.stop();
    await engine.stop();
    if (!mounted) return;
    if (p.data['mesh'] == true) {
      await mesh.start();
      if (!mounted) {
        if (!kIsWeb) await mesh.stop();
        return;
      }
      local = mesh.inbox
          .asyncMap((env) async {
            final peer = p.resolve(await const SealedSender().sender(env));
            if (peer != null && mounted) await engine.accept(peer, env);
          })
          .listen(
            null,
            onError: (_) {
              if (mounted) notice(context, 'Пакет локальной сети отклонён');
            },
          );
      engine.broadcast = (env) async {
        for (final s in mesh.endpoints.take(16)) {
          final host = s.addresses?.firstOrNull;
          if (!mounted) return;
          if (host != null && s.port != null) {
            try {
              await mesh.send(host, s.port!, env);
            } on Exception {
              continue;
            }
          }
        }
      };
      routes.mesh(true);
    }
    final only = p.data['bridges'] == true;
    if ((only && routes.backups.isNotEmpty) ||
        !only && p.config.accessKey.length == 32) {
      unawaited(
        engine
            .run(p.config, (pair) async => p.resolve(pair), bridgeOnly: only)
            .catchError((Object e) {
              if (mounted)
                notice(
                  context,
                  'Подключение отклонено. Проверьте сервер и сертификат.',
                );
            }),
      );
    }
  }

  Future<void> _call(ConfirmedPeer peer, [CallSignal? offer]) async {
    if (calling != null) return;
    final id = calling = base64Encode(peer.pair),
        name = p.contacts[base64Encode(peer.pair)]!;
    final stream = signals = StreamController<CallSignal>();
    buffered = 0;
    _withdrawn = false;
    _incoming = offer?.callId;
    try {
      final turn = p.turn, relay = p.relay || offer?.forceTurn443 == true;
      if (relay && turn == null) throw ArgumentError();
      await chat.currentState?.stopAudio();
      if (!mounted || _withdrawn) return;
      if (offer != null) {
        stream.add(offer);
        p.sounds.emit(UiCue.ring);
        final accept = await showDialog<bool>(
          context: context,
          useRootNavigator: false,
          builder: (ctx) {
            _prompt = ctx;
            if (_withdrawn) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (ctx.mounted && ModalRoute.of(ctx)?.isCurrent == true) {
                  Navigator.pop(ctx, false);
                }
              });
            }
            return AlertDialog(
              title: Text(name),
              content: Text(
                relay
                    ? 'Входящий звонок • TURN/443'
                    : 'Входящий звонок • возможна передача IP',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Отклонить'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Принять'),
                ),
              ],
            );
          },
        );
        _prompt = null;
        _incoming = null;
        p.sounds.stopRing();
        if (!mounted || _withdrawn) return;
        if (accept != true) {
          await ref
              .read(messagesProvider)
              .signal(
                peer,
                CallSignal(
                  callId: offer.callId,
                  kind: Kind.END,
                  forceTurn443: relay,
                ),
              );
          return;
        }
      }
      if (!mounted || calling != id) return;
      await openPage(
        context,
        CallScreen(
          (peer: peer, turn: turn, relay: relay, callId: offer?.callId),
          name,
          stream.stream,
        ),
      );
    } catch (_) {
      if (mounted) notice(context, 'Проверьте настройки TURN и подключение');
    } finally {
      _incoming = null;
      _prompt = null;
      p.sounds.stopRing();
      calling = null;
      signals = null;
      stream.close().ignore();
    }
  }

  bool _keys(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    final key = event.logicalKey, k = HardwareKeyboard.instance;
    final mod = k.isControlPressed || k.isMetaPressed;
    if (mod && key == LogicalKeyboardKey.keyL) {
      widget.lock(calculator: true);
      return true;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    if (key == LogicalKeyboardKey.escape) {
      _select(null);
      return true;
    }
    if (mod && key == LogicalKeyboardKey.keyK) {
      if (LayoutSize.of(MediaQuery.sizeOf(context).width) == LayoutSize.mobile)
        _select(null);
      search.requestFocus();
      return true;
    }
    if (mod && key == LogicalKeyboardKey.enter) {
      chat.currentState?.send();
      return true;
    }
    return false;
  }

  void _select(String? id) {
    setState(() {
      if (selected != id) chat = GlobalKey<ChatScreenState>();
      selected = id;
      unread.remove(id);
    });
  }

  @override
  void dispose() {
    p.sounds.close();
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_keys);
    events?.cancel();
    local?.cancel();
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final size = LayoutSize.of(bounds.maxWidth),
          mobile = size == LayoutSize.mobile;
      final id = selected;
      final list = ChatListScreen(
        p,
        search,
        id,
        _select,
        () async {
          await openPage(context, SettingsScreen(p, _connect));
          if (mounted) setState(() {});
        },
        () async {
          final added = await openPage<String>(context, ContactScreen(p));
          if (mounted && added != null) _select(added);
        },
        widget.lock,
        unread,
      );
      final panel = id == null
          ? (p.data['mesh'] == true
                ? const EmptyState(
                    'mesh',
                    'Локальный эфир',
                    'Выберите контакт для общения в локальной сети',
                  )
                : const EmptyState(
                    'chat',
                    'Ваши чаты',
                    'Откройте диалог или добавьте контакт по QR',
                  ))
          : KeyedSubtree(
              key: ValueKey(id),
              child: ChatScreen(
                key: chat,
                profile: p,
                id: id,
                back: () => _select(null),
                lock: widget.lock,
                call: _call,
              ),
            );
      return PopScope(
        canPop: id == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _select(null);
        },
        child: Column(
          children: [
            const WebThreatModelBanner(),
            Expanded(
              child: mobile
                  ? (id == null ? list : panel)
                  : Row(
                      children: [
                        SizedBox(
                          width: width.clamp(276, bounds.maxWidth * .45),
                          child: list,
                        ),
                        MouseRegion(
                          cursor: SystemMouseCursors.resizeColumn,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragUpdate: (d) => setState(
                              () => width = (width + d.delta.dx).clamp(
                                276,
                                bounds.maxWidth * .45,
                              ),
                            ),
                            child: const VerticalDivider(
                              width: 9,
                              thickness: 1,
                            ),
                          ),
                        ),
                        Expanded(child: panel),
                      ],
                    ),
            ),
          ],
        ),
      );
    },
  );
}
