/// A line can be tried at most once until the viewer explicitly retries.
class LineOrder {
  LineOrder(int count, int preferred, bool automatic) {
    if (count == 0) return;
    _pending.add(preferred >= 0 && preferred < count ? preferred : 0);
    if (automatic) {
      _pending.addAll(List.generate(count, (i) => i));
    }
  }
  final _pending = <int>{};
  final latencies = <int, int?>{};
  int? next() {
    if (_pending.isEmpty) return null;
    int score(int i) =>
        latencies[i] ?? (latencies.containsKey(i) ? 1 << 31 : 1 << 30);
    final pick = _pending.reduce((a, b) => score(a) <= score(b) ? a : b);
    _pending.remove(pick);
    return pick;
  }
}

int? stepIndex(int current, int step, int count) =>
    count == 0 ? null : (current + step) % count;
