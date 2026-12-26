import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../network/route_status.dart';

class NetworkBeaconWidget extends StatefulWidget {
  final RouteStatus status;
  const NetworkBeaconWidget(this.status, {super.key});
  @override
  State<NetworkBeaconWidget> createState() => _BeaconState();
}

class _BeaconState extends State<NetworkBeaconWidget>
    with SingleTickerProviderStateMixin {
  late final pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1900),
  );
  void _sync() {
    if (widget.status == RouteStatus.offline ||
        MediaQuery.disableAnimationsOf(context)) {
      pulse.stop();
    } else if (!pulse.isAnimating) {
      pulse.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(NetworkBeaconWidget old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (widget.status) {
      RouteStatus.direct => (
        kIsWeb ? 'WebSocket · TLS' : 'Прямое соединение · uTLS',
        const Color(0xff29bd82),
      ),
      RouteStatus.bridge => ('Мост', const Color(0xff469bff)),
      RouteStatus.localMesh => ('Local Mesh', const Color(0xffab7aff)),
      RouteStatus.reconnecting => ('Смена маршрута', const Color(0xffffb442)),
      RouteStatus.offline => (
        'Нет соединения',
        Theme.of(context).colorScheme.outline,
      ),
    };
    return Tooltip(
      message: label,
      child: RepaintBoundary(
        child: CustomPaint(
          size: const Size.square(24),
          painter: _Lamp(color, pulse),
        ),
      ),
    );
  }
}

class _Lamp extends CustomPainter {
  final Color color;
  final Animation<double> t;
  _Lamp(this.color, this.t) : super(repaint: t);
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(
      center,
      5 + 7 * t.value,
      Paint()..color = color.withValues(alpha: .32 * (1 - t.value)),
    );
    canvas.drawCircle(center, 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Lamp old) => old.color != color || old.t != t;
}
