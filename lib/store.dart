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
  List<Source> get enabledSources {
    final ids = List<String>.from(settings['enabledSourceIds'] as List);
    return sources.where((s) => ids.contains(s.id)).toList();
  }

  final Set<String> _publicPreviewUrls = {};
  bool canPreview(Channel channel) =>
      channel.urls.isNotEmpty &&
      _publicPreviewUrls.contains(channel.urls.first);
  String previewUrl(Channel channel, {int revision = 0}) =>
      Uri.http('20.205.8.91', '/frame', {
        'u': channel.urls.first,
        if (revision > 0) ...{'fresh': '1', 'r': '$revision'},
      }).toString();
  List<Channel> channels = [];
  List<Channel> _original = [];
  Map<String, Channel> _index = {};
  List<Channel> _resolve(List<String> names) =>
      names.map((n) => _index[n]).whereType<Channel>().toList();
  List<Channel> get favorites => _resolve(_config.favorites);
  List<Channel> get recent => _resolve(_config.recent);
  Map<String, int> get pings => _config.pings;
  Map<String, List<Program>> _guide = {};
  final Map<String, List<Program>> _resolvedGuide = {};
  final Map<String, Set<String>> _channelGuideIds = {};
  final Map<String, (String, String)> _playlistMemory = {};
  final Map<String, Map<String, List<Program>>> _epgMemory = {};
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
    if (key == 'sources' ||
        key == 'activeSourceId' ||
        key == 'enabledSourceIds') {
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
    settings['enabledSourceIds'] = [...settings['enabledSourceIds'], src.id];
    settings['activeSourceId'] = src.id;
    await _switch();
  }

  Future<void> selectSource(Source s) async {
    if (!sources.any((e) => e.id == s.id)) {
      throw const FormatException('订阅源不存在');
    }
    final ids = List<String>.from(settings['enabledSourceIds']);
    if (!ids.contains(s.id)) ids.add(s.id);
    settings['enabledSourceIds'] = ids;
    settings['activeSourceId'] = s.id;
    pings.clear();
    await _switch();
  }

  Future<void> setSourceEnabled(Source s, bool enabled) async {
    if (!sources.any((e) => e.id == s.id)) {
      throw const FormatException('订阅源不存在');
    }
    final ids = List<String>.from(settings['enabledSourceIds']);
    if (enabled && !ids.contains(s.id)) ids.add(s.id);
    if (!enabled) ids.remove(s.id);
    settings['enabledSourceIds'] = ids;
    if (!ids.contains(settings['activeSourceId'])) {
      settings['activeSourceId'] = ids.isEmpty ? 'default' : ids.first;
    }
    pings.clear();
    await _switch();
  }

  Future<void> removeSource(Source s) async {
    if (s.id == builtin.id) return;
    if (!sources.any((item) => item.id == s.id)) return;
    final ids = List<String>.from(settings['enabledSourceIds'])..remove(s.id);
    _playlistMemory.remove(s.id);
    settings['enabledSourceIds'] = ids;
    settings['sources'] = [
      for (final item in sources.skip(1))
        if (item.id != s.id) item.toJson(),
    ];
    if (settings['activeSourceId'] == s.id) {
      settings['activeSourceId'] = ids.isEmpty ? 'default' : ids.first;
    }
    pings.clear();
    await _switch();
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
    _resolvedGuide.clear();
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
    if (response.statusCode != 200) {
      await response.stream.listen((_) {}).cancel();
      throw HttpException('HTTP ${response.statusCode}');
    }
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
    multiSource: settings['multiSource'] == true,
    multicast: settings['multicast'] == true,
  );
  Future<void> _runLimited<T>(
    Iterable<T> values,
    Future<void> Function(T) action,
    bool Function() isCurrent,
  ) async {
    final items = values.toList();
    var next = 0;
    Future<void> worker() async {
      while (next < items.length && isCurrent()) {
        final item = items[next++];
        await action(item);
      }
    }

    await Future.wait(List.generate(items.length.clamp(0, 3), (_) => worker()));
  }

  List<Channel> _mergeChannels(
    List<Source> selected,
    Map<String, List<Channel>> loaded,
  ) {
    final combined = <String, Channel>{};
    _publicPreviewUrls.clear();
    _channelGuideIds.clear();
    for (final source in selected) {
      for (final channel in loaded[source.id] ?? <Channel>[]) {
        if (source.id == 'default') _publicPreviewUrls.addAll(channel.urls);
        if (channel.tvgId.isNotEmpty) {
          (_channelGuideIds[channel.name] ??= <String>{}).add(channel.tvgId);
        }
        final old = combined[channel.name];
        if (old == null) {
          combined[channel.name] = Channel(
            name: channel.name,
            group: channel.group,
            logo: channel.logo,
            additionalLogos: channel.logoCandidates,
            tvgId: channel.tvgId,
            urls: [...channel.urls],
          );
        } else if (settings['multiSource'] == true) {
          for (final url in channel.urls) {
            if (!old.urls.contains(url)) old.urls.add(url);
          }
          {
            combined[channel.name] = Channel(
              name: old.name,
              group: old.group,
              logo: old.logo.isEmpty ? channel.logo : old.logo,
              additionalLogos: {
                ...old.logoCandidates,
                ...channel.logoCandidates,
              }.toList(),
              tvgId: old.tvgId.isEmpty ? channel.tvgId : old.tvgId,
              urls: old.urls,
            );
          }
        }
      }
    }
    return combined.values.toList();
  }

  Future<void> sync() async {
    final version = ++_load;
    final selected = enabledSources;
    loading = true;
    error = null;
    _notify();
    if (selected.isEmpty) {
      _publicPreviewUrls.clear();
      _channelGuideIds.clear();
      _epgMemory.clear();
      _install([]);
      _guide = {};
      loading = false;
      _epgLoad++;
      _notify();
      return;
    }
    final loaded = <String, List<Channel>>{};
    await _runLimited(selected, (src) async {
      final memory = _playlistMemory[src.id];
      final cache =
          await _read(src, 'm3u', src.url) ??
          (memory?.$1 == src.url ? memory?.$2 : null);
      if (cache != null) {
        _playlistMemory[src.id] = (src.url, cache);
        final list = _parse(cache);
        if (list.isNotEmpty) loaded[src.id] = list;
      }
    }, () => version == _load);
    if (version != _load) return;
    if (loaded.isNotEmpty) {
      _install(_mergeChannels(selected, loaded));
      _notify();
    }
    unawaited(reloadEpg());
    final failed = <String>[];
    final timer = Stopwatch()..start();
    await _runLimited(selected, (src) async {
      try {
        final raw = await _fetch(src.url, 16 << 20);
        final list = _parse(raw);
        if (list.isEmpty) throw const FormatException('未解析到有效频道');
        if (version != _load) return;
        loaded[src.id] = list;
        _playlistMemory[src.id] = (src.url, raw);
        await _write(src, 'm3u', src.url, raw);
      } catch (_) {
        failed.add(src.name);
      }
    }, () => version == _load);
    if (version != _load) return;
    if (loaded.isNotEmpty) {
      _install(_mergeChannels(selected, loaded));
    } else {
      _publicPreviewUrls.clear();
      _install([]);
    }
    latency = failed.length == selected.length
        ? null
        : timer.elapsedMilliseconds;
    error = failed.isEmpty
        ? null
        : '订阅更新失败：${failed.join('、')}。${loaded.isEmpty ? '请检查地址或网络' : '已保留可用数据'}';
    loading = false;
    _notify();
  }

  Future<void> reloadEpg() async {
    final version = ++_epgLoad;
    final selected = enabledSources;
    if (selected.isEmpty) {
      _guide = {};
      _epgMemory.clear();
      _resolvedGuide.clear();
      epgError = null;
      _notify();
      return;
    }
    final unique = <String, Source>{};
    for (final src in selected) {
      unique.putIfAbsent(src.epg.isEmpty ? builtin.epg : src.epg, () => src);
    }
    _epgMemory.removeWhere((url, _) => !unique.containsKey(url));
    final all = <String, Map<String, List<Program>>>{};
    final failed = <String>[];
    await _runLimited(unique.entries, (entry) async {
      final url = entry.key, src = entry.value;
      try {
        final raw = await _fetch(url, 48 << 20);
        final parsed = await compute(parseXmltv, raw);
        if (parsed.isEmpty) throw const FormatException();
        if (version != _epgLoad) return;
        all[url] = parsed;
        _epgMemory[url] = parsed;
        await _write(src, 'xml', url, raw);
      } catch (_) {
        failed.add(src.name);
        final cache = await _read(src, 'xml', url);
        if (cache != null) {
          try {
            final parsed = await compute(parseXmltv, cache);
            if (parsed.isNotEmpty && version == _epgLoad) {
              all[url] = parsed;
              _epgMemory[url] = parsed;
            }
          } catch (_) {}
        }
        if (!all.containsKey(url) && _epgMemory.containsKey(url)) {
          all[url] = _epgMemory[url]!;
        }
      }
    }, () => version == _epgLoad);
    if (version != _epgLoad) return;
    final merged = <String, List<Program>>{};
    for (final url in unique.keys) {
      for (final entry in (all[url] ?? <String, List<Program>>{}).entries) {
        final list = merged.putIfAbsent(entry.key, () => []);
        final seen = <(int, int, String)>{
          for (final p in list)
            (
              p.start.millisecondsSinceEpoch,
              p.end.millisecondsSinceEpoch,
              p.title,
            ),
        };
        for (final p in entry.value) {
          if (seen.add((
            p.start.millisecondsSinceEpoch,
            p.end.millisecondsSinceEpoch,
            p.title,
          ))) {
            list.add(p);
          }
        }
        list.sort((a, b) => a.start.compareTo(b.start));
      }
    }
    _guide = merged;
    _resolvedGuide.clear();
    epgError = failed.isEmpty ? null : '部分节目单更新失败：${failed.join('、')}';
    _notify();
  }

  List<Program> guide(Channel c) => _resolvedGuide.putIfAbsent(c.name, () {
    final key = guideKey(c.name);
    final simple = RegExp(r'^CCTV\d{1,2}\+?').firstMatch(key)?[0];
    final keys = <String>{
      for (final id in _channelGuideIds[c.name] ?? <String>{}) guideKey(id),
      if (c.tvgId.isNotEmpty) guideKey(c.tvgId),
      key,
      ?simple,
    };
    final result = <Program>[];
    final seen = <(int, int, String)>{};
    for (final id in keys) {
      for (final p in _guide[id] ?? <Program>[]) {
        if (seen.add((
          p.start.millisecondsSinceEpoch,
          p.end.millisecondsSinceEpoch,
          p.title,
        ))) {
          result.add(p);
        }
      }
    }
    result.sort((a, b) => a.start.compareTo(b.start));
    return result;
  });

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
    final due = _config.reminders.entries.where((r) {
      final at = DateTime.tryParse(r.value);
      return at != null && !now.isBefore(at);
    }).toList();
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
        if (c.urls.isEmpty) {
          if (version != _speed) return;
          speedProgress = ++done / queue.length;
          if (done % 5 == 0) _notify();
          continue;
        }
        final timer = Stopwatch()..start();
        try {
          final request = http.Request('GET', Uri.parse(c.urls.first));
          final response = await _client
              .send(request)
              .timeout(const Duration(seconds: 5));
          final sub = response.stream
              .timeout(const Duration(seconds: 5))
              .listen((_) {});
          try {
            await sub.asFuture<void>().timeout(const Duration(seconds: 1));
          } on TimeoutException {
            // Receiving headers/initial bytes is enough for latency check.
          } finally {
            await sub.cancel();
          }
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
