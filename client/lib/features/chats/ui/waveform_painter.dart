import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class WaveformPainter extends CustomPainter {
  final List<int> levels;
  final double progress;
  final Color played, remaining;
  const WaveformPainter(
    this.levels,
    this.progress,
    this.played,
    this.remaining,
  );
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final step = size.width / 48;
    final paint = Paint()
      ..strokeWidth = step * .6
      ..strokeCap = StrokeCap.round;
    final mid = size.height / 2;
    final cursor = size.width * progress.clamp(0, 1);
    for (int i = 0; i < 48; i++) {
      final value = levels.length == 48 ? levels[i].clamp(0, 255) / 255 : 0.0;
      final h = math.max(1.0, (mid - step * .4) * value);
      final x = (i + .5) * step;
      paint.color = Color.lerp(
        remaining,
        played,
        ((cursor - x) / step + .5).clamp(0, 1),
      )!;
      canvas.drawLine(Offset(x, mid - h), Offset(x, mid + h), paint);
    }
  }

  @override
  bool shouldRepaint(WaveformPainter old) =>
      levels != old.levels ||
      progress != old.progress ||
      played != old.played ||
      remaining != old.remaining;
}

class VoiceWaveform extends StatelessWidget {
  final List<int> levels;
  final double progress;
  final bool masked;
  final ValueChanged<double> seek;
  const VoiceWaveform(
    this.levels,
    this.progress,
    this.masked,
    this.seek, {
    super.key,
  });
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        if (masked)
          Tooltip(
            message: 'Тембр изменён',
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(
                Icons.graphic_eq,
                size: 16,
                color: theme.colorScheme.secondary,
              ),
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (_, box) {
              void jump(Offset p) => seek((p.dx / box.maxWidth).clamp(0, 1));
              return Semantics(
                label: 'Перемотка',
                value: '${(progress * 100).round()}%',
                increasedValue:
                    '${(progress * 100 + 10).round().clamp(0, 100)}%',
                decreasedValue:
                    '${(progress * 100 - 10).round().clamp(0, 100)}%',
                onIncrease: () => seek((progress + .1).clamp(0, 1)),
                onDecrease: () => seek((progress - .1).clamp(0, 1)),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => jump(d.localPosition),
                  onHorizontalDragEnd: (d) => jump(d.localPosition),
                  child: RepaintBoundary(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: progress),
                      duration: const Duration(milliseconds: 120),
                      curve: Curves.linear,
                      builder: (_, v, _) => CustomPaint(
                        size: Size(box.maxWidth, 36),
                        painter: WaveformPainter(
                          levels,
                          v,
                          theme.colorScheme.secondary,
                          theme.colorScheme.onSurface.withValues(alpha: .42),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
