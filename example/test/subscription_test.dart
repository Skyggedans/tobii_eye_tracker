import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tobii_hub_example/track/subscription.dart';

void main() {
  const debounce = Duration(milliseconds: 250);
  const head = StreamMask(isHeadWanted: true, isGazeWanted: false);
  const gaze = StreamMask(isHeadWanted: false, isGazeWanted: true);
  const both = StreamMask(isHeadWanted: true, isGazeWanted: true);

  /// The controller's timers run on the test binding's fake clock, so the
  /// debounce is advanced with `pump` rather than waited out for real.
  Future<void> settle(WidgetTester tester) =>
      tester.pump(debounce + const Duration(milliseconds: 10));

  /// A controller that records the masks it applies, disposed by the test
  /// even when an expectation throws first — a leaked debounce [Timer] would
  /// otherwise surface in whichever test ran next.
  SubscriptionController recorder(
    List<StreamMask> sent, {
    Future<void> Function(StreamMask mask)? andThen,
  }) {
    final controller = SubscriptionController(
      apply: (mask) async {
        sent.add(mask);
        await andThen?.call(mask);
      },
    );

    addTearDown(controller.dispose);

    return controller;
  }

  group('StreamMask', () {
    test('is idle only while neither layer is wanted', () {
      expect(StreamMask.floor.isIdle, isTrue);
      expect(head.isIdle, isFalse);
      expect(gaze.isIdle, isFalse);
      expect(both.isIdle, isFalse);
    });

    test('compares by value', () {
      expect(const StreamMask(isHeadWanted: true, isGazeWanted: false), head);
      expect(head, isNot(gaze));
    });
  });

  group('SubscriptionController', () {
    testWidgets('sends the wanted mask once the debounce has passed', (
      tester,
    ) async {
      final sent = <StreamMask>[];

      final controller = recorder(sent);

      controller.want(both);

      expect(sent, isEmpty);

      await settle(tester);

      expect(sent, [both]);
    });

    testWidgets('coalesces two changes inside the window into one call', (
      tester,
    ) async {
      final sent = <StreamMask>[];

      final controller = recorder(sent);

      controller.want(head);
      await tester.pump(const Duration(milliseconds: 50));
      controller.want(both);

      await settle(tester);

      expect(sent, [both]);
    });

    testWidgets('ignores a change that ends up back at the applied mask', (
      tester,
    ) async {
      final sent = <StreamMask>[];

      final controller = recorder(sent);

      controller.want(head);
      await settle(tester);
      controller.want(both);
      controller.want(head);
      await settle(tester);

      expect(sent, [head]);
    });

    testWidgets('asks for the floor instead of stopping when both go off', (
      tester,
    ) async {
      final sent = <StreamMask>[];

      final controller = recorder(sent);

      controller.want(both);
      await settle(tester);
      controller.want(StreamMask.floor);
      await settle(tester);

      // A stop would cost a cold device re-open on the way back, so the
      // controller never asks for one: it asks for the idle mask.
      expect(sent, [both, StreamMask.floor]);
      expect(controller.applied, StreamMask.floor);
    });

    testWidgets('applies a change that arrived while a call was in flight', (
      tester,
    ) async {
      final sent = <StreamMask>[];
      final gate = Completer<void>();

      final controller = recorder(
        sent,
        andThen: (_) async {
          if (sent.length == 1) await gate.future;
        },
      );

      controller.want(head);
      await settle(tester);

      expect(sent, [head]);

      controller.want(both);
      await settle(tester);

      // Still waiting on the first call, so nothing new has gone out.
      expect(sent, [head]);

      gate.complete();
      await tester.pump();

      expect(sent, [head, both]);
      expect(controller.applied, both);
    });

    testWidgets('retries the mask after a failed call', (tester) async {
      final sent = <StreamMask>[];
      var isFirst = true;

      final controller = recorder(
        sent,
        andThen: (_) async {
          if (isFirst) {
            isFirst = false;

            throw StateError('daemon went away');
          }
        },
      );

      controller.want(head);
      await settle(tester);

      expect(sent, [head]);
      expect(controller.applied, isNull);

      controller.want(both);
      await settle(tester);

      expect(sent, [head, both]);
      expect(controller.applied, both);
    });

    testWidgets('drops a pending change when disposed', (tester) async {
      final sent = <StreamMask>[];

      final controller = recorder(sent);

      controller.want(both);
      controller.dispose();

      await settle(tester);

      expect(sent, isEmpty);
    });
  });
}
