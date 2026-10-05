import 'dart:async';

import 'package:flutter/services.dart';

/// A single gaze sample. [x] and [y] are normalized screen coordinates in the
/// range 0..1 (origin top-left). When [valid] is false the tracker could not
/// resolve a gaze point for this sample and [x]/[y] should be ignored.
class GazeSample {
  const GazeSample({
    required this.timestampUs,
    required this.valid,
    required this.x,
    required this.y,
  });

  final int timestampUs;
  final bool valid;
  final double x;
  final double y;

  @override
  String toString() =>
      'GazeSample(ts: $timestampUs, valid: $valid, x: ${x.toStringAsFixed(3)}, y: ${y.toStringAsFixed(3)})';
}

/// A single head-pose sample: the Stream Engine's head pose, absolute, in the
/// display frame (origin at the centre of the screen, x to the right and y up
/// as the user sees it, z out of the screen towards the user).
///
/// Position is in millimetres: a point on the camera's line of sight to the
/// middle between the eyes, so turning the head moves it too. Rotation is in
/// radians, Euler angles applied y, x, z (R = Ry·Rx·Rz): rx = pitch (+ chin
/// up), ry = yaw (+ turning left), rz = roll (+ tilting towards the left
/// shoulder), all zero when facing the screen square on. There is no rest
/// pose to recenter: centre the pose in the app if it needs one.
///
/// The daemon sends one sample per tracker image (~33 Hz), whether it found a
/// face or not. A value that is not valid holds no measurement; tobiid
/// repeats the last valid one.
class HeadSample {
  const HeadSample({
    required this.timestampUs,
    required this.isPositionValid,
    required this.isRxValid,
    required this.isRyValid,
    required this.isRzValid,
    required this.px,
    required this.py,
    required this.pz,
    required this.rx,
    required this.ry,
    required this.rz,
  });

  final int timestampUs;
  final bool isPositionValid;
  final bool isRxValid;
  final bool isRyValid;
  final bool isRzValid;
  final double px;
  final double py;
  final double pz;
  final double rx;
  final double ry;
  final double rz;

  /// Whether the position and all three angles are valid.
  bool get isValid => isPositionValid && isRxValid && isRyValid && isRzValid;

  @override
  String toString() => 'HeadSample(ts: $timestampUs, valid: $isValid, '
      'pos: [${px.toStringAsFixed(1)}, ${py.toStringAsFixed(1)}, ${pz.toStringAsFixed(1)}] mm, '
      'rot: [${rx.toStringAsFixed(3)}, ${ry.toStringAsFixed(3)}, ${rz.toStringAsFixed(3)}] rad)';
}

/// Whether a user is present in front of the tracker.
class PresenceSample {
  const PresenceSample({required this.timestampUs, required this.status});

  final int timestampUs;

  /// Raw status from the daemon: 1 = away, 2 = present.
  final int status;

  bool get present => status == 2;

  @override
  String toString() => 'PresenceSample(ts: $timestampUs, present: $present)';
}

/// Connection / subscription status updates emitted by the Rust side.
class TobiiStatus {
  const TobiiStatus({required this.state, required this.message});

  /// One of: `subscribed`, `busy`, `closed`, `error`.
  final String state;
  final String message;

  bool get isConnected => state == 'subscribed';

  @override
  String toString() =>
      'TobiiStatus($state${message.isEmpty ? '' : ': $message'})';
}

/// Dart-side entry point for the `tobii_hub` flutter-rs plugin.
///
/// Subscribe to one or more streams, then listen to [gaze], [head],
/// [presence] and [status].
///
/// ```dart
/// final tobii = TobiiHub.instance;
/// await tobii.subscribe(gaze: true);
/// tobii.gaze.listen((g) => print(g));
/// ```
///
/// Note: the daemon serves head-pose and gaze in *mutually exclusive* modes, so
/// you cannot subscribe to `head` and `gaze`/`presence` at the same time. If a
/// requested mode conflicts with one already running, [status] emits a
/// `busy` event.
class TobiiHub {
  TobiiHub._() {
    _channel.setMethodCallHandler(_onCall);
  }

  static final TobiiHub instance = TobiiHub._();

  static const MethodChannel _channel = MethodChannel('tobii_hub');

  final StreamController<GazeSample> _gaze =
      StreamController<GazeSample>.broadcast();
  final StreamController<HeadSample> _head =
      StreamController<HeadSample>.broadcast();
  final StreamController<PresenceSample> _presence =
      StreamController<PresenceSample>.broadcast();
  final StreamController<TobiiStatus> _status =
      StreamController<TobiiStatus>.broadcast();

  /// Normalized gaze position (0..1), origin top-left.
  Stream<GazeSample> get gaze => _gaze.stream;

  /// Head pose (mm + radians, display frame), valid or not; see [HeadSample].
  Stream<HeadSample> get head => _head.stream;

  /// User presence in front of the tracker.
  Stream<PresenceSample> get presence => _presence.stream;

  /// Connection / subscription status updates.
  Stream<TobiiStatus> get status => _status.stream;

  /// Start streaming the requested signals from the daemon. Calling this again
  /// replaces the previous subscription.
  Future<void> subscribe({
    bool head = false,
    bool gaze = false,
    bool presence = false,
  }) async {
    await _channel.invokeMethod<void>('subscribe', <String, bool>{
      'head': head,
      'gaze': gaze,
      'presence': presence,
    });
  }

  /// Stop streaming and disconnect from the daemon.
  Future<void> unsubscribe() => _channel.invokeMethod<void>('unsubscribe');

  Future<dynamic> _onCall(MethodCall call) async {
    final args = (call.arguments as Map?)?.cast<Object?, Object?>() ??
        const <Object?, Object?>{};
    double d(Object? v) => (v as num?)?.toDouble() ?? 0.0;
    int i(Object? v) => (v as num?)?.toInt() ?? 0;
    bool b(Object? v) => v == true;

    switch (call.method) {
      case 'gaze':
        _gaze.add(GazeSample(
          timestampUs: i(args['ts']),
          valid: b(args['valid']),
          x: d(args['x']),
          y: d(args['y']),
        ));
        break;
      case 'head':
        _head.add(HeadSample(
          timestampUs: i(args['ts']),
          isPositionValid: b(args['pv']),
          isRxValid: b(args['rxv']),
          isRyValid: b(args['ryv']),
          isRzValid: b(args['rzv']),
          px: d(args['px']),
          py: d(args['py']),
          pz: d(args['pz']),
          rx: d(args['rx']),
          ry: d(args['ry']),
          rz: d(args['rz']),
        ));
        break;
      case 'presence':
        _presence.add(PresenceSample(
          timestampUs: i(args['ts']),
          status: i(args['status']),
        ));
        break;
      case 'status':
        _status.add(TobiiStatus(
          state: (args['state'] as String?) ?? 'unknown',
          message: (args['message'] as String?) ?? '',
        ));
        break;
    }
    return null;
  }
}
