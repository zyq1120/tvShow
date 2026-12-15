import 'dart:typed_data' show BytesBuilder;
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/config.dart';
import 'data/feeds.dart';
export 'data/feeds.dart' hide validUrl;

class TvStore extends ChangeNotifier {
  TvStore({Directory? cacheDir, http.Client? client})
    : _dir = cacheDir,
      _client = client ?? http.Client();
  Directory? _dir;
  final http.Client _client;
  SharedPreferences? _prefs;
  Config _config = Config();
  Map<String, dynamic> get settings => _config.settings;
  List<Source> get sources => [
    builtin,
    ...(settings['sources'] as List).map(readSource),
  ];
  Source get source =>
      sources.firstWhere((s) => s.id == settings['activeSourceId']);
  List<Channel> channels = [];
  List<Channel> _original = [];
  Map<String, Channel> _index = {};
  List<Channel> _resolve(List<String> names) =>
      names.map((n) => _index[n]).whereType<Channel>().toList();
  List<Channel> get favorites => _resolve(_config.favorites);
  List<Channel> get recent => _resolve(_config.recent);
  Map<String, int> get pings => _config.pings;
  Map<String, List<Program>> _guide = {};
  bool loading = false;
  String? error, epgError;
  int? latency;
  double? speedProgress;
  int frameRevision = 0;
  void Function(Channel, Program)? onReminder;
  Timer? _ticker, _auto;
  bool _closed = false;
  int _load = 0, _epgLoad = 0, _speed = 0;
  void _notify() {
    if (!_closed) notifyListeners();
  }

  Future<void> _save() async {
    _notify();
    await _prefs?.setString('aptv.config', exportConfig());
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final code = _prefs?.getString('aptv.config');
    if (code != null) {
      try {
        _config = Config.decode(code);
      } on FormatException {
        debugPrint('无法恢复本地配置');
      }
    }
    try {
      _dir ??= await getApplicationCacheDirectory();
    } catch (_) {
      debugPrint('无法使用磁盘缓存');
    }
    if (_closed) return;
    _ticker = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _checkReminders(),
    );
    _schedule();
    await sync();
  }

  void _schedule() {
    _auto?.cancel();
    if (!_closed && settings['autoSync'] == true) {
      _auto = Timer.periodic(
        Duration(minutes: (settings['syncInterval'] * 60).round()),
        (_) => sync(),
      );
    }
  }

  Future<void> set(String key, dynamic value) async {
    if (key == 'sources' || key == 'activeSourceId') {
      throw const FormatException('请使用订阅管理');
    }
    checkSetting(key, value);
    settings[key] = value;
    if (key == 'syncInterval' || key == 'autoSync') _schedule();
    await _save();
    if (key == 'multiSource' || key == 'multicast') await sync();
  }

  String exportConfig() => _config.encode();
  Future<void> importConfig(String code) async {
    _config = Config.decode(code);
    _schedule();
    await _switch();
  }

  Future<void> addSource(String name, String url, String epg) async {
    final src = readSource({
      'name': name.trim().isEmpty ? '自定义源 ${sources.length}' : name.trim(),
      'url': url.trim(),
      'epg': epg.trim(),
      'id': 'src_${DateTime.now().microsecondsSinceEpoch}',
    });
    settings['sources'] = [...settings['sources'], src.toJson()];
    await selectSource(src);
  }

  Future<void> selectSource(Source s) async {
    if (!sources.any((e) => e.id == s.id)) {
      throw const FormatException('订阅源不存在');
    }
    settings['activeSourceId'] = s.id;
    pings.clear();
    await _switch();
  }

  Future<void> removeSource(Source s) async {
    if (s.id == builtin.id) return;
    final active = s.id == source.id;
    settings['sources'] = [
      for (final item in sources.skip(1))
        if (item.id != s.id) item.toJson(),
    ];
    if (active) {
      await selectSource(builtin);
    } else {
      await _save();
    }
    if (_dir != null && RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(s.id)) {
      for (final ext in ['m3u', 'xml']) {
        try {
          await _file(s, ext).delete();
        } on FileSystemException {
          continue;
        }
      }
    }
  }

  Future<void> _switch() async {
    _load++;
    _epgLoad++;
    _speed++;
    speedProgress = null;
    _install([]);
    _guide = {};
    latency = null;
    error = null;
    epgError = null;
    await _save();
    await sync();
  }

  void _install(List<Channel> list) {
    _original = list;
    _index = {for (final c in list) c.name: c};
    _sort();
  }

  void _sort() {
    channels = [..._original];
    if (pings.isNotEmpty) {
      final rank = {
        for (var i = 0; i < _original.length; i++) _original[i].name: i,
      };
      channels.sort((a, b) {
        final diff = (pings[a.name] ?? 999999) - (pings[b.name] ?? 999999);
        return diff != 0 ? diff : rank[a.name]! - rank[b.name]!;
      });
    }
  }

  File _file(Source s, String ext) => File('${_dir!.path}/aptv-${s.id}.$ext');
  Future<String?> _read(Source src, String ext, String url) async {
    if (_dir == null) return null;
    try {
      final raw = await _file(src, ext).readAsString();
      if (raw.startsWith('$url\n')) return raw.substring(url.length + 1);
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
    return null;
  }

  Future<void> _write(Source src, String ext, String url, String text) async {
    if (_dir == null) return;
    final file = _file(src, ext);
    try {
      final temp = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}',
      );
      await temp.writeAsString('$url\n$text');
      await temp.rename(file.path);
    } on FileSystemException {
      debugPrint('缓存写入失败');
    }
  }

  Future<String> _fetch(String url, int limit) async {
    final response = await _client
        .send(http.Request('GET', Uri.parse(url)))
        .timeout(const Duration(seconds: 12));
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 15),
    )) {
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      if (bytes.length + chunk.length > limit) {
        throw const FormatException('订阅文件过大');
      }
      bytes.add(chunk);
    }
    final raw = bytes.takeBytes();
    return utf8.decode(
      raw.length > 1 && raw[0] == 31 && raw[1] == 139 ? gzip.decode(raw) : raw,
    );
  }

  List<Channel> _parse(String input) => parseM3u(
    input,
    multiSource: settings['multiSource'],
    multicast: settings['multicast'],
  );
  Future<void> sync() async {
    final version = ++_load;
    final src = source;
    loading = true;
    error = null;
    _notify();
    if (_dir != null) {
      final cache = await _read(src, 'm3u', src.url);
      if (version != _load) return;
      if (cache != null) {
        final parsed = _parse(cache);
        _install(parsed);
        _notify();
      }
    }
    unawaited(reloadEpg());
    final timer = Stopwatch()..start();
    try {
      final raw = await _fetch(src.url, 16 << 20);
      if (version != _load) return;
      final list = _parse(raw);
      if (list.isEmpty) throw const FormatException('未解析到有效频道');
      latency = timer.elapsedMilliseconds;
      _install(list);
      await _write(src, 'm3u', src.url, raw);
    } catch (e) {
      if (version == _load) {
        error =
            '${channels.isEmpty ? "订阅加载失败" : "更新失败，保留已有频道"} · ${e is FormatException ? e.message : "请检查地址或网络"}';
      }
    } finally {
      if (version == _load) {
        loading = false;
        _notify();
      }
    }
  }

  Future<void> reloadEpg() async {
    final version = ++_epgLoad;
    final src = source;
    final url = src.epg.isEmpty ? builtin.epg : src.epg;
    epgError = null;
    try {
      if (_guide.isEmpty) {
        final raw = await _read(src, 'xml', url);
        if (raw != null) {
          try {
            final cached = await compute(parseXmltv, raw);
            if (version != _epgLoad) return;
            _guide = cached;
            _notify();
          } catch (_) {
            // A truncated cache must not prevent downloading a new guide.
          }
        }
      }
      if (version != _epgLoad) return;
      final raw = await _fetch(url, 48 << 20);
      if (version != _epgLoad) return;
      final index = await compute(parseXmltv, raw);
      if (version != _epgLoad) return;
      if (index.isEmpty) throw const FormatException();
      _guide = index;
      await _write(src, 'xml', url, raw);
    } catch (_) {
      if (version == _epgLoad) epgError = '节目单更新失败，请检查 XMLTV 地址或网络';
    }
    if (version == _epgLoad) _notify();
  }

  List<Program> guide(Channel c) {
    final key = guideKey(c.name);
    final simple = RegExp(r'^CCTV\d{1,2}\+?').firstMatch(key)?[0];
    return _guide[guideKey(c.tvgId)] ??
        _guide[key] ??
        _guide[simple] ??
        const [];
  }

  Program? current(Channel c) {
    final now = DateTime.now();
    return guide(c)
        .where((p) => !now.isBefore(p.start) && now.isBefore(p.end))
        .firstOrNull;
  }

  bool isFavorite(Channel c) => _config.favorites.contains(c.name);
  void toggleFavorite(Channel c) {
    if (!_config.favorites.remove(c.name)) _config.favorites.add(c.name);
    unawaited(_save());
  }

  void clearFavorites() {
    _config.favorites.clear();
    unawaited(_save());
  }

  void clearRecent() {
    _config.recent.clear();
    unawaited(_save());
  }

  void watch(Channel c) {
    if (settings['resume'] != true) return;
    _config.recent = [
      c.name,
      ..._config.recent.where((n) => n != c.name),
    ].take(20).toList();
    unawaited(_save());
  }

  String _key(Channel c, Program p) =>
      '${source.id}:${c.name}:${p.start.millisecondsSinceEpoch}';
  bool reminded(Channel c, Program p) =>
      _config.reminders.containsKey(_key(c, p));
  void toggleReminder(Channel c, Program p) {
    if (_config.reminders.remove(_key(c, p)) == null) {
      _config.reminders[_key(c, p)] = p.start.toUtc().toIso8601String();
    }
    unawaited(_save());
  }

  void _checkReminders() {
    if (_config.reminders.isEmpty) return;
    final now = DateTime.now();
    final due = _config.reminders.entries
        .where((r) => !now.isBefore(DateTime.parse(r.value)))
        .toList();
    if (due.isEmpty) return;
    for (final c in channels) {
      final p = current(c);
      if (p != null && reminded(c, p)) onReminder?.call(c, p);
    }
    for (final r in due) {
      _config.reminders.remove(r.key);
    }
    unawaited(_save());
  }

  void refreshFrames() {
    frameRevision++;
    _notify();
  }

  void resetOrder() {
    _speed++;
    speedProgress = null;
    pings.clear();
    _sort();
    unawaited(_save());
  }

  Future<void> speedTest() async {
    if (speedProgress != null || channels.isEmpty) return;
    final version = ++_speed;
    final queue = [...channels];
    int i = 0, done = 0;
    speedProgress = 0;
    pings.clear();
    _notify();
    Future<void> worker() async {
      while (i < queue.length && version == _speed) {
        final c = queue[i++];
        final timer = Stopwatch()..start();
        try {
          final request = http.Request('GET', Uri.parse(c.urls.first));
          final response = await _client
              .send(request)
              .timeout(const Duration(seconds: 5));
          await response.stream.first.timeout(const Duration(seconds: 5));
          if (version == _speed &&
              response.statusCode >= 200 &&
              response.statusCode < 300) {
            pings[c.name] = timer.elapsedMilliseconds;
          }
        } catch (_) {
          /* Unreachable streams have no measured latency. */
        }
        if (version != _speed) return;
        speedProgress = ++done / queue.length;
        if (done % 5 == 0) _notify();
      }
    }

    await Future.wait(List.generate(8, (_) => worker()));
    if (version != _speed) return;
    speedProgress = null;
    _sort();
    await _save();
  }

  @override
  void dispose() {
    _closed = true;
    _load++;
    _speed++;
    _epgLoad++;
    _auto?.cancel();
    _ticker?.cancel();
    _client.close();
    super.dispose();
  }
}
