import 'package:flutter_test/flutter_test.dart';
import 'package:tobii_hub_example/track/health.dart';

void main() {
  Duration at(int ms) => Duration(milliseconds: ms);

  group('StreamHealth', () {
    test('is off until the layer is wanted', () {
      final health = StreamHealth();

      expect(health.stateAt(at(0)), StreamState.off);
    });

    test('waits for the first sample', () {
      final health = StreamHealth()..want(at(0));

      expect(health.stateAt(at(500)), StreamState.waiting);
    });

    test('is live on a valid sample', () {
      final health = StreamHealth()..want(at(0));

      health.sample(at(100), isValid: true);

      expect(health.stateAt(at(130)), StreamState.live);
    });

    test('goes stale when the samples stop', () {
      final health = StreamHealth()..want(at(0));

      health.sample(at(100), isValid: true);

      expect(health.stateAt(at(1099)), StreamState.live);
      expect(health.stateAt(at(1100)), StreamState.stale);
    });

    test('comes back to live on a fresh sample', () {
      final health = StreamHealth()..want(at(0));

      health.sample(at(100), isValid: true);

      expect(health.stateAt(at(5000)), StreamState.stale);

      health.sample(at(5010), isValid: true);

      expect(health.stateAt(at(5020)), StreamState.live);
    });

    test(
      'reads an invalid sample before any valid one as waiting, not lost',
      () {
        final health = StreamHealth()..want(at(0));

        health.sample(at(100), isValid: false);

        expect(health.stateAt(at(130)), StreamState.waiting);
      },
    );

    test('reads an invalid sample after a valid one as lost', () {
      final health = StreamHealth()..want(at(0));

      health.sample(at(100), isValid: true);
      health.sample(at(130), isValid: false);

      expect(health.stateAt(at(160)), StreamState.lost);
    });

    test('calls the stream silent when nothing arrives at all', () {
      final health = StreamHealth()..want(at(0));

      expect(health.stateAt(at(19999)), StreamState.waiting);
      expect(health.stateAt(at(20000)), StreamState.silent);
    });

    test('is never silent once a sample has arrived', () {
      final health = StreamHealth()..want(at(0));

      health.sample(at(100), isValid: false);

      expect(health.stateAt(at(60000)), StreamState.stale);
    });

    test('re-arms the silence timer when the layer is switched back on', () {
      final health = StreamHealth()..want(at(0));

      expect(health.stateAt(at(20000)), StreamState.silent);

      health.unwant();

      expect(health.stateAt(at(21000)), StreamState.off);

      health.want(at(30000));

      expect(health.stateAt(at(31000)), StreamState.waiting);
    });

    test('forgets its samples when switched off', () {
      final health = StreamHealth()..want(at(0));

      health.sample(at(100), isValid: true);
      health.unwant();
      health.want(at(1000));

      expect(health.stateAt(at(1100)), StreamState.waiting);
    });
  });
}
