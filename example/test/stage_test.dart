import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:tobii_hub_example/stage/gaze_layer.dart';
import 'package:tobii_hub_example/stage/head_layer.dart';
import 'package:tobii_hub_example/track/tracking.dart';

void main() {
  const size = Size(600, 400);
  const centre = Offset(300, 200);

  FaceProjection projection({
    double tx = 0,
    double ty = 0,
    double pitch = 0,
    double yaw = 0,
    double roll = 0,
    double scale = 1,
  }) {
    return FaceProjection(
      pose: HeadPose(
        tx: tx,
        ty: ty,
        pitch: pitch,
        yaw: yaw,
        roll: roll,
        scale: scale,
      ),
      size: size,
    );
  }

  group('FaceProjection', () {
    test('puts the model origin at the centre of the stage', () {
      final face = projection();

      final point = face.place(face.turn(const V3(0, 0, 0)));

      expect(point.dx, closeTo(centre.dx, 1e-9));
      expect(point.dy, closeTo(centre.dy, 1e-9));
    });

    test('sends the model +x right and +y up the screen', () {
      final face = projection();

      expect(
        face.place(face.turn(const V3(1, 0, 0))).dx,
        greaterThan(centre.dx),
      );
      expect(face.place(face.turn(const V3(0, 1, 0))).dy, lessThan(centre.dy));
    });

    test('turns the nose to the screen right for a positive yaw', () {
      final face = projection(yaw: 0.5);

      // The nose tip sits on the model's +z, so a yaw swings it sideways: the
      // device reports + for the user turning to their own left, which the
      // viewer sees as the right of the image.
      expect(
        face.place(face.turn(const V3(0, 0, 1))).dx,
        greaterThan(centre.dx),
      );
    });

    test('tucks the chin up the screen for a positive drawn pitch', () {
      final tilted = projection(pitch: 0.5);
      final rest = projection();

      // A positive drawn pitch is the user looking down, so the chin swings
      // away from the viewer and rides up toward the nose — while staying
      // below the middle of the face.
      final chinTilted = tilted.place(tilted.turn(const V3(0, -1, 0))).dy;
      final chinRest = rest.place(rest.turn(const V3(0, -1, 0))).dy;

      expect(chinTilted, lessThan(chinRest));
      expect(chinTilted, greaterThan(centre.dy));
    });

    test('rolls the face about the view axis', () {
      final face = projection(roll: math.pi / 2);

      final point = face.place(face.turn(const V3(1, 0, 0)));

      // A quarter roll takes +x onto +y, which is up the screen.
      expect(point.dx, closeTo(centre.dx, 1e-6));
      expect(point.dy, lessThan(centre.dy));
    });

    test('shifts the whole face by the pose translation', () {
      final shifted = projection(tx: 10);

      final point = shifted.place(shifted.turn(const V3(0, 0, 0)));

      // gain is shortestSide / 240 = 400 / 240.
      expect(point.dx, closeTo(centre.dx + 10 * 400 / 240, 1e-9));
    });

    test('keeps a wild translation inside the stage', () {
      final far = projection(tx: 100000, ty: -100000);

      final point = far.place(far.turn(const V3(0, 0, 0)));

      expect(point.dx, lessThan(size.width));
      expect(point.dx, greaterThan(0));
      expect(point.dy, lessThan(size.height));
      expect(point.dy, greaterThan(0));
    });

    test('spreads the face wider the nearer the head is', () {
      final near = projection(scale: 1.5);
      final rest = projection();

      final nearX = near.place(near.turn(const V3(1, 0, 0))).dx;
      final restX = rest.place(rest.turn(const V3(1, 0, 0))).dx;

      expect(nearX - centre.dx, greaterThan(restX - centre.dx));
    });

    test('bands depth from far to near and clamps beyond the reach', () {
      final face = projection();

      expect(face.band(-FaceProjection.reach), 0);
      expect(face.band(FaceProjection.reach), FaceProjection.bands - 1);
      expect(face.band(-50), 0);
      expect(face.band(50), FaceProjection.bands - 1);
      expect(face.band(0), FaceProjection.bands ~/ 2);
    });

    test('never draws a dot thinner than a hairline', () {
      final tiny = FaceProjection(
        pose: HeadPose.identity,
        size: const Size(20, 20),
      );

      expect(tiny.dot, greaterThanOrEqualTo(1.5));
    });
  });

  group('gazeToStage', () {
    test('maps the normalized point onto the stage', () {
      expect(gazeToStage(const Offset(0.5, 0.5), size), centre);
      expect(gazeToStage(const Offset(0, 0), size), Offset.zero);
      expect(gazeToStage(const Offset(1, 1), size), const Offset(600, 400));
    });

    test('clamps a point outside 0..1 onto the edge', () {
      expect(gazeToStage(const Offset(-3, 9), size), const Offset(0, 400));
    });
  });

  group('HeadStyle', () {
    test('offers points and wireframe', () {
      expect(HeadStyle.values, [HeadStyle.points, HeadStyle.wireframe]);
    });
  });
}
