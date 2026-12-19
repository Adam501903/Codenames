import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// A picture of the screen that cracks from [impact], then falls apart. At the end only darkness is left.
class ScreenBreak extends StatelessWidget {
  const ScreenBreak(
      {super.key,
      required this.time,
      required this.screen,
      required this.impact});

  final Animation<double> time;
  final ui.Image screen;
  final Offset impact;

  static const duration = Duration(milliseconds: 2000);

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size.infinite, painter: _BreakPainter(time, screen, impact));
}

class _BreakPainter extends CustomPainter {
  _BreakPainter(this.time, this.screen, this.impact) : super(repaint: time);

  final Animation<double> time;
  final ui.Image screen;
  final Offset impact;

  static const _spokes = 14;
  static const _rings = [0.0, 0.07, 0.17, 0.36, 1.25];

  /// The part of the time in which it cracks; the rest is for falling.
  static const _cracked = 0.35;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(const Color(0xFF060A14), BlendMode.src);
    final t = time.value;
    if (t >= 1) return;
    final reach = size.bottomRight(Offset.zero).distance;
    // The same cracks in every frame.
    final random = math.Random(5);
    final corners = [
      for (final ring in _rings)
        [
          for (var spoke = 0; spoke < _spokes; spoke++)
            impact +
                Offset.fromDirection(
                    (spoke + random.nextDouble() * 0.6) * 2 * math.pi / _spokes,
                    ring * reach * (0.8 + random.nextDouble() * 0.4))
        ]
    ];
    final crack = (t / _cracked).clamp(0.0, 1.0);
    final fall = ((t - _cracked) / (1 - _cracked)).clamp(0.0, 1.0);
    final shake = 12 * (1 - crack);
    canvas.translate(
        shake * math.sin(crack * 40), shake * math.cos(crack * 31));
    final picture =
        Offset.zero & Size(screen.width.toDouble(), screen.height.toDouble());
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = const Color(0xD9FFFFFF);
    void drawScreen() => canvas.drawImageRect(screen, picture,
        Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);

    if (fall == 0) {
      drawScreen();
      canvas.clipPath(Path()
        ..addOval(Rect.fromCircle(
            center: impact, radius: reach * Curves.easeOut.transform(crack))));
    }
    // Back to front: the pieces around the impact go first.
    for (var ring = _rings.length - 2; ring >= 0; ring--) {
      for (var spoke = 0; spoke < _spokes; spoke++) {
        final next = (spoke + 1) % _spokes;
        final outline = [
          corners[ring][spoke],
          corners[ring + 1][spoke],
          corners[ring + 1][next],
          corners[ring][next],
        ];
        final spin = random.nextDouble() * 3 - 1.5;
        final wait = 0.1 * ring + 0.1 * random.nextDouble();
        final piece = Path()..addPolygon(outline, true);
        if (fall == 0) {
          canvas.drawPath(piece, edge);
          continue;
        }
        final gone = ((fall - wait) / (1 - wait)).clamp(0.0, 1.0);
        final middle = outline.reduce((a, b) => a + b) / 4;
        final away =
            Offset.fromDirection((middle - impact).direction, 70 * gone);
        canvas
          ..save()
          ..translate(middle.dx + away.dx,
              middle.dy + away.dy + 1.8 * reach * gone * gone)
          ..rotate(spin * gone)
          ..translate(-middle.dx, -middle.dy)
          ..save()
          ..clipPath(piece);
        drawScreen();
        canvas
          ..restore()
          ..drawPath(piece, edge)
          ..restore();
      }
    }
  }

  @override
  bool shouldRepaint(_BreakPainter old) =>
      old.screen != screen || old.impact != impact;
}
