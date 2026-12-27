import 'package:intl/intl.dart' show Bidi;
import 'package:material_ui/material_ui.dart';

class MessageText extends StatelessWidget {
  final String value;
  const MessageText(this.value, {super.key});
  @override
  Widget build(BuildContext context) => Text(
    value,
    softWrap: true,
    textDirection: Bidi.detectRtlDirectionality(value)
        ? TextDirection.rtl
        : TextDirection.ltr,
    style: Theme.of(context).textTheme.bodyLarge,
  );
}

class MessageBubblePainter extends CustomPainter {
  final Color color;
  final bool sent, joinsAbove, joinsBelow;
  const MessageBubblePainter({
    required this.color,
    required this.sent,
    this.joinsAbove = false,
    this.joinsBelow = false,
  });
  @override
  void paint(Canvas canvas, Size size) {
    const full = Radius.circular(18), joint = Radius.circular(5);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Offset.zero & size,
        topLeft: !sent && joinsAbove ? joint : full,
        topRight: sent && joinsAbove ? joint : full,
        bottomLeft: !sent ? joint : full,
        bottomRight: sent ? joint : full,
      ),
      Paint()..color = color,
    );
    if (!joinsBelow) {
      final x = sent ? size.width : 0.0, dir = sent ? 1.0 : -1.0;
      final y = size.height;
      canvas.drawPath(
        Path()
          ..moveTo(x, y - 12)
          ..quadraticBezierTo(x, y - 3, x + dir * 6, y)
          ..lineTo(x - dir * 9, y)
          ..close(),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(MessageBubblePainter old) =>
      color != old.color ||
      sent != old.sent ||
      joinsAbove != old.joinsAbove ||
      joinsBelow != old.joinsBelow;
}

class MessageBubble extends StatelessWidget {
  final bool sent, joinsAbove, joinsBelow, vanishing;
  final Widget child;
  const MessageBubble({
    super.key,
    required this.sent,
    required this.child,
    this.joinsAbove = false,
    this.joinsBelow = false,
    this.vanishing = false,
  });
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return AnimatedOpacity(
      opacity: vanishing ? 0 : 1,
      duration: const Duration(milliseconds: 220),
      child: AnimatedScale(
        scale: vanishing ? 0.88 : 1,
        duration: const Duration(milliseconds: 220),
        child: CustomPaint(
          painter: MessageBubblePainter(
            sent: sent,
            joinsAbove: joinsAbove,
            joinsBelow: joinsBelow,
            color: sent ? c.primaryContainer : c.surfaceContainerHigh,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: child,
          ),
        ),
      ),
    );
  }
}

class MetadataBadge extends StatelessWidget {
  const MetadataBadge({super.key});
  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      color: Color(0xff104339),
      borderRadius: BorderRadius.all(Radius.circular(12)),
    ),
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: 4, horizontal: 9),
      child: Text(
        '✓  EXIF и GPS очищены',
        style: TextStyle(color: Color(0xff95f4c8), fontSize: 12),
      ),
    ),
  );
}
