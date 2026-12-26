import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noct/core/theme/noct_theme.dart';
import 'package:noct/core/network/route_status.dart';
import 'package:noct/core/widgets/entropy_canvas_painter.dart';
import 'package:noct/core/widgets/message_bubble_painter.dart';
import 'package:noct/core/widgets/network_beacon_widget.dart';
import 'package:noct/core/widgets/safety_grid_widget.dart';
import 'package:noct/core/widgets/web_threat_model_banner.dart';

void main() {
  testWidgets('themes, bounded touch surface and native privacy banner', (
    tester,
  ) async {
    expect(NoctTheme.of(NoctMode.black).scaffoldBackgroundColor, Colors.black);
    for (final mode in NoctMode.values) {
      var count = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: NoctTheme.of(mode),
          home: Scaffold(
            body: ListView(
              children: [
                const WebThreatModelBanner(),
                EntropyCanvas(onSample: (_) => count++),
                const Center(child: SafetyGridWidget('sample')),
                const MessageBubble(sent: true, child: MetadataBadge()),
                for (final status in RouteStatus.values)
                  Center(child: NetworkBeaconWidget(status)),
              ],
            ),
          ),
        ),
      );
      await tester.drag(find.byType(EntropyCanvas), const Offset(100, 0));
      await tester.pump();
      expect(count, greaterThan(1));
      expect(find.byTooltip('Скачать нативный клиент'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });
}
