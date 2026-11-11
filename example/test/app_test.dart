import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tobii_hub_example/main.dart';
import 'package:tobii_hub_example/stage/gaze_layer.dart';
import 'package:tobii_hub_example/stage/head_layer.dart';
import 'package:tobii_hub_example/ui/controls.dart';

import 'samples.dart';

void main() {
  const channel = MethodChannel('tobii_eye_tracker');

  late List<MethodCall> calls;

  setUp(() {
    calls = [];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);

          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  /// Delivers an event to Dart exactly as the Rust plugin does.
  Future<void> fromRust(String method, Map<String, Object?> args) async {
    final data = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, args),
    );

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(channel.name, data, (_) {});
  }

  /// The subscription is debounced, so a change needs a frame past the window.
  Future<void> settle(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 300));

  /// The chip carrying [label] — the readouts use the same words, so the text
  /// alone would not be unique.
  Finder chip(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(ToggleChip));

  List<Object?> painters(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((paint) => paint.painter)
      .toList();

  Map<Object?, Object?> lastSubscribe() =>
      calls.lastWhere((call) => call.method == 'subscribe').arguments
          as Map<Object?, Object?>;

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(const TobiiHubApp());
    await settle(tester);
  }

  group('subscription', () {
    testWidgets('asks for both streams and presence at startup', (
      tester,
    ) async {
      await start(tester);

      expect(calls.map((call) => call.method), ['subscribe']);
      expect(lastSubscribe(), {'head': true, 'gaze': true, 'presence': true});
    });

    testWidgets('drops the head stream when its layer goes off', (
      tester,
    ) async {
      await start(tester);

      await tester.tap(chip('HEAD'));
      await settle(tester);

      expect(lastSubscribe(), {'head': false, 'gaze': true, 'presence': true});
    });

    testWidgets('asks for presence alone with both layers off, never a stop', (
      tester,
    ) async {
      await start(tester);

      await tester.tap(chip('HEAD'));
      await tester.tap(chip('GAZE'));
      await settle(tester);

      expect(lastSubscribe(), {'head': false, 'gaze': false, 'presence': true});
      expect(calls.map((call) => call.method), isNot(contains('unsubscribe')));
    });

    testWidgets('coalesces two toggles into one re-subscribe', (tester) async {
      await start(tester);

      await tester.tap(chip('HEAD'));
      await tester.tap(chip('GAZE'));
      await settle(tester);

      expect(calls.where((call) => call.method == 'subscribe'), hasLength(2));
    });
  });

  group('the stage', () {
    testWidgets('draws the head and the gaze at the same time', (tester) async {
      await start(tester);

      await fromRust('head', headEvent());
      await fromRust('gaze', gazeEvent());

      await tester.pump(const Duration(milliseconds: 32));

      expect(painters(tester).whereType<HeadLayer>(), hasLength(1));
      expect(painters(tester).whereType<GazeLayer>(), hasLength(1));
    });

    testWidgets('takes the head layer away with its toggle', (tester) async {
      await start(tester);

      await tester.tap(chip('HEAD'));
      await settle(tester);

      expect(painters(tester).whereType<HeadLayer>(), isEmpty);
      expect(painters(tester).whereType<GazeLayer>(), hasLength(1));
    });

    testWidgets('hands the wireframe style to the head layer', (tester) async {
      await start(tester);

      await tester.tap(find.text('WIREFRAME'));
      await tester.pump();

      final head = painters(tester).whereType<HeadLayer>().single;

      expect(head.style, HeadStyle.wireframe);
    });
  });

  group('the readouts', () {
    testWidgets('show the pose and the gaze point together', (tester) async {
      await start(tester);

      await fromRust('head', headEvent());
      await fromRust('gaze', gazeEvent());

      await tester.pump(const Duration(milliseconds: 32));

      expect(find.textContaining('pitch 7.2°'), findsOne);
      expect(find.textContaining('raw x 0.412'), findsOne);
    });

    testWidgets('read off while a layer is switched off', (tester) async {
      await start(tester);

      await tester.tap(chip('GAZE'));
      await settle(tester);

      expect(find.text('off'), findsOne);
    });

    testWidgets('surface what the daemon said', (tester) async {
      await start(tester);

      await fromRust('status', {
        'state': 'error',
        'message': 'connect failed: no such file',
      });

      await tester.pump(const Duration(milliseconds: 32));

      expect(find.text('ERROR'), findsOne);
      expect(find.textContaining('connect failed'), findsOne);
    });
  });

  group('presence', () {
    testWidgets('shows who is there', (tester) async {
      await start(tester);

      await fromRust('presence', {'ts': 1, 'status': 2});
      await tester.pump(const Duration(milliseconds: 32));

      expect(find.text('PRESENT'), findsOne);

      await fromRust('presence', {'ts': 2, 'status': 1});
      await tester.pump(const Duration(milliseconds: 32));

      expect(find.text('AWAY'), findsOne);
    });

    testWidgets('keeps its value across a toggle-driven re-subscribe', (
      tester,
    ) async {
      await start(tester);

      await fromRust('presence', {'ts': 1, 'status': 2});
      await tester.pump(const Duration(milliseconds: 32));

      await tester.tap(chip('HEAD'));
      await settle(tester);

      // The daemon replays presence only when the bit is newly added, so a
      // re-subscribe brings no fresh value: the page has to remember it.
      expect(find.text('PRESENT'), findsOne);
    });
  });
}
