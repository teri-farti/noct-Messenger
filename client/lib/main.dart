import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'generated/bridge.pb.dart';
import 'core/theme/noct_theme.dart';
import 'core/widgets/web_threat_model_banner.dart';
import 'features/onboarding/browser_entry.dart'
    if (dart.library.io) 'features/onboarding/native_entry.dart';

void main() => runApp(const ProviderScope(child: Noct()));

String inspectBridge(String value) {
  try {
    final config = BridgeConfig.fromBuffer(base64.decode(value.trim()));
    if (config.host.isNotEmpty &&
        config.port > 0 &&
        config.port <= 65535 &&
        ['chrome', 'firefox'].contains(config.utlsProfile)) {
      return '${config.host}:${config.port} · ${config.utlsProfile}';
    }
  } on Exception {
    return 'Invalid bridge data';
  }
  return 'Incomplete configuration';
}

class Noct extends ConsumerStatefulWidget {
  const Noct({super.key});

  @override
  ConsumerState<Noct> createState() => _NoctState();
}

class _NoctState extends ConsumerState<Noct> {
  String result = '';

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: NoctTheme.of(ref.watch(appearanceProvider)),
    home: platformHome(
      Scaffold(
        appBar: AppBar(),
        body: Center(
          child: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                const Text('Noct', style: TextStyle(fontSize: 36)),
                const WebThreatModelBanner(),
                const Text('Просмотр конфигурации • без проверки подлинности'),
                const SizedBox(height: 24),
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'BridgeConfig (Base64)',
                  ),
                  onChanged: (value) =>
                      setState(() => result = inspectBridge(value)),
                ),
                const SizedBox(height: 16),
                Text(result),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
