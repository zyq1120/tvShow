import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'store.dart';
import 'data/feeds.dart' show validUrl;
import 'settings/pairing.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key, required this.store});
  final TvStore store;
  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  TvStore get s => widget.store;
  late final version = PackageInfo.fromPlatform();
  static const startup = MethodChannel('tv_show/startup');

  void notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> run(FutureOr<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      notify('操作失败 · $e');
    }
  }

  Future<bool> confirm(String title, String detail) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认'),
            ),
          ],
        ),
      ) ??
      false;

  Future<List<String>?> edit(
    String title,
    Map<String, String> fields, {
    String action = '保存',
    bool multiline = false,
    String? hint,
  }) {
    final values = fields.values.toList();
    final form = GlobalKey<FormState>();
    return showDialog<List<String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.all(16),
        scrollable: true,
        title: Text(title),
        content: SizedBox(
          width: 460,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hint != null) Text(hint),
                for (var i = 0; i < values.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: TextFormField(
                      initialValue: values[i],
                      minLines: multiline ? 3 : 1,
                      maxLines: multiline ? 6 : 1,
                      decoration: InputDecoration(
                        labelText: fields.keys.elementAt(i),
                        border: const OutlineInputBorder(),
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: (v) => values[i] = v.trim(),
                      validator: (raw) {
                        final value = raw?.trim() ?? '';
                        if (values.length == 3 &&
                            (i == 1 || i == 2 && value.isNotEmpty) &&
                            !validUrl(value)) {
                          return '请输入 HTTP 或 HTTPS 地址';
                        }
                        if (title == '自定义 DNS' &&
                            value.isNotEmpty &&
                            InternetAddress.tryParse(value) == null) {
                          return '请输入有效 IP 地址';
                        }
                        if (multiline && value.isEmpty) return '请粘贴配置码';
                        return null;
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(ctx, values);
            },
            child: Text(action),
          ),
        ],
      ),
    );
  }

  Future<void> add([Subscription? incoming]) async {
    final values = await edit(
      incoming == null ? '添加直播源' : '确认手机提交的直播源',
      {
        '名称（可选）': incoming?.name ?? '',
        'M3U 地址': incoming?.url ?? '',
        'XMLTV 地址（可选）': incoming?.epg ?? '',
      },
      action: '添加并启用',
      hint: '请仅使用已获授权的订阅。',
    );
    if (values != null) {
      await s.addSource(
        values.first.isEmpty ? '自定义源 ${s.sources.length}' : values.first,
        values[1],
        values[2],
      );
    }
  }

  Future<void> pair() async {
    final server = await Pairing.open();
    Subscription? data;
    try {
      if (!mounted) return;
      data = await showDialog<Subscription>(
        context: context,
        builder: (_) => _PairDialog(server: server),
      );
    } finally {
      await server.close();
    }
    if (data != null && mounted) await add(data);
  }

  Future<void> setting(String key, dynamic value) async {
    if (key == 'autoStart') {
      await startup.invokeMethod<void>('setEnabled', value);
    }
    await s.set(key, value);
  }

  Widget button(String label, FutureOr<void> Function()? action) =>
      FilledButton.tonal(
        onPressed: action == null ? null : () => run(action),
        child: Text(label),
      );
  Widget actions(List<Widget> children) =>
      Wrap(spacing: 8, runSpacing: 6, children: children);

  Widget row(String title, String? detail, Widget action) => LayoutBuilder(
    builder: (ctx, box) {
      final label = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
          if (detail != null && detail.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                detail,
                style: const TextStyle(color: Colors.white60, fontSize: 11),
              ),
            ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: box.maxWidth < 620 && action is! Switch
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [label, const SizedBox(height: 10), action],
              )
            : Row(
                children: [
                  Expanded(child: label),
                  const SizedBox(width: 16),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .6),
                    child: action,
                  ),
                ],
              ),
      );
    },
  );

  Widget toggle(String title, String key, String detail) => row(
    title,
    detail,
    Switch(
      value: s.settings[key] == true,
      onChanged: (v) => run(() => setting(key, v)),
    ),
  );
  Widget options(String title, String key, Map<Object, String> choices) => row(
    title,
    choices[s.settings[key]] == null ? null : '当前：${choices[s.settings[key]]}',
    Container(
      key: ValueKey('setting-segment-$key'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .06),
        border: Border.all(color: Colors.white10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final item in choices.entries)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7),
                ),
                backgroundColor: s.settings[key] == item.key
                    ? Theme.of(context).colorScheme.primary
                    : Colors.transparent,
                foregroundColor: s.settings[key] == item.key
                    ? Colors.white
                    : Colors.white60,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: () => run(() => setting(key, item.key)),
              child: Text(item.value),
            ),
        ],
      ),
    ),
  );
  Widget field(String title, String key, String hint) => row(
    title,
    s.settings[key] == '' ? hint : s.settings[key],
    button('设置', () async {
      final result = await edit(title, {title: s.settings[key]}, hint: hint);
      if (result != null) await s.set(key, result.first);
    }),
  );
  Widget section(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 5),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .055),
      border: Border.all(color: Colors.white10),
      borderRadius: BorderRadius.circular(
        s.settings['theme'] == 'apple' ? 20 : 10,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.white70,
          ),
        ),
        const SizedBox(height: 4),
        ...ListTile.divideTiles(
          context: context,
          tiles: children,
          color: Colors.white10,
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (context, _) {
      final p = s.speedProgress;
      final source = s.source;
      final buffer = (s.settings['buffer'] as num).toDouble();
      return SingleChildScrollView(
        key: const PageStorageKey('settings'),
        padding: const EdgeInsets.only(bottom: 96),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    '视频源与系统设置',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                  ),
                ),
                section('直播源与聚合', [
                  row(
                    '在线直播源 (M3U)',
                    s.loading
                        ? '正在同步…'
                        : s.error ??
                              '已启用 ${s.enabledSources.length} 个订阅 · ${s.channels.length} 个频道${s.latency == null ? "" : " · ${s.latency} ms"}',
                    actions([
                      button('手动添加', () => add()),
                      button('扫码添加', pair),
                      button('重新加载', s.loading ? null : s.sync),
                    ]),
                  ),
                  for (final item in s.sources)
                    row(
                      item.name,
                      '${item.url.split(":").first.toUpperCase()} · ${Uri.tryParse(item.url)?.host ?? ""}',
                      actions([
                        Tooltip(
                          message:
                              s.enabledSources.any((src) => src.id == item.id)
                              ? '停用 ${item.name}'
                              : '启用 ${item.name}',
                          child: Switch(
                            value: s.enabledSources.any(
                              (src) => src.id == item.id,
                            ),
                            onChanged: (enabled) =>
                                run(() => s.setSourceEnabled(item, enabled)),
                          ),
                        ),
                        if (item.id != 'default')
                          button('删除', () async {
                            if (await confirm('删除订阅源？', item.name)) {
                              await s.removeSource(item);
                            }
                          }),
                      ]),
                    ),
                  options('界面风格', 'theme', {
                    'apple': '苹果 UI',
                    'smartisan': '锤子 UI',
                  }),
                  toggle('多源聚合', 'multiSource', '合并已启用订阅中同名频道的线路，关闭时每频道保留一条'),
                  toggle('自动同步源', 'autoSync', '应用运行时定期更新频道列表'),
                  if (s.settings['autoSync'] == true)
                    options('同步周期', 'syncInterval', {
                      0.5: '30 分钟',
                      1: '1 小时',
                      6: '6 小时',
                      24: '每天',
                    }),
                ]),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth >= 850
                        ? (constraints.maxWidth - 16) / 2
                        : constraints.maxWidth;
                    return Wrap(
                      spacing: 16,
                      children: [
                        for (final sectionWidget in <Widget>[
                          section('EPG 节目单源', [
                            row(
                              'XMLTV 节目单源',
                              s.epgError ??
                                  (source.epg.isEmpty
                                      ? '使用内置节目单源'
                                      : source.epg),
                              button('重新加载', s.reloadEpg),
                            ),
                            toggle('节目单时区校正', 'beijing', '按北京时间显示，关闭后使用本地时间'),
                          ]),
                          section('解码与渲染', [
                            options('硬件解码', 'hwDecode', {
                              '硬解': '硬解',
                              '软解': '软解',
                            }),
                            options('画面比例', 'aspect', {
                              for (final v in ['16:9', '4:3', '全屏拉伸', '原始比例'])
                                v: v,
                            }),
                          ]),
                          section('网络与播放', [
                            toggle('低延迟模式', 'lowLatency', '缩短直播缓冲时间'),
                            row(
                              '播放缓冲',
                              '${buffer.toStringAsFixed(1)} 秒',
                              SizedBox(
                                width: 320,
                                child: Slider(
                                  value: buffer,
                                  max: 10,
                                  divisions: 20,
                                  label: '$buffer 秒',
                                  onChanged: (v) => s.set('buffer', v),
                                ),
                              ),
                            ),
                            toggle('自动切换线路', 'autoLine', '播放失败时尝试备用线路'),
                          ]),
                          section('线路与 DNS', [
                            toggle(
                              '允许组播',
                              'multicast',
                              '接收 IPTV 专网的 UDP / RTP 线路',
                            ),
                            field('自定义 DNS', 'dns', '填写 DNS 服务器 IP，留空使用系统默认'),
                            row(
                              '频道测速排序',
                              p == null
                                  ? '已探测 ${s.pings.length} 个频道 · 按首条线路耗时排序'
                                  : '测速中 ${(100 * p).round()}%',
                              actions([
                                button(
                                  '开始测速',
                                  p == null && s.channels.isNotEmpty
                                      ? s.speedTest
                                      : null,
                                ),
                                button('恢复默认', p == null ? s.resetOrder : null),
                              ]),
                            ),
                            if (p != null) LinearProgressIndicator(value: p),
                          ]),
                          section('启动与续播', [
                            if (Platform.isAndroid)
                              toggle('开机自启', 'autoStart', '需系统允许后台启动'),
                            field('默认频道', 'defaultChannel', '填写完整频道名，留空取消默认频道'),
                            toggle('断点续播', 'resume', '记录最近观看的频道，点播内容可恢复进度'),
                          ]),
                          section('播放页', [
                            options('信息卡位置', 'infoPosition', {
                              'bl': '左下',
                              'br': '右下',
                              'tl': '左上',
                              'tr': '右上',
                            }),
                          ]),
                          section('收藏预缓冲', [
                            toggle(
                              '收藏频道预缓冲',
                              'prewarmFavs',
                              '打开收藏时预先加载频道，可能增加流量消耗',
                            ),
                          ]),
                          section('本机数据', [
                            row(
                              '我的收藏',
                              '${s.favorites.length} 个频道',
                              button(
                                '清空收藏',
                                s.favorites.isEmpty
                                    ? null
                                    : () async {
                                        if (await confirm(
                                          '清空收藏？',
                                          '此操作无法撤销。',
                                        )) {
                                          s.clearFavorites();
                                        }
                                      },
                              ),
                            ),
                            row(
                              '观看记录',
                              '${s.recent.length} 个频道',
                              button(
                                '清空记录',
                                s.recent.isEmpty
                                    ? null
                                    : () async {
                                        if (await confirm(
                                          '清空记录？',
                                          '此操作无法撤销。',
                                        )) {
                                          s.clearRecent();
                                        }
                                      },
                              ),
                            ),
                            row(
                              '配置迁移',
                              '在设备间迁移订阅、收藏、设置与观看记录',
                              actions([
                                button('导出', () async {
                                  if (await confirm(
                                    '复制配置码？',
                                    '配置可能包含私人订阅地址，请妥善保管。',
                                  )) {
                                    await Clipboard.setData(
                                      ClipboardData(text: s.exportConfig()),
                                    );
                                    notify('配置码已复制');
                                  }
                                }),
                                button('导入', () async {
                                  final code = await edit(
                                    '导入配置',
                                    {'配置码': ''},
                                    multiline: true,
                                    action: '导入并覆盖',
                                    hint: '将替换本机配置，请仅导入可信来源的配置码。',
                                  );
                                  if (code == null) return;
                                  await s.importConfig(code.first);
                                  if (Platform.isAndroid) {
                                    await startup.invokeMethod<void>(
                                      'setEnabled',
                                      s.settings['autoStart'],
                                    );
                                  }
                                  notify('配置已导入');
                                }),
                              ]),
                            ),
                            row(
                              '首帧预览',
                              '重新抓取频道画面',
                              button('刷新预览', () {
                                s.refreshFrames();
                                notify('已请求刷新预览');
                              }),
                            ),
                            FutureBuilder<PackageInfo>(
                              future: version,
                              builder: (ctx, snap) => row(
                                'APTV 版本',
                                null,
                                Text(
                                  snap.hasData
                                      ? '${snap.data!.version} (${snap.data!.buildNumber})'
                                      : snap.hasError
                                      ? '读取失败'
                                      : '…',
                                ),
                              ),
                            ),
                          ]),
                        ])
                          SizedBox(width: width, child: sectionWidget),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _PairDialog extends StatefulWidget {
  const _PairDialog({required this.server});
  final Pairing server;
  @override
  State<_PairDialog> createState() => _PairDialogState();
}

class _PairDialogState extends State<_PairDialog> {
  late final Timer expiry;
  @override
  void initState() {
    super.initState();
    expiry = Timer(const Duration(minutes: 3), () => finish(null));
    widget.server.submission.then(finish);
  }

  void finish(Subscription? result) {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, result);
    }
  }

  @override
  void dispose() {
    expiry.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.all(16),
    title: const Text('扫码添加直播源'),
    content: SizedBox(
      width: 300,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          QrImageView(
            data: widget.server.link.toString(),
            backgroundColor: Colors.white,
            size: 230,
            padding: const EdgeInsets.all(16),
          ),
          const SizedBox(height: 16),
          const Text('请用同一局域网内的手机扫码，3 分钟内有效。信息通过 HTTP 明文传输，请使用可信网络。'),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => finish(null), child: const Text('取消')),
    ],
  );
}
