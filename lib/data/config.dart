import 'dart:convert';

import 'feeds.dart';

const builtin = Source(
  name: 'zyq1120/iptv-playlist',
  url: 'https://raw.githubusercontent.com/zyq1120/iptv-playlist/main/iptv.m3u',
  epg: 'https://epg.112114.xyz/pp.xml',
);
const defaults = <String, dynamic>{
  'multiSource': true,
  'autoSync': true,
  'syncInterval': 6,
  'hwDecode': '硬解',
  'aspect': '16:9',
  'lowLatency': true,
  'buffer': 2,
  'resume': true,
  'prewarmFavs': true,
  'defaultChannel': '',
  'infoPosition': 'bl',
  'sources': [],
  'activeSourceId': 'default',
  'enabledSourceIds': ['default'],
  'autoLine': true,
  'theme': 'apple',
  'beijing': true,
  'dns': '',
  'multicast': false,
  'autoStart': false,
};
const _choices = <String, List<String>>{
  'theme': ['apple', 'smartisan'],
  'hwDecode': ['硬解', '软解'],
  'aspect': ['16:9', '4:3', '全屏拉伸', '原始比例'],
  'infoPosition': ['bl', 'br', 'tl', 'tr'],
};
void checkSetting(String key, dynamic v) {
  final d = defaults[key];
  if (d == null ||
      d is bool && v is! bool ||
      d is String && v is! String ||
      d is num && (v is! num || !v.isFinite) ||
      _choices[key]?.contains(v) == false ||
      key == 'buffer' && (v < 0 || v > 10) ||
      key == 'syncInterval' && (v < 0.5 || v > 168)) {
    throw const FormatException('无效设置');
  }
}

Source readSource(dynamic data) {
  final s = Source(
    id: data['id'],
    name: data['name'],
    url: data['url'],
    epg: data['epg'] ?? '',
  );
  if (!RegExp(r'^[a-zA-Z0-9_-]{1,100}$').hasMatch(s.id) ||
      s.name.trim().isEmpty ||
      !validUrl(s.url) ||
      s.epg.isNotEmpty && !validUrl(s.epg)) {
    throw const FormatException('请输入有效的 HTTP 或 HTTPS 地址');
  }
  return s;
}

class Config {
  Map<String, dynamic> settings = {...defaults};
  List<String> favorites = [];
  List<String> recent = [];
  Map<String, int> pings = {};
  Map<String, dynamic> reminders = {};
  Map<String, dynamic> channelState = {};
  Config();
  String encode() => base64Encode(
    utf8.encode(
      jsonEncode({
        'settings': settings,
        'favorites': favorites,
        'recent': [
          for (final n in recent) {'name': n},
        ],
        'ping': pings,
        'reminders': reminders,
        'channelState': channelState,
      }),
    ),
  );
  factory Config.decode(String code) {
    try {
      final c = Config();
      final obj = jsonDecode(utf8.decode(base64Decode(code.trim()))) as Map;
      final input = obj['settings'] as Map;
      for (final key in defaults.keys) {
        if (!input.containsKey(key)) continue;
        checkSetting(key, input[key]);
        c.settings[key] = input[key];
      }
      final ids = {'default'};
      final entries = <Map<String, String>>[];
      for (final row in c.settings['sources'] as List) {
        final src = readSource(row);
        if (!ids.add(src.id)) throw const FormatException();
        entries.add(src.toJson());
      }
      if (!ids.contains(c.settings['activeSourceId'])) {
        throw const FormatException();
      }
      c.settings['sources'] = entries;
      final enabled = input.containsKey('enabledSourceIds')
          ? List<String>.from(input['enabledSourceIds'] as List)
          : <String>[c.settings['activeSourceId'] as String];
      if (enabled.toSet().length != enabled.length ||
          enabled.any((id) => !ids.contains(id))) {
        throw const FormatException();
      }
      c.settings['enabledSourceIds'] = enabled;
      if (enabled.isNotEmpty &&
          !enabled.contains(c.settings['activeSourceId'])) {
        c.settings['activeSourceId'] = enabled.first;
      } else if (enabled.isEmpty) {
        c.settings['activeSourceId'] = 'default';
      }
      c.favorites = List<String>.from(obj['favorites'] ?? []).toSet().toList();
      c.recent = (obj['recent'] as List? ?? [])
          .map((r) => (r is String ? r : r['name']) as String)
          .toSet()
          .take(20)
          .toList();
      c.pings = Map<String, int>.from(obj['ping'] ?? {});
      c.channelState = Map<String, dynamic>.from(obj['channelState'] ?? {});
      c.reminders = Map<String, String>.from(obj['reminders'] ?? {});
      for (final row in c.reminders.entries) {
        if (DateTime.tryParse(row.value) == null) throw const FormatException();
      }
      return c;
    } catch (_) {
      throw const FormatException('配置码无效，请检查后重试');
    }
  }
}
