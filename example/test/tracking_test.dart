import 'package:flutter_test/flutter_test.dart';
import 'package:tobii_hub_example/track/tracking.dart';

import 'samples.dart';

void main() {
  group('OneEuroFilter', () {
    test('passes the first sample through untouched', () {
      final filter = OneEuroFilter(minCutoff: 0.9, beta: 0.6);

      expect(filter.filter(0.42, 0), 0.42);
    });

    test('settles on a constant input', () {
      final filter = OneEuroFilter(minCutoff: 0.9, beta: 0.6);
      var out = filter.filter(0.2, 0);

      for (final i in Iterable<int>.generate(100)) {
        out = filter.filter(0.2, (i + 1) * 30000);
      }

      expect(out, closeTo(0.2, 1e-9));
    });

    test('a higher beta keeps up with a step better', () {
      final slow = OneEuroFilter(minCutoff: 0.9, beta: 0.0);
      final fast = OneEuroFilter(minCutoff: 0.9, beta: 4.0);

      slow.filter(0, 0);
      fast.filter(0, 0);

      final slowOut = slow.filter(1, 30000);
      final fastOut = fast.filter(1, 30000);

      expect(fastOut, greaterThan(slowOut));
    });

    test('survives an equal or out-of-order timestamp', () {
      final filter = OneEuroFilter(minCutoff: 0.9, beta: 0.6);

      filter.filter(0.1, 1000);

      final repeated = filter.filter(0.2, 1000);
      final backwards = filter.filter(0.3, 500);

      expect(repeated.isFinite, isTrue);
      expect(backwards.isFinite, isTrue);
    });

    test('reset forgets the history', () {
      final filter = OneEuroFilter(minCutoff: 0.9, beta: 0.6);

      filter.filter(0.0, 0);
      filter.filter(0.0, 30000);
      filter.reset();

      expect(filter.filter(0.9, 60000), 0.9);
    });
  });

  group('GazeCalibrator', () {
    test('holds the point centred until the observed span is wide enough', () {
      final calibrator = GazeCalibrator();

      calibrator.observe(0.50, 0.50);
      calibrator.observe(0.52, 0.52);

      expect(calibrator.isReady, isFalse);
      expect(calibrator.map(0.52, 0.52), const Offset(0.5, 0.5));
    });

    test('stretches the observed envelope onto the full 0..1 rectangle', () {
      final calibrator = GazeCalibrator();

      calibrator.observe(0.2, 0.3);
      calibrator.observe(0.8, 0.7);

      expect(calibrator.isReady, isTrue);

      final middle = calibrator.map(0.5, 0.5);

      expect(middle.dx, closeTo(0.5, 1e-3));
      expect(middle.dy, closeTo(0.5, 1e-3));
    });

    test('clamps a sample outside the envelope into 0..1', () {
      final calibrator = GazeCalibrator();

      calibrator.observe(0.2, 0.3);
      calibrator.observe(0.8, 0.7);

      expect(calibrator.map(0.0, 0.0), const Offset(0.0, 0.0));
      expect(calibrator.map(1.0, 1.0), const Offset(1.0, 1.0));
    });

    test('relaxes toward the centre so one outlier cannot pin an extreme', () {
      final calibrator = GazeCalibrator();

      calibrator.observe(0.5, 0.5);
      calibrator.observe(0.9, 0.9);

      expect(calibrator.isReady, isTrue);

      for (final _ in Iterable<int>.generate(5000)) {
        calibrator.observe(0.5, 0.5);
      }

      expect(calibrator.isReady, isFalse);
    });

    test('reset clears the envelope', () {
      final calibrator = GazeCalibrator();

      calibrator.observe(0.2, 0.3);
      calibrator.observe(0.8, 0.7);
      calibrator.reset();

      expect(calibrator.isReady, isFalse);
    });
  });

  group('HeadCalibrator', () {
    /// Feeds the 30 samples the calibrator needs to capture a rest pose.
    void arm(HeadCalibrator calibrator, {double z = 600}) {
      for (final _ in Iterable<int>.generate(30)) {
        calibrator.observe(headSample(z: z));
      }
    }

    test('reports an identity pose until the rest pose is captured', () {
      final calibrator = HeadCalibrator();

      calibrator.observe(headSample(x: 40, pitch: 0.3));

      expect(calibrator.isReady, isFalse);

      final pose = calibrator.center(headSample(x: 40, pitch: 0.3));

      expect(pose.tx, 0);
      expect(pose.pitch, 0);
      expect(pose.scale, 1);
    });

    test('becomes ready on the thirtieth valid sample', () {
      final calibrator = HeadCalibrator();

      for (final _ in Iterable<int>.generate(29)) {
        calibrator.observe(headSample());
      }

      expect(calibrator.isReady, isFalse);

      calibrator.observe(headSample());

      expect(calibrator.isReady, isTrue);
    });

    test('reports the rest pose itself as zero', () {
      final calibrator = HeadCalibrator();

      arm(calibrator);

      final pose = calibrator.center(headSample());

      expect([
        pose.tx,
        pose.ty,
        pose.pitch,
        pose.yaw,
        pose.roll,
      ], everyElement(closeTo(0, 1e-6)));
      expect(pose.scale, closeTo(1, 1e-6));
    });

    test('reports translation and angles relative to the rest pose', () {
      final calibrator = HeadCalibrator();

      arm(calibrator);

      final pose = calibrator.center(
        headSample(x: 30, y: -20, pitch: 0.25, yaw: -0.5, roll: 0.125),
      );

      expect(pose.tx, closeTo(30, 1e-6));
      expect(pose.ty, closeTo(-20, 1e-6));
      expect(pose.pitch, closeTo(0.25, 1e-6));
      expect(pose.yaw, closeTo(-0.5, 1e-6));
      expect(pose.roll, closeTo(0.125, 1e-6));
    });

    test('scales with the rest distance over the current one, clamped', () {
      final calibrator = HeadCalibrator();

      arm(calibrator);

      expect(calibrator.center(headSample(z: 750)).scale, closeTo(0.8, 1e-6));
      expect(calibrator.center(headSample(z: 100)).scale, 1.7);
      expect(calibrator.center(headSample(z: 5000)).scale, 0.6);
    });

    test('recenter re-arms the rest pose', () {
      final calibrator = HeadCalibrator();

      arm(calibrator);
      calibrator.recenter();

      expect(calibrator.isReady, isFalse);

      arm(calibrator, z: 400);

      expect(calibrator.center(headSample(z: 400)).scale, closeTo(1, 1e-6));
    });
  });

  group('HeadPose', () {
    const a = HeadPose(tx: 0, ty: 0, pitch: 0, yaw: 0, roll: 0, scale: 1);
    const b = HeadPose(
      tx: 10,
      ty: 20,
      pitch: 0.4,
      yaw: 0.8,
      roll: 0.2,
      scale: 1.5,
    );

    test('lerp interpolates every field', () {
      final half = HeadPose.lerp(a, b, 0.5);

      expect(half.tx, closeTo(5, 1e-9));
      expect(half.ty, closeTo(10, 1e-9));
      expect(half.pitch, closeTo(0.2, 1e-9));
      expect(half.yaw, closeTo(0.4, 1e-9));
      expect(half.roll, closeTo(0.1, 1e-9));
      expect(half.scale, closeTo(1.25, 1e-9));
    });

    test('maxDelta scales translation down to compare with the angles', () {
      const shifted = HeadPose(
        tx: 50,
        ty: 0,
        pitch: 0.2,
        yaw: 0,
        roll: 0,
        scale: 1,
      );

      expect(a.maxDelta(shifted), closeTo(0.5, 1e-9));
    });

    test('maxDelta is zero for the same pose', () {
      expect(b.maxDelta(b), 0);
    });

    test('forDrawing flips the pitch and the roll only', () {
      final drawn = b.forDrawing;

      expect(drawn.pitch, -b.pitch);
      expect(drawn.roll, -b.roll);
      expect(drawn.yaw, b.yaw);
      expect(drawn.tx, b.tx);
      expect(drawn.ty, b.ty);
      expect(drawn.scale, b.scale);
    });
  });
}
