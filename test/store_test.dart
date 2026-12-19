import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_show/store.dart';

const m3u = '''#EXTM3U
#EXTINF:-1,失效
#EXTINF:-1 tvg-id="x" group-title="新闻,直播",直播
#EXTVLCOPT:foo
https://example.org/a
#EXTINF:-1,直播
https://example.org/a
#EXTINF:-1,直播
https://example.org/b
#EXTINF:-1,拒绝
file:///tmp/abc
#EXTINF:-1,二台
https://example.org/c''';
const xml = '''<tv><channel id="x"><display-name>新闻</display-name></channel>
<programme channel="x" start="20260101080000 +0800" stop="20260101090000 +0800"><title>新闻 &amp; 体育</title></programme>
<programme channel="x" start="20260231080000 +0800" stop="20260308090000 +0800"><title>无效时间</title></programme></tv>''';

void main() {
  test('M3U ignores malformed rows and merges only distinct lines', () {
    final channels = parseM3u(m3u);
    expect(channels.map((c) => c.name), ['直播', '二台']);
    expect(channels.first.group, '新闻,直播');
    expect(channels.first.urls, [
      'https://example.org/a',
      'https://example.org/b',
    ]);
  });
  test('XMLTV converts offsets and rejects invalid dates', () {
    final guide = parseXmltv(xml);
    final p = guide['新闻']!.single;
    expect(p.title, '新闻 & 体育');
    expect(p.start.toUtc(), DateTime.utc(2026));
    expect(p.end.difference(p.start), const Duration(hours: 1));
  });
  test(
    'cache survives outage, settings migration validates before applying',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      bool online = true;
      TvStore create() {
        final store = TvStore(
          cacheDir: dir,
          client: MockClient(
            (request) async => http.Response.bytes(
              utf8.encode(request.url.path.endsWith('.xml') ? xml : m3u),
              online ? 200 : 503,
            ),
          ),
        );
        addTearDown(store.dispose);
        return store;
      }

      await File('${dir.path}/aptv-default.xml')
          .writeAsString('https://epg.112114.xyz/pp.xml\n<tv><channel>');
      final s = create();
      await s.init();
      await s.reloadEpg();
      final c = s.channels.first;
      expect(s.guide(c).single.title, '新闻 & 体育');
      s.toggleFavorite(c);
      s.watch(c);
      s.watch(c);
      await s.set('theme', 'smartisan');
      final code = s.exportConfig();
      await expectLater(
        s.importConfig(
          base64.encode(utf8.encode('{"settings":{"theme":"evil"}}')),
        ),
        throwsFormatException,
      );
      await expectLater(
        s.addSource('', 'file:///tmp/a', ''),
        throwsFormatException,
      );
      expect(s.source.id, 'default');
      online = false;
      final t = create();
      await t.init();
      expect(t.error, isNotNull);
      await t.set('multiSource', false);
      expect(t.channels.first.urls, ['https://example.org/a']);
      expect(t.favorites.single.name, '直播');
      expect(t.recent.single.name, '直播');
      expect(t.settings['theme'], 'smartisan');
      t.clearFavorites();
      t.clearRecent();
      expect(t.favorites, isEmpty);
      await t.importConfig(code);
      expect(t.favorites.single.name, '直播');
      await t.addSource('测试', 'https://example.org/new', '');
      expect(t.channels.map((c) => c.name), ['直播', '二台']);
      expect(t.error, isNotNull);
      await t.removeSource(t.source);
      expect(t.channels.length, 2);
    },
  );
}
