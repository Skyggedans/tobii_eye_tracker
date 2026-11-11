import 'package:flutter_test/flutter_test.dart';
import 'package:tobii_eye_tracker/tobii_eye_tracker.dart';
import 'package:tobii_hub_example/track/health.dart';
import 'package:tobii_hub_example/ui/readout.dart';

import 'samples.dart';

void main() {
  String gazeAt(
    StreamState state, {
    GazeSample? sample = posedGaze,
    GazeCalibration calibration = GazeCalibration.ready,
  }) {
    return gazeLine(state, sample, calibration: calibration);
  }

  group('headLine', () {
    test('states the pose in millimetres and degrees', () {
      expect(
        headLine(StreamState.live, posedHead),
        'tx -12mm   ty 48mm   tz 613mm   '
        'pitch 7.2°   yaw -21.4°   roll 1.1°',
      );
    });

    test('says off, waiting, lost and no data', () {
      expect(headLine(StreamState.off, null), 'off');
      expect(headLine(StreamState.waiting, null), 'waiting for a face…');
      expect(headLine(StreamState.lost, posedHead), 'lost');
      expect(headLine(StreamState.stale, posedHead), 'no data');
    });

    test('names the likely cause when the stream is silent', () {
      expect(headLine(StreamState.silent, null), contains('pose models'));
    });

    test('waits rather than printing a pose it does not have', () {
      expect(headLine(StreamState.live, null), 'waiting for a face…');
    });
  });

  group('gazeLine', () {
    test('states the raw point and that it is calibrated', () {
      expect(gazeAt(StreamState.live), 'raw x 0.412   y 0.688   calibrated');
    });

    test('says what to do while the envelope is still training', () {
      expect(
        gazeAt(StreamState.live, calibration: .training),
        'raw x 0.412   y 0.688   training — look into each corner',
      );
    });

    test('drops the calibration note when calibration is off', () {
      expect(
        gazeAt(StreamState.live, calibration: .off),
        'raw x 0.412   y 0.688',
      );
    });

    test('says off, waiting, lost and no data', () {
      expect(gazeAt(StreamState.off, sample: null), 'off');
      expect(
        gazeAt(StreamState.waiting, sample: null),
        'waiting for a gaze point…',
      );
      expect(gazeAt(StreamState.lost), 'lost');
      expect(gazeAt(StreamState.stale), 'no data');
    });

    test('reports a silent gaze stream', () {
      expect(gazeAt(StreamState.silent, sample: null), contains('no gaze'));
    });
  });
}
