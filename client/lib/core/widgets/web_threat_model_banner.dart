import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../network/stealth_client.dart' show isReducedThreatModel;

class WebThreatModelBanner extends StatelessWidget {
  const WebThreatModelBanner({super.key});
  static final releases = Uri.https(
    'github.com',
    '/teri-farti/noct-Messenger/releases',
  );
  @override
  Widget build(BuildContext context) {
    if (!kIsWeb || !isReducedThreatModel) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: theme.colorScheme.surfaceContainerHigh,
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'В браузере нет uTLS. Расширения могут читать данные, а Panic PIN не гарантирует очистку памяти.',
              style: theme.textTheme.bodySmall,
            ),
          ),
          IconButton(
            tooltip: 'Скачать нативный клиент',
            icon: const Icon(Icons.download_outlined),
            onPressed: () async {
              if (!await launchUrl(releases) && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: SelectableText(releases.toString())),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}
