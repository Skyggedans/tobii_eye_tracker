/// The samples the tests assert on, in one place.
///
/// The same pose used to be spelled out in three files — as a [HeadSample], as
/// the channel map the Rust side sends, and as a builder for the maths tests —
/// with the eleven numbers copied each time, so editing one silently stopped
/// the others testing the same thing.
library;

import 'package:tobii_eye_tracker/tobii_eye_tracker.dart';

/// A head left of centre, raised, turned to its own right and tipped down.
/// Its readout line is `tx -12mm … pitch 7.2° yaw -21.4° roll 1.1°`.
const HeadSample posedHead = HeadSample(
  timestampUs: 9613320391,
  isPositionValid: true,
  isRxValid: true,
  isRyValid: true,
  isRzValid: true,
  px: -12.4,
  py: 48.2,
  pz: 612.7,
  rx: 0.1257,
  ry: -0.3736,
  rz: 0.0193,
);

/// A gaze point right of centre and high. Its readout line is
/// `raw x 0.412   y 0.688`.
const GazeSample posedGaze = GazeSample(
  timestampUs: 1,
  valid: true,
  x: 0.4123,
  y: 0.6876,
);

/// [from] as the Rust plugin delivers it over the method channel.
Map<String, Object?> headEvent({
  HeadSample from = posedHead,
  bool isValid = true,
}) {
  return {
    'ts': from.timestampUs,
    'pv': isValid,
    'rxv': isValid,
    'ryv': isValid,
    'rzv': isValid,
    'px': from.px,
    'py': from.py,
    'pz': from.pz,
    'rx': from.rx,
    'ry': from.ry,
    'rz': from.rz,
  };
}

/// [from] as the Rust plugin delivers it over the method channel.
Map<String, Object?> gazeEvent({GazeSample from = posedGaze}) {
  return {
    'ts': from.timestampUs,
    'valid': from.valid,
    'x': from.x,
    'y': from.y,
  };
}

/// A head sample with every field to hand, for the calibration maths. The
/// defaults are a face square on to the screen at the rest distance.
HeadSample headSample({
  double x = 0,
  double y = 0,
  double z = 600,
  double pitch = 0,
  double yaw = 0,
  double roll = 0,
  int tsUs = 0,
}) {
  return HeadSample(
    timestampUs: tsUs,
    isPositionValid: true,
    isRxValid: true,
    isRyValid: true,
    isRzValid: true,
    px: x,
    py: y,
    pz: z,
    rx: pitch,
    ry: yaw,
    rz: roll,
  );
}
