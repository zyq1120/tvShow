import 'package:flutter_test/flutter_test.dart';
import 'package:tv_show/player/routing.dart';

void main() {
  test('saved line starts first, remaining fastest reachable first with no repeats', () {
    final routes = LineOrder(4, 2, true);
    expect(routes.next(), 2);
    routes.latencies.addAll({0: 120, 1: 40, 3: null});
    expect(routes.next(), 1);
    expect(routes.next(), 0);
    expect(routes.next(), 3);
    expect(routes.next(), isNull);
  });
  test('disabled automatic selection leaves further retries to viewer', () {
    final routes = LineOrder(3, 4, false);
    expect(routes.next(), 0);
    expect(routes.next(), isNull);
    expect(LineOrder(0, 0, true).next(), isNull);
  });
  test('wrap channels in either direction and tolerate empty source', () {
    expect(stepIndex(0, -1, 12), 11);
    expect(stepIndex(11, 1, 12), 0);
    expect(stepIndex(0, 1, 0), isNull);
  });
}
