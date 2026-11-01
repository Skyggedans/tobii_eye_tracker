/// The one rectangle the head and the gaze share.
library;

import 'package:flutter/widgets.dart';

import '../track/tracking.dart';
import '../ui/theme.dart';
import 'gaze_layer.dart';
import 'head_layer.dart';

/// Stacks the stage's furniture and whichever layers are switched on. The
/// frame is drawn once, by [StageFrame], rather than by each layer, and each
/// layer sits in its own repaint boundary so a head sample at 33 Hz does not
/// repaint the gaze dot and the other way round.
class Stage extends StatelessWidget {
  const Stage({
    required this.head,
    required this.gaze,
    required this.headStyle,
    required this.isHeadShown,
    required this.isGazeShown,
    super.key,
  });

  /// The pose to draw, in the screen's sense of the angles, or null while
  /// nothing has arrived yet.
  final HeadPose? head;

  /// The normalized gaze point, or null while nothing has arrived yet.
  final Offset? gaze;

  final HeadStyle headStyle;
  final bool isHeadShown;
  final bool isGazeShown;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: .expand,
      children: [
        const CustomPaint(painter: StageFrame()),
        if (isHeadShown)
          RepaintBoundary(
            child: CustomPaint(
              painter: HeadLayer(pose: head, style: headStyle),
            ),
          ),
        if (isGazeShown)
          RepaintBoundary(
            child: CustomPaint(painter: GazeLayer(gaze: gaze)),
          ),
      ],
    );
  }
}

/// The stage itself: a slightly lifted ground, a hairline frame, and marks for
/// the centre and the middle of each side.
///
/// Deliberately not a full crosshair: with the head drawn in the middle of the
/// same rectangle, lines across the whole stage would run through the face.
class StageFrame extends CustomPainter {
  const StageFrame();

  /// The arms of the centre cross, and of each side's tick, in px.
  static const double _arm = 9;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = (Offset.zero & size).deflate(0.5);
    final rounded = RRect.fromRectAndRadius(
      frame,
      const Radius.circular(Metrics.radius),
    );

    final hairline = Paint()
      ..style = .stroke
      ..strokeWidth = Metrics.hair
      ..color = Palette.stroke;

    canvas.drawRRect(
      rounded,
      Paint()..color = Palette.panel.withValues(alpha: 0.40),
    );

    canvas.drawRRect(rounded, hairline);

    final centre = frame.center;

    // The centre cross and one tick into the middle of each side, as pairs of
    // endpoints: six segments, one draw call.
    canvas.drawPoints(.lines, [
      centre.translate(-_arm, 0),
      centre.translate(_arm, 0),
      centre.translate(0, -_arm),
      centre.translate(0, _arm),
      Offset(frame.left, centre.dy),
      Offset(frame.left + _arm, centre.dy),
      Offset(frame.right - _arm, centre.dy),
      Offset(frame.right, centre.dy),
      Offset(centre.dx, frame.top),
      Offset(centre.dx, frame.top + _arm),
      Offset(centre.dx, frame.bottom - _arm),
      Offset(centre.dx, frame.bottom),
    ], hairline);
  }

  @override
  bool shouldRepaint(StageFrame old) => false;
}
