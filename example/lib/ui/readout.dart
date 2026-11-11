/// The words under the stage.
///
/// Both streams are readable at once now, so each layer gets its own line and
/// each line has to say what is actually happening — including the states the
/// old single-mode demo could not express. See [StreamState].
library;

import 'dart:math' as math;

import 'package:tobii_eye_tracker/tobii_eye_tracker.dart';

import '../track/health.dart';

/// How the gaze auto-calibration is doing. Two booleans admitted a fourth,
/// meaningless combination ("not calibrated, but ready"); three states do not.
enum GazeCalibration {
  /// The raw tracker point is drawn as it comes.
  off,

  /// Learning the envelope — the user has not looked into every corner yet.
  training,

  /// The observed envelope is wide enough to stretch onto the stage.
  ready,
}

const String _off = 'off';
const String _lost = 'lost';
const String _noData = 'no data';
const String _noFace = 'waiting for a face…';
const String _noPoint = 'waiting for a gaze point…';

/// The head layer's line: its pose, or why there is none.
String headLine(StreamState state, HeadSample? sample) {
  return switch (state) {
    .off => _off,
    .waiting => _noFace,
    .silent =>
      'no head pose in 20 s — '
          "are the daemon's pose models installed?",
    .lost => _lost,
    .stale => _noData,
    .live => sample == null ? _noFace : _pose(sample),
  };
}

/// The gaze layer's line: the raw point as the tracker reports it, plus how the
/// auto-calibration is doing, or why there is no point.
String gazeLine(
  StreamState state,
  GazeSample? sample, {
  required GazeCalibration calibration,
}) {
  return switch (state) {
    .off => _off,
    .waiting => _noPoint,
    .silent => 'no gaze in 20 s',
    .lost => _lost,
    .stale => _noData,
    .live => sample == null ? _noPoint : _point(sample, calibration),
  };
}

String _pose(HeadSample h) {
  double deg(double radians) => radians * 180 / math.pi;

  return 'tx ${h.px.toStringAsFixed(0)}mm   '
      'ty ${h.py.toStringAsFixed(0)}mm   '
      'tz ${h.pz.toStringAsFixed(0)}mm   '
      'pitch ${deg(h.rx).toStringAsFixed(1)}°   '
      'yaw ${deg(h.ry).toStringAsFixed(1)}°   '
      'roll ${deg(h.rz).toStringAsFixed(1)}°';
}

String _point(GazeSample g, GazeCalibration calibration) {
  final raw = 'raw x ${g.x.toStringAsFixed(3)}   y ${g.y.toStringAsFixed(3)}';

  return switch (calibration) {
    .off => raw,
    .training => '$raw   training — look into each corner',
    .ready => '$raw   calibrated',
  };
}
