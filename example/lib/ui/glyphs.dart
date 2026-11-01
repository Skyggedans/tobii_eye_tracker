/// The app's icons, drawn rather than set from a font.
///
/// The example used to ship `MaterialIcons-Regular.ttf` and address it through
/// `Icons.*`, but the bundled file is the legacy "Material Icons" v1.015 set
/// and Flutter's constants use the modern numbering, so five of the eight
/// icons it asked for were not in the font at all — and with no system font
/// fallback in the GLFW embedder they rendered as tofu. These six glyphs are
/// all the app needs, and painting them keeps them in the same hairline weight
/// as the stage's frame and wireframe.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The icons the app uses.
enum Glyph {
  /// An oval face with the nose dot the stage also draws.
  head,

  /// An eye with a filled pupil.
  gaze,

  /// A grid of dots: the head drawn as a point cloud.
  points,

  /// Two triangles sharing an edge: the head drawn as a mesh.
  wireframe,

  /// Corner brackets round a centre dot: capture a new rest pose.
  recenter,

  /// A circular arrow: start the gaze calibration envelope over.
  retrain,
}

/// One [Glyph], square, [size] by [size], stroked in [color].
class GlyphIcon extends StatelessWidget {
  const GlyphIcon(this.glyph, {required this.color, this.size = 14, super.key});

  final Glyph glyph;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _GlyphPainter(glyph: glyph, color: color),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter({required this.glyph, required this.color});

  final Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;

    final stroke = Paint()
      ..style = .stroke
      ..strokeWidth = math.max(1.0, s / 12)
      ..strokeCap = .round
      ..strokeJoin = .round
      ..color = color;

    final fill = Paint()
      ..strokeCap = .round
      ..color = color;

    switch (glyph) {
      case .head:
        _paintHead(canvas, s, stroke, fill);
      case .gaze:
        _paintGaze(canvas, s, stroke, fill);
      case .points:
        _paintPoints(canvas, s, fill);
      case .wireframe:
        _paintWireframe(canvas, s, stroke);
      case .recenter:
        _paintRecenter(canvas, s, stroke, fill);
      case .retrain:
        _paintRetrain(canvas, s, stroke);
    }
  }

  void _paintHead(Canvas canvas, double s, Paint stroke, Paint fill) {
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s * 0.46, s * 0.5),
        width: s * 0.62,
        height: s * 0.76,
      ),
      stroke,
    );

    canvas.drawCircle(Offset(s * 0.74, s * 0.52), s * 0.075, fill);
  }

  void _paintGaze(Canvas canvas, double s, Paint stroke, Paint fill) {
    final lens = Path()
      ..moveTo(s * 0.08, s * 0.5)
      ..quadraticBezierTo(s * 0.5, s * 0.1, s * 0.92, s * 0.5)
      ..quadraticBezierTo(s * 0.5, s * 0.9, s * 0.08, s * 0.5)
      ..close();

    canvas.drawPath(lens, stroke);
    canvas.drawCircle(Offset(s * 0.5, s * 0.5), s * 0.13, fill);
  }

  void _paintPoints(Canvas canvas, double s, Paint fill) {
    const steps = [0.22, 0.5, 0.78];

    final dots = [
      for (final y in steps)
        for (final x in steps) Offset(s * x, s * y),
    ];

    canvas.drawPoints(
      .points,
      dots,
      Paint()
        ..strokeCap = .round
        ..strokeWidth = s * 0.15
        ..color = fill.color,
    );
  }

  void _paintWireframe(Canvas canvas, double s, Paint stroke) {
    final top = Offset(s * 0.5, s * 0.1);
    final left = Offset(s * 0.1, s * 0.46);
    final right = Offset(s * 0.9, s * 0.46);
    final bottom = Offset(s * 0.5, s * 0.9);

    final mesh = Path()
      ..moveTo(left.dx, left.dy)
      ..lineTo(top.dx, top.dy)
      ..lineTo(right.dx, right.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..close()
      ..moveTo(left.dx, left.dy)
      ..lineTo(right.dx, right.dy);

    canvas.drawPath(mesh, stroke);
  }

  void _paintRecenter(Canvas canvas, double s, Paint stroke, Paint fill) {
    const inset = 0.1;
    const arm = 0.26;

    final corners = Path();

    for (final (dx, dy) in [(1, 1), (-1, 1), (1, -1), (-1, -1)]) {
      final x = dx > 0 ? s * inset : s * (1 - inset);
      final y = dy > 0 ? s * inset : s * (1 - inset);

      corners
        ..moveTo(x + dx * s * arm, y)
        ..lineTo(x, y)
        ..lineTo(x, y + dy * s * arm);
    }

    canvas.drawPath(corners, stroke);
    canvas.drawCircle(Offset(s * 0.5, s * 0.5), s * 0.1, fill);
  }

  void _paintRetrain(Canvas canvas, double s, Paint stroke) {
    final box = Rect.fromCenter(
      center: Offset(s * 0.5, s * 0.52),
      width: s * 0.68,
      height: s * 0.68,
    );

    const start = -math.pi * 0.35;
    const sweep = math.pi * 1.6;

    canvas.drawArc(box, start, sweep, false, stroke);

    final tip = Offset(
      box.center.dx + box.width / 2 * math.cos(start),
      box.center.dy + box.height / 2 * math.sin(start),
    );

    final head = Path()
      ..moveTo(tip.dx - s * 0.2, tip.dy - s * 0.04)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(tip.dx + s * 0.02, tip.dy - s * 0.21);

    canvas.drawPath(head, stroke);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}
