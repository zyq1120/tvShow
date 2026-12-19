import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_show/store.dart';

void main() {
  test(
    'enabled subscriptions aggregate, deduplicate and survive partial outage',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('aptv_multi_');
      addTearDown(() => dir.delete(recursive: true));
      bool firstOffline = false;
      final store = TvStore(
        cacheDir: dir,
        client: MockClient((request) async {
          final url = request.url.toString();
          if (url.contains('pp.xml')) return http.Response('<tv></tv>', 200);
          if (url.contains('githubusercontent')) {
            return http.Response.bytes(
              utf8.encode(
                '#EXTM3U\n#EXTINF:-1 group-title="公共",公共台\nhttps://public.example/live\n',
              ),
              200,
            );
          }
          if (url.contains('/one')) {
            if (firstOffline) return http.Response('', 503);
            return http.Response.bytes(
              utf8.encode(
                '#EXTM3U\n#EXTINF:-1 group-title="一",共同台\nhttps://private.example/a\n#EXTINF:-1,独有一\nhttps://private.example/one\n',
              ),
              200,
            );
          }
          return http.Response.bytes(
            utf8.encode(
              '#EXTM3U\n#EXTINF:-1 group-title="二",共同台\nhttps://private.example/a\n#EXTINF:-1,共同台\nhttps://private.example/b\n#EXTINF:-1,独有二\nhttps://private.example/two\n',
            ),
            200,
          );
        }),
      );
      addTearDown(store.dispose);
      await store.init();
      await store.addSource('一', 'https://feed.example/one', '');
      await store.addSource('二', 'https://feed.example/two', '');
      expect(store.enabledSources.length, 3);
      expect(
        store.channels.map((c) => c.name),
        containsAll(['公共台', '共同台', '独有一', '独有二']),
      );
      final common = store.channels.singleWhere((c) => c.name == '共同台');
      expect(common.urls, [
        'https://private.example/a',
        'https://private.example/b',
      ]);
      expect(store.canPreview(common), isFalse);
      expect(
        store.canPreview(store.channels.singleWhere((c) => c.name == '公共台')),
        isTrue,
      );
      firstOffline = true;
      await store.sync();
      expect(store.channels.map((c) => c.name), containsAll(['独有一', '独有二']));
      expect(store.error, isNotNull);
      final one = store.sources.singleWhere((s) => s.name == '一');
      await store.setSourceEnabled(one, false);
      expect(store.channels.map((c) => c.name), isNot(contains('独有一')));
      expect(store.channels.map((c) => c.name), contains('独有二'));
      final code = store.exportConfig();
      final other = TvStore(
        cacheDir: dir,
        client: MockClient((_) async => http.Response('', 503)),
      );
      addTearDown(other.dispose);
      await other.importConfig(code);
      expect(other.enabledSources.map((s) => s.name), isNot(contains('一')));
      expect(other.enabledSources.map((s) => s.name), contains('二'));
    },
  );
  test(
    'legacy configuration keeps only previously active source enabled',
    () async {
      final store = TvStore(
        client: MockClient((_) async => http.Response('', 503)),
      );
      addTearDown(store.dispose);
      final code = base64Encode(
        utf8.encode(
          jsonEncode({
            'settings': {
              'sources': [
                {
                  'id': 'old',
                  'name': '旧源',
                  'url': 'https://example.org/m3u',
                  'epg': '',
                },
              ],
              'activeSourceId': 'old',
            },
          }),
        ),
      );
      await store.importConfig(code);
      expect(store.enabledSources.map((s) => s.id), ['old']);
    },
  );
  test('aggregated channel resolves programme IDs from all subscriptions', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('aptv_epg_');
    addTearDown(() => dir.delete(recursive: true));
    final store = TvStore(
      cacheDir: dir,
      client: MockClient((request) async {
        final path = request.url.path;
        if (request.url.host.contains('githubusercontent')) {
          return http.Response('', 503);
        }
        if (request.url.host.contains('112114')) return http.Response('', 503);
        if (path.endsWith('.xml')) {
          final id = path.contains('one') ? 'alpha' : 'beta';
          final hour = id == 'alpha' ? '08' : '09';
          return http.Response.bytes(
            utf8.encode(
              '<tv><programme channel="$id" start="20260101${hour}0000 +0800" stop="20260101${hour}3000 +0800"><title>$id</title></programme></tv>',
            ),
            200,
          );
        }
        final id = path.contains('one') ? 'alpha' : 'beta';
        return http.Response.bytes(
          utf8.encode(
            '#EXTM3U\n#EXTINF:-1 tvg-id="$id",共同台\nhttps://example.org/$id\n',
          ),
          200,
        );
      }),
    );
    addTearDown(store.dispose);
    await store.init();
    await store.addSource(
      '一',
      'https://feed.example/one.m3u',
      'https://feed.example/one.xml',
    );
    await store.addSource(
      '二',
      'https://feed.example/two.m3u',
      'https://feed.example/two.xml',
    );
    await store.reloadEpg();
    expect(store.guide(store.channels.single).map((p) => p.title), [
      'alpha',
      'beta',
    ]);
  });
  test(
    'retains playlist and programme data in memory when cache is unavailable',
    () async {
      var online = true;
      final store = TvStore(
        client: MockClient((request) async {
          if (!online) return http.Response('', 503);
          if (request.url.path.endsWith('.xml')) {
            return http.Response(
              '<tv><programme channel="abc" start="20260101080000 +0800" stop="20260101090000 +0800"><title>Morning</title></programme></tv>',
              200,
            );
          }
          return http.Response(
            '#EXTM3U\n#EXTINF:-1 tvg-id="abc",Channel\nhttps://example.org/live\n',
            200,
          );
        }),
      );
      addTearDown(store.dispose);
      await store.setSourceEnabled(store.sources.first, false);
      await store.addSource(
        'test',
        'https://example.org/list.m3u',
        'https://example.org/guide.xml',
      );
      await store.reloadEpg();
      expect(store.guide(store.channels.single).single.title, 'Morning');
      online = false;
      await store.sync();
      await store.reloadEpg();
      expect(store.channels.single.name, 'Channel');
      expect(store.guide(store.channels.single).single.title, 'Morning');
      expect(store.error, isNotNull);
      expect(store.epgError, isNotNull);
    },
  );
  test('limits concurrent subscription downloads', () async {
    var active = 0;
    var peak = 0;
    final store = TvStore(
      client: MockClient((request) async {
        if (request.url.path.endsWith('.xml')) return http.Response('', 503);
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 15));
        active--;
        return http.Response(
          '#EXTM3U\n#EXTINF:-1,Channel\nhttps://example.org/live\n',
          200,
        );
      }),
    );
    addTearDown(store.dispose);
    for (var i = 0; i < 6; i++) {
      await store.addSource('Source $i', 'https://example.org/source$i', '');
    }
    expect(store.enabledSources.length, 7);
    expect(peak, lessThanOrEqualTo(3));
  });
}
