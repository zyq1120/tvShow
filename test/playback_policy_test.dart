import 'package:flutter_test/flutter_test.dart';
import 'package:tv_show/player/policy.dart';

void main() {
  test('failing line is avoided until cooldown and recovers after success', () {
    final now = DateTime.utc(2026, 1, 1);
    final scores = LineHealth();
    scores.success('a', 1200, now);
    scores.success('b', 1800, now);
    expect(scores.preferred(['a', 'b'], 1, now), 0);
    scores.stall('a');
    expect(scores.preferred(['a', 'b'], 0, now), 1);
    scores.failure('a', now);
    expect(scores.preferred(['a', 'b'], 0, now), 1);
    scores.success('a', 400, now.add(const Duration(minutes: 2)));
    expect(
      scores.preferred(['a', 'b'], 1, now.add(const Duration(minutes: 2))),
      0,
    );
    expect(
      LineHealth.decode(scores.encode())
          .preferred(['a', 'b'], 1, now.add(const Duration(minutes: 2))),
      0,
    );
  });
  test(
    'adaptive buffer grows after stalls, recovers gradually and stays bounded',
    () {
      final buffer = AdaptiveBuffer(2);
      expect(buffer.seconds, 2);
      for (var i = 0; i < 10; i++) {
        buffer.stall();
      }
      expect(buffer.seconds, 12);
      for (var i = 0; i < 10; i++) {
        buffer.stable();
      }
      expect(buffer.seconds, 2);
    },
  );
  test('neighbour selection skips absent channels and wraps', () {
    expect(nextNeighbour(0, 3), 1);
    expect(nextNeighbour(2, 3), 0);
    expect(nextNeighbour(0, 3, direction: -1), 2);
    expect(nextNeighbour(0, 1), isNull);
    expect(nextNeighbour(-1, 3), isNull);
  });
}
