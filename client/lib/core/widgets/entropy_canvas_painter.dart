import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class EntropyCanvas extends StatefulWidget {
  final ValueChanged<List<int>> onSample;
  const EntropyCanvas({super.key, required this.onSample});
  @override
  State<EntropyCanvas> createState() => _EntropyState();
}

class _EntropyState extends State<EntropyCanvas> {
  final points = ValueNotifier<List<Offset>>(const []);
  void _sample(PointerEvent e) {
    final p = e.localPosition;
    final previous = points.value;
    if (previous.isNotEmpty && (previous.last - p).distanceSquared < 4) return;
    points.value = [...previous.skip(math.max(0, previous.length - 47)), p];
    widget.onSample([
      e.timeStamp.inMicroseconds,
      (p.dx * 64).round(),
      (p.dy * 64).round(),
      (e.pressure * 1024).round(),
    ]);
  }

  @override
  void dispose() {
    points.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _sample,
        onPointerMove: _sample,
        child: CustomPaint(
          painter: EntropyCanvasPainter(points),
          size: const Size(double.infinity, 144),
        ),
      ),
    ),
  );
}

class EntropyCanvasPainter extends CustomPainter {
  final ValueNotifier<List<Offset>> points;
  EntropyCanvasPainter(this.points) : super(repaint: points);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xff151a33);
    canvas.drawRect(Offset.zero & size, paint);
    final trail = points.value;
    final origin = trail.isEmpty ? size.center(Offset.zero) : trail.last;
    for (double x = 9; x < size.width; x += 16) {
      for (double y = 8; y < size.height; y += 16) {
        final d = Offset(x, y) - origin;
        final strength = 1 / (1 + d.distanceSquared / 1800);
        paint.color = Color.lerp(
          const Color(0xff464d8c),
          const Color(0xff7af3dc),
          strength,
        )!;
        canvas.drawCircle(
          origin + d * (1 + .45 * strength),
          1.25 + strength * 3,
          paint,
        );
      }
    }
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xff98f9ed);
    if (trail.length > 1) {
      final path = Path()..moveTo(trail.first.dx, trail.first.dy);
      for (int i = 1; i < trail.length; i++) {
        final a = trail[i - 1], mid = (a + trail[i]) / 2;
        path.quadraticBezierTo(a.dx, a.dy, mid.dx, mid.dy);
      }
      canvas.drawPath(path..lineTo(origin.dx, origin.dy), paint);
    }
    canvas.drawCircle(origin, 12, paint);
  }

  @override
  bool shouldRepaint(EntropyCanvasPainter old) => points != old.points;
}
