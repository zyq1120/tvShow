import 'package:flutter_test/flutter_test.dart';
import 'package:tv_show/data/feeds.dart';
import 'package:tv_show/player/video_resolution.dart';

void main() {
  test('formats actual decoder dimensions without rounding up', () {
    expect(formatVideoResolution(null, null), isNull);
    expect(formatVideoResolution(0, 720), isNull);
    expect(formatVideoResolution(1280, 720), '1280×720 · 720p');
    expect(formatVideoResolution(1920, 1080), '1920×1080 · 1080p');
    expect(formatVideoResolution(2560, 1440), '2560×1440 · 2K');
    expect(formatVideoResolution(3840, 2160), '3840×2160 · 4K');
    expect(formatVideoResolution(720, 576), '720×576 · 576p');
    expect(formatVideoResolution(1080, 1920), '1080×1920 · 1080p');
  });
  test('playlist keeps distinct logo candidates for the same channel', () {
    final channels = parseM3u('''#EXTM3U
#EXTINF:-1 tvg-logo="https://example.org/a.png",Test
https://example.org/a
#EXTINF:-1 tvg-logo="https://example.org/b.png",Test
https://example.org/b
#EXTINF:-1 tvg-logo="https://example.org/a.png",Test
https://example.org/c
''');
    expect(channels.single.logoCandidates, [
      'https://example.org/a.png',
      'https://example.org/b.png',
    ]);
  });
}
