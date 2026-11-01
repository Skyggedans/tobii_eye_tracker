/// The head layer: MediaPipe's canonical face, turned by the live head pose and
/// drawn either as a point cloud or as a wireframe.
library;

import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/widgets.dart';

import '../canonical_face.dart';
import '../canonical_face_mesh.dart';
import '../track/tracking.dart';
import '../ui/theme.dart';

/// How the head preview is drawn.
enum HeadStyle {
  /// The 468 vertices as dots, shaded by depth.
  points,

  /// The 1365 edges of the 898 triangles, shaded by depth.
  wireframe,
}

/// MediaPipe's canonical face ([canonicalFace]) as a point cloud in model
/// space: +x right, +y up, +z toward the viewer (the face looks that way), in
/// units of 10 cm, which makes it about as big as a unit sphere.
///
/// The cloud sits 1.13 cm higher than [canonicalFace] has it, which puts the
/// tip of the nose on the z axis: the nose ray from it then runs along that
/// axis, so facing the screen it shrinks to a dot instead of a short stroke.
/// The face turns about a point level with the tip of its nose.
class FaceCloud {
  const FaceCloud._(this.points);

  static const double _unitsPerCm = 0.1;

  /// The height of the tip of the nose (landmark 1) in [canonicalFace], cm.
  static final double _noseTipY = canonicalFace[1].$2;

  static final FaceCloud instance = FaceCloud._([
    for (final (x, y, z) in canonicalFace)
      V3(x * _unitsPerCm, (y - _noseTipY) * _unitsPerCm, z * _unitsPerCm),
  ]);

  /// The face's points, landmark i at index i.
  final List<V3> points;

  /// The tip of the nose, MediaPipe's landmark 1.
  V3 get noseTip => points[1];
}

/// Projects the canonical face for one pose onto one canvas: turns a model
/// point by the pose, places it with a light perspective, and says which depth
/// band it fell in.
///
/// Separate from the painter so the geometry can be tested on its own.
class FaceProjection {
  FaceProjection({required this.pose, required this.size});

  /// The pose in the screen's sense of the angles — see [HeadPose.forDrawing].
  final HeadPose pose;

  final Size size;

  /// Depth bands, drawn far to near.
  static const int bands = 8;

  /// The depth the bands cover, ± about the model's centre. That holds the
  /// face as it faces the screen or turns sideways; tipped up or down past 25
  /// to 30°, the chin or the forehead comes nearer (at most 1.05), and the
  /// clamp in [band] puts those in the end bands.
  static const double reach = 0.8;

  /// A light perspective. The cloud is about a unit sphere, so this is a lens
  /// a little wider than the face.
  static const double focal = 3.2;

  late final Offset _centre = Offset(size.width / 2, size.height / 2);
  late final double _baseScale = size.shortestSide * 0.20 * pose.scale;

  /// mm -> px for the translation.
  late final double _gain = size.shortestSide / 240;

  /// How far the face may be pushed before it would leave the stage. Always
  /// positive: the face is at most 1.4 * 0.20 * 1.7 = 0.48 of the shorter side.
  late final double _maxX = size.width / 2 - _baseScale * 1.3;
  late final double _maxY = size.height / 2 - _baseScale * 1.4;

  late final double _transX = (pose.tx * _gain).clamp(-_maxX, _maxX);

  /// The device's +y is up; screen y grows downward.
  late final double _transY = (-pose.ty * _gain).clamp(-_maxY, _maxY);

  /// The dots' size in px: 2 when the stage's shorter side is 600 and the head
  /// is at its rest distance, and never under 1.5, so that a small stage or a
  /// head far back does not fade the face out.
  late final double dot = math.max(1.5, _baseScale / 60);

  // The rotation belongs to the pose, not to each point: computing these in
  // `turn` cost 6 trig calls per vertex, nearly 2,900 a frame for one rotation.
  late final double _cosPitch = math.cos(pose.pitch);
  late final double _sinPitch = math.sin(pose.pitch);
  late final double _cosYaw = math.cos(pose.yaw);
  late final double _sinYaw = math.sin(pose.yaw);
  late final double _cosRoll = math.cos(pose.roll);
  late final double _sinRoll = math.sin(pose.roll);

  /// Turn a model point by the pose. R = Rz(roll) · Ry(yaw) · Rx(pitch).
  V3 turn(V3 p) {
    // Rx(pitch)
    var y = p.y * _cosPitch - p.z * _sinPitch;
    var z = p.y * _sinPitch + p.z * _cosPitch;
    var x = p.x;

    // Ry(yaw)
    final x2 = x * _cosYaw + z * _sinYaw;
    final z2 = -x * _sinYaw + z * _cosYaw;
    x = x2;
    z = z2;

    // Rz(roll)
    final x3 = x * _cosRoll - y * _sinRoll;
    final y3 = x * _sinRoll + y * _cosRoll;

    return V3(x3, y3, z);
  }

  /// Where a point already turned by [turn] lands on the canvas.
  Offset place(V3 r) {
    final persp = focal / (focal - r.z.clamp(-2.0, focal - 0.3));

    return Offset(
      _centre.dx + _transX + r.x * _baseScale * persp,
      _centre.dy + _transY - r.y * _baseScale * persp,
    );
  }

  /// The depth band a turned point's [z] belongs to; 0 is the farthest.
  int band(double z) =>
      ((z + reach) / (2 * reach) * bands).floor().clamp(0, bands - 1);
}

/// Draws the head preview: the face turned by the pose in the chosen style,
/// plus a short nose ray showing where the head points.
class HeadLayer extends CustomPainter {
  HeadLayer({required this.pose, required this.style});

  /// The pose to draw, or null while there is nothing to show.
  final HeadPose? pose;

  final HeadStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final pose = this.pose;

    if (pose == null) return;

    final face = FaceProjection(pose: pose, size: size);
    final cloud = FaceCloud.instance;
    final turned = cloud.points.map(face.turn).toList(growable: false);
    final placed = turned.map(face.place).toList(growable: false);

    switch (style) {
      case .points:
        _paintPoints(canvas, face, turned, placed);
      case .wireframe:
        _paintWireframe(canvas, face, turned, placed);
    }

    _paintNoseRay(canvas, face, cloud);
  }

  /// The face's points, each in the band of its own depth.
  void _paintPoints(
    Canvas canvas,
    FaceProjection face,
    List<V3> turned,
    List<Offset> placed,
  ) {
    final byBand = _emptyBands();

    for (final (i, point) in turned.indexed) {
      byBand[face.band(point.z)].add(placed[i]);
    }

    _drawBands(
      canvas,
      byBand,
      mode: .points,
      strokeWidth: (near) => face.dot * (0.8 + near),
      alpha: (near) => 0.25 + 0.7 * near,
    );
  }

  /// The mesh's edges, each in the band of its mid depth. `PointMode.lines`
  /// takes pairs of points, two per segment.
  void _paintWireframe(
    Canvas canvas,
    FaceProjection face,
    List<V3> turned,
    List<Offset> placed,
  ) {
    final byBand = _emptyBands();

    for (final (a, b) in canonicalFaceEdges) {
      byBand[face.band((turned[a].z + turned[b].z) / 2)]
        ..add(placed[a])
        ..add(placed[b]);
    }

    _drawBands(
      canvas,
      byBand,
      mode: .lines,
      strokeWidth: (near) => math.max(1.0, face.dot * (0.55 + 0.35 * near)),
      alpha: (near) => 0.18 + 0.62 * near,
    );
  }

  static List<List<Offset>> _emptyBands() =>
      List.generate(FaceProjection.bands, (_) => <Offset>[]);

  /// One draw call per band, far to near: the nearer a band, the heavier and
  /// the brighter it is drawn.
  void _drawBands(
    Canvas canvas,
    List<List<Offset>> byBand, {
    required PointMode mode,
    required double Function(double near) strokeWidth,
    required double Function(double near) alpha,
  }) {
    for (final (band, points) in byBand.indexed) {
      final near = band / (FaceProjection.bands - 1);

      canvas.drawPoints(
        mode,
        points,
        Paint()
          ..strokeCap = .round
          ..strokeWidth = strokeWidth(near)
          ..color = Palette.head.withValues(alpha: alpha(near)),
      );
    }
  }

  void _paintNoseRay(Canvas canvas, FaceProjection face, FaceCloud cloud) {
    final tip = cloud.noseTip;
    final from = face.place(face.turn(tip));
    final to = face.place(face.turn(V3(tip.x, tip.y, tip.z + 0.6)));

    canvas.drawLine(
      from,
      to,
      Paint()
        ..strokeCap = .round
        ..strokeWidth = 2
        ..color = Palette.nose.withValues(alpha: 0.9),
    );

    canvas.drawCircle(to, 3.5, Paint()..color = Palette.nose);
  }

  @override
  bool shouldRepaint(HeadLayer old) {
    if (old.style != style) return true;

    final was = old.pose;
    final now = pose;

    if (was == null || now == null) return was != now;

    return was.maxDelta(now) > 1e-6;
  }
}
