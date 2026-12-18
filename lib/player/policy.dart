import 'dart:convert';
import 'dart:math' as math;

/// Recently observed first-frame times and failures, scoped to one channel.
class LineHealth {
  final Map<String, _Sample> _samples = {};
  void success(String url, int milliseconds, DateTime now) {
    _samples[url] = _Sample(milliseconds.clamp(1, 60000), 0);
  }

  void stall(String url) {
    final previous = _samples[url];
    if (previous == null) return;
    _samples[url] = _Sample(
      (previous.milliseconds + 2000).clamp(1, 60000),
      previous.retryAfter,
    );
  }

  void failure(String url, DateTime now) {
    final previous = _samples[url];
    _samples[url] = _Sample(
      previous?.milliseconds ?? 4000,
      now.add(const Duration(seconds: 60)).millisecondsSinceEpoch,
    );
  }

  int preferred(List<String> urls, int fallback, DateTime now) {
    if (urls.isEmpty) return 0;
    final start = fallback.clamp(0, urls.length - 1);
    var best = start;
    int score(int i) {
      final sample = _samples[urls[i]];
      if (sample == null) return 4000;
      if (sample.retryAfter > now.millisecondsSinceEpoch) return 1000000;
      return sample.milliseconds;
    }

    for (var i = 0; i < urls.length; i++) {
      if (score(i) < score(best)) best = i;
    }
    return best;
  }

  String encode() => jsonEncode({
    for (final entry in _samples.entries)
      entry.key: [entry.value.milliseconds, entry.value.retryAfter],
  });
  static LineHealth decode(String? raw) {
    final result = LineHealth();
    if (raw == null) return result;
    try {
      final values = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in values.entries.take(20)) {
        final value = entry.value;
        if (value is List &&
            value.length == 2 &&
            value[0] is int &&
            value[1] is int &&
            value[0] > 0 &&
            value[0] <= 60000) {
          result._samples[entry.key] = _Sample(value[0], value[1]);
        }
      }
    } catch (_) {
      /* Ignore invalid local cache. */
    }
    return result;
  }
}

class _Sample {
  const _Sample(this.milliseconds, this.retryAfter);
  final int milliseconds, retryAfter;
}

/// Increase network headroom after stalls and relax it after stable playback.
class AdaptiveBuffer {
  AdaptiveBuffer(num base)
    : base = base.toDouble().clamp(0.5, 12),
      seconds = base.toDouble().clamp(0.5, 12);
  final double base;
  double seconds;
  void stall() => seconds = math.min(12, seconds + 2);
  void stable() => seconds = math.max(base, seconds - 1);
}

int? nextNeighbour(int current, int count, {int direction = 1}) =>
    count < 2 || current < 0 || current >= count
    ? null
    : (current + (direction < 0 ? -1 : 1)) % count;
