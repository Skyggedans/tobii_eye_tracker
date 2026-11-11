/// The demo's tracking maths: smoothing, calibration and the pose it draws.
///
/// Nothing here touches Flutter beyond `dart:ui`'s [Offset], so all of it is
/// unit-testable without a widget tree.
library;

import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:tobii_eye_tracker/tobii_eye_tracker.dart';

/// One-Euro filter (Casiez et al. 2012): a low-pass whose cutoff rises with the
/// signal's speed. At low speed (fixation/still) the cutoff is low → heavy
/// smoothing, so the value stops shaking; at high speed the cutoff rises →
/// little lag, so it keeps up. Tune with [minCutoff] (lower = steadier when
/// still) and [beta] (higher = snappier when moving).
class OneEuroFilter {
  OneEuroFilter({this.minCutoff = 1.0, this.beta = 0.0});

  final double minCutoff;
  final double beta;

  /// Cutoff for the derivative (speed) low-pass. The default works well; left
  /// as a constant rather than a knob.
  static const double _dCutoff = 1.0;

  double? _xPrev;
  double? _dxPrev;
  int? _tPrevUs;

  static double _alpha(double cutoff, double dt) {
    final tau = 1.0 / (2 * math.pi * cutoff);

    return 1.0 / (1.0 + tau / dt);
  }

  void reset() {
    _xPrev = null;
    _dxPrev = null;
    _tPrevUs = null;
  }

  double filter(double x, int tUs) {
    if (_tPrevUs == null) {
      _xPrev = x;
      _dxPrev = 0.0;
      _tPrevUs = tUs;

      return x;
    }

    var dt = (tUs - _tPrevUs!) / 1e6;

    if (dt <= 0) dt = 1 / 60; // guard against equal/out-of-order timestamps

    final dx = (x - _xPrev!) / dt;
    final aD = _alpha(_dCutoff, dt);
    final dxHat = aD * dx + (1 - aD) * _dxPrev!;
    final cutoff = minCutoff + beta * dxHat.abs();
    final a = _alpha(cutoff, dt);
    final xHat = a * x + (1 - a) * _xPrev!;

    _xPrev = xHat;
    _dxPrev = dxHat;
    _tPrevUs = tUs;

    return xHat;
  }
}

/// Adaptive auto-calibration: the tracker's normalized gaze only spans a narrow,
/// off-center sub-range of 0..1, so we learn the observed [min..max] per axis
/// and remap it onto the full 0..1 rectangle. Mirrors the approach used by the
/// `tobii-gaze-keys` client. Grows the envelope to fit new samples, then relaxes
/// it gently toward the center so a one-off outlier can't pin an extreme.
class GazeCalibrator {
  static const double _minSpan = 0.08; // need this much range before remapping
  static const double _relax = 0.0008; // per-sample pull toward center

  double _xMin = double.infinity, _xMax = double.negativeInfinity;
  double _yMin = double.infinity, _yMax = double.negativeInfinity;

  bool get isReady =>
      (_xMax - _xMin) >= _minSpan && (_yMax - _yMin) >= _minSpan;

  void reset() {
    _xMin = _yMin = double.infinity;
    _xMax = _yMax = double.negativeInfinity;
  }

  void observe(double x, double y) {
    _xMin = x < _xMin ? x : _xMin;
    _xMax = x > _xMax ? x : _xMax;
    _yMin = y < _yMin ? y : _yMin;
    _yMax = y > _yMax ? y : _yMax;

    final cx = 0.5 * (_xMin + _xMax);
    final cy = 0.5 * (_yMin + _yMax);

    _xMin += (cx - _xMin) * _relax;
    _xMax += (cx - _xMax) * _relax;
    _yMin += (cy - _yMin) * _relax;
    _yMax += (cy - _yMax) * _relax;
  }

  /// Remap a raw gaze sample to a 0..1 point. Until the observed range is wide
  /// enough we keep the point centered so it doesn't jitter from noise.
  Offset map(double x, double y) {
    if (!isReady) return const Offset(0.5, 0.5);

    return Offset(
      ((x - _xMin) / (_xMax - _xMin)).clamp(0.0, 1.0),
      ((y - _yMin) / (_yMax - _yMin)).clamp(0.0, 1.0),
    );
  }
}

/// Captures a rest pose from the first valid samples, then reports the pose
/// relative to it and a scale derived from how the head distance changes. The
/// daemon's head pose is absolute (display frame), so this is its only centring.
class HeadCalibrator {
  static const int _samples = 30;

  double? _ox, _oy, _oz, _orx, _ory, _orz;
  double _sx = 0, _sy = 0, _sz = 0, _srx = 0, _sry = 0, _srz = 0;
  int _n = 0;

  bool get isReady => _ox != null;

  /// Drop the rest pose; the next [_samples] valid samples capture a new one.
  void recenter() {
    _ox = _oy = _oz = _orx = _ory = _orz = null;
    _sx = _sy = _sz = _srx = _sry = _srz = 0;
    _n = 0;
  }

  void observe(HeadSample h) {
    if (_ox != null) return;

    _sx += h.px;
    _sy += h.py;
    _sz += h.pz;
    _srx += h.rx;
    _sry += h.ry;
    _srz += h.rz;
    _n++;

    if (_n >= _samples) {
      _ox = _sx / _n;
      _oy = _sy / _n;
      _oz = _sz / _n;
      _orx = _srx / _n;
      _ory = _sry / _n;
      _orz = _srz / _n;
    }
  }

  /// The pose relative to the captured rest pose, with the signs the device
  /// reports: pitch is + chin up and roll + toward the left shoulder. The
  /// drawing layer flips those two through [HeadPose.forDrawing].
  HeadPose center(HeadSample h) {
    final ox = _ox;

    if (ox == null) return HeadPose.identity;

    final scale = (h.pz.abs() < 1 ? 1.0 : (_oz! / h.pz)).clamp(0.6, 1.7);

    return HeadPose(
      tx: h.px - ox,
      ty: h.py - _oy!,
      pitch: h.rx - _orx!,
      yaw: h.ry - _ory!,
      roll: h.rz - _orz!,
      scale: scale.toDouble(),
    );
  }
}

/// A smoothed head pose for display: translation in millimetres and Euler
/// angles in radians, both relative to the captured rest pose, and a
/// depth-driven scale.
class HeadPose {
  const HeadPose({
    required this.tx,
    required this.ty,
    required this.pitch,
    required this.yaw,
    required this.roll,
    required this.scale,
  });

  /// The rest pose itself: no offset, no rotation, no zoom.
  static const HeadPose identity = HeadPose(
    tx: 0,
    ty: 0,
    pitch: 0,
    yaw: 0,
    roll: 0,
    scale: 1,
  );

  final double tx, ty; // mm, relative to rest
  final double pitch, yaw, roll; // radians, relative to rest
  final double scale; // 1.0 at rest distance, larger when closer

  /// The same pose in the screen's sense of the angles. The device reports
  /// pitch + chin up and roll + toward the left shoulder, the opposite of what
  /// the head layer draws for a positive angle.
  HeadPose get forDrawing => HeadPose(
    tx: tx,
    ty: ty,
    pitch: -pitch,
    yaw: yaw,
    roll: -roll,
    scale: scale,
  );

  static HeadPose lerp(HeadPose a, HeadPose b, double t) => HeadPose(
    tx: a.tx + (b.tx - a.tx) * t,
    ty: a.ty + (b.ty - a.ty) * t,
    pitch: a.pitch + (b.pitch - a.pitch) * t,
    yaw: a.yaw + (b.yaw - a.yaw) * t,
    roll: a.roll + (b.roll - a.roll) * t,
    scale: a.scale + (b.scale - a.scale) * t,
  );

  /// A rough "distance" used to detect when easing has settled.
  double maxDelta(HeadPose o) => [
    (tx - o.tx).abs() / 100,
    (ty - o.ty).abs() / 100,
    (pitch - o.pitch).abs(),
    (yaw - o.yaw).abs(),
    (roll - o.roll).abs(),
    (scale - o.scale).abs(),
  ].reduce(math.max);
}

/// A 3-vector in the head model's space.
class V3 {
  const V3(this.x, this.y, this.z);

  final double x, y, z;
}
