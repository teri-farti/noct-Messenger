import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'generated/bridge.pb.dart';

void main() => runApp(const Noct());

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

class Noct extends StatefulWidget {
  const Noct({super.key});

  @override
  State<Noct> createState() => _NoctState();
}

class _NoctState extends State<Noct> {
  String result = '';

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 420,
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              const Text('Noct', style: TextStyle(fontSize: 36)),
              const Text('Offline bridge inspector · Unverified data'),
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
  );
}
