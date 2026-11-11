import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tobii_eye_tracker/tobii_eye_tracker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Delivers [method] to the Dart side as the Rust plugin does.
  Future<void> fromRust(String method, Map<String, Object?> args) async {
    final data = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, args),
    );

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('tobii_eye_tracker', data, (_) {});
  }

  Map<String, Object?> headEvent({bool isRyValid = true}) => {
        'ts': 9613320391,
        'pv': true,
        'rxv': true,
        'ryv': isRyValid,
        'rzv': true,
        'px': -12.5,
        'py': 48.25,
        'pz': 612.75,
        'rx': 0.125,
        'ry': -0.375,
        'rz': 0.0625,
      };

  test('a head event becomes a HeadSample with each validity', () async {
    final next = TobiiEyeTracker.instance.head.first;

    await fromRust('head', headEvent(isRyValid: false));

    final h = await next;

    expect(h.timestampUs, 9613320391);
    expect(
      [h.isPositionValid, h.isRxValid, h.isRyValid, h.isRzValid],
      [true, true, false, true],
    );
    expect(h.isValid, isFalse);
    expect([h.px, h.py, h.pz], [-12.5, 48.25, 612.75]);
    expect([h.rx, h.ry, h.rz], [0.125, -0.375, 0.0625]);
  });

  test('a head pose valid throughout is valid', () async {
    final next = TobiiEyeTracker.instance.head.first;

    await fromRust('head', headEvent());

    expect((await next).isValid, isTrue);
  });

  test('a refused subscription reaches the status stream', () async {
    final next = TobiiEyeTracker.instance.status.first;

    await fromRust('status', {'state': 'refused', 'message': 'old tobiid'});

    final s = await next;

    expect(s.state, 'refused');
    expect(s.isConnected, isFalse);
  });
}
