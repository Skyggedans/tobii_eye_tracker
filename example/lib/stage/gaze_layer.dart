/// The gaze layer: one bright point where the tracker says you are looking.
library;

import 'package:flutter/widgets.dart';

import '../ui/theme.dart';

/// Where a normalized gaze point (0..1, origin top-left) lands on a stage of
/// [size]. A point outside the unit square is clamped onto the edge rather
/// than dropped, so a gaze just off the screen still shows which way it went.
Offset gazeToStage(Offset gaze, Size size) {
  return Offset(
    gaze.dx.clamp(0.0, 1.0) * size.width,
    gaze.dy.clamp(0.0, 1.0) * size.height,
  );
}

/// Draws the gaze point: a soft halo, a solid core and a thin ring, which is
/// what keeps it readable on top of the head's point cloud.
class GazeLayer extends CustomPainter {
  GazeLayer({required this.gaze});

  /// The normalized gaze point, or null while there is nothing to show.
  final Offset? gaze;

  @override
  void paint(Canvas canvas, Size size) {
    final gaze = this.gaze;

    if (gaze == null) return;

    final point = gazeToStage(gaze, size);

    canvas.drawCircle(
      point,
      26,
      Paint()..color = Palette.gaze.withValues(alpha: 0.16),
    );

    canvas.drawCircle(point, 9, Paint()..color = Palette.gaze);

    canvas.drawCircle(
      point,
      9,
      Paint()
        ..style = .stroke
        ..strokeWidth = 1.5
        ..color = Palette.background.withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(GazeLayer old) => old.gaze != gaze;
}
