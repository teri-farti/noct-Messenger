import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

class SafetyGridWidget extends StatelessWidget {
  final String safetyNumber;
  const SafetyGridWidget(this.safetyNumber, {super.key});
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Отпечаток PQXDH',
    child: RepaintBoundary(
      child: CustomPaint(
        size: const Size.square(144),
        painter: _Grid(safetyNumber),
      ),
    ),
  );
}

class _Grid extends CustomPainter {
  final String input;
  final List<int> bytes;
  _Grid(this.input) : bytes = sha256.convert(utf8.encode(input)).bytes;
  static const colors = [
    Color(0xff8090ff),
    Color(0xff6ae4cc),
    Color(0xfffdba74),
    Color(0xffe2daff),
  ];
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xff121627);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(20)),
      paint,
    );
    final step = size.shortestSide / 9;
    for (var i = 0; i < 64; i++) {
      final b = (bytes[i ~/ 2] >> (i % 2 * 4)) & 15;
      final center = Offset((i % 8 + 1) * step, (i ~/ 8 + 1) * step);
      paint.color = colors[b & 3];
      final side = step * (b & 4 == 0 ? 0.48 : .8);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: center, width: side, height: side),
          Radius.circular(b & 8 == 0 ? 2 : side / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Grid old) => input != old.input;
}
