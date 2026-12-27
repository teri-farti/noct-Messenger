import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show Helper;
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/noct_theme.dart';
import '../../../core/widgets/surfaces.dart';
import '../../../generated/media_call.pb.dart';
import '../../../providers.dart';
import '../data/call_engine.dart';

class CallScreen extends ConsumerStatefulWidget {
  final CallOptions options;
  final String name;
  final Stream<CallSignal> signals;
  const CallScreen(this.options, this.name, this.signals, {super.key});
  @override
  ConsumerState<CallScreen> createState() => _CallState();
}

class _CallState extends ConsumerState<CallScreen> with WidgetsBindingObserver {
  late final CallEngine engine;
  StreamSubscription<void>? subscription;
  Timer? timer;
  bool muted = false, speaker = false, ready = false, ended = false;
  String emoji = '', metrics = 'Ожидание соединения';
  late String route;
  @override
  void initState() {
    super.initState();
    engine = ref.read(callProvider(widget.options));
    WidgetsBinding.instance.addObserver(this);
    route = engine.hideIp ? 'TURN/443 Anonymous Relay' : 'Поиск маршрута';
    _start();
  }

  Future<void> _start() async {
    try {
      final number = await ref
          .read(identityProvider)
          .safetyNumber(engine.peer.pair);
      if (!mounted) return;
      setState(() => emoji = number.split(' ').last.characters.join('  '));
      await engine.start(caller: widget.options.callId == null);
      if (!mounted) return;
      setState(() => ready = true);
      subscription = widget.signals
          .asyncMap((s) async {
            if (!listEquals(s.callId, engine.id) || !mounted) return;
            await engine.receive(engine.peer, s);
            if (s.kind == Kind.END && mounted) {
              ended = true;
              Navigator.pop(context);
            }
          })
          .listen(null, onError: (_) => _fail());
      timer = Timer.periodic(const Duration(seconds: 2), (_) async {
        try {
          final result = await engine.metrics();
          if (mounted)
            setState(() {
              route = result.$1;
              metrics = result.$2;
            });
        } catch (_) {
          if (mounted) setState(() => metrics = 'Метрики недоступны');
        }
      });
    } catch (_) {
      _fail();
    }
  }

  void _fail() {
    if (!mounted || ended) return;
    ended = true;
    engine.close().ignore();
    notice(context, 'Не удалось установить звонок. Проверьте микрофон и TURN.');
    Navigator.pop(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leave the microphone muted until the participant explicitly resumes it.
    if (mounted && !ended && state != AppLifecycleState.resumed && !muted) {
      engine.mute(true);
      setState(() => muted = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    subscription?.cancel();
    if (!ended) engine.hangUp().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(callProvider(widget.options));
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: Space.page,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Chip(
                  avatar: const Icon(Icons.route_outlined),
                  label: Text(route),
                ),
                const SizedBox(height: 52),
                CircleAvatar(
                  radius: 48,
                  child: Text(
                    widget.name.characters.first,
                    style: Theme.of(context).textTheme.displaySmall,
                  ),
                ),
                Space.gap,
                Text(
                  widget.name,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Space.gap,
                Text(emoji, style: const TextStyle(fontSize: 30)),
                const Text('Сверьте эмодзи PQXDH'),
                Space.gap,
                Text(metrics),
                const SizedBox(height: 52),
                Wrap(
                  spacing: 18,
                  children: [
                    IconButton.filledTonal(
                      tooltip: 'Микрофон',
                      onPressed: ready
                          ? () {
                              engine.mute(!muted);
                              setState(() => muted = !muted);
                            }
                          : null,
                      icon: Icon(muted ? Icons.mic_off : Icons.mic),
                    ),
                    IconButton.filled(
                      tooltip: 'Завершить',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.red.shade700,
                      ),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.call_end),
                    ),
                    if (!kIsWeb && (Platform.isIOS || Platform.isAndroid))
                      IconButton.filledTonal(
                        tooltip: 'Динамик',
                        onPressed: ready
                            ? () async {
                                try {
                                  await Helper.setSpeakerphoneOn(!speaker);
                                  if (mounted)
                                    setState(() => speaker = !speaker);
                                } catch (_) {
                                  if (context.mounted)
                                    notice(context, 'Вывод звука недоступен');
                                }
                              }
                            : null,
                        icon: Icon(speaker ? Icons.volume_up : Icons.hearing),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
