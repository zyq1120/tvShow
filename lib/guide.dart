import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'store.dart';
import 'playback.dart';

DateTime displayTime(TvStore store, DateTime time) =>
    store.settings['beijing'] == true
    ? time.toUtc().add(const Duration(hours: 8))
    : time.toLocal();
String hm(TvStore store, DateTime time) {
  final t = displayTime(store, time);
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class SearchPanel extends StatefulWidget {
  const SearchPanel({super.key, required this.store});
  final TvStore store;
  @override
  State<SearchPanel> createState() => _SearchPanelState();
}

class _SearchPanelState extends State<SearchPanel> {
  String query = '';
  int active = 0;
  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: const Color(0xff18181d),
    insetPadding: const EdgeInsets.all(18),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680, maxHeight: 530),
      child: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final store = widget.store;
          final results = <(Channel, String)>[];
          if (query.isEmpty) {
            for (final c in {...store.favorites, ...store.recent}) {
              results.add((c, store.isFavorite(c) ? '收藏' : '最近观看'));
            }
          } else {
            for (final (i, c) in store.channels.indexed) {
              if (c.name.toLowerCase().contains(query) || query == '${i + 1}') {
                final hit = (c, '${c.group} · 第 ${i + 1} 号');
                if (query == '${i + 1}') {
                  results.insert(0, hit);
                } else {
                  results.add(hit);
                }
              }
            }
            final now = DateTime.now();
            for (final c in store.channels) {
              if (results.length > 150) break;
              for (final p in store.guide(c)) {
                if (p.end.isAfter(now) &&
                    p.title.toLowerCase().contains(query)) {
                  results.add((c, '${hm(store, p.start)} · ${p.title}'));
                }
              }
            }
          }
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Focus(
                  onKeyEvent: (_, event) {
                    if (event is! KeyDownEvent || results.isEmpty) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.enter ||
                        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                        event.logicalKey == LogicalKeyboardKey.select) {
                      Navigator.pop(
                        context,
                        results[active.clamp(0, results.length - 1)].$1,
                      );
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
                        event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      setState(
                        () => active =
                            (active +
                                (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown
                                    ? 1
                                    : -1) +
                                results.length) %
                            results.length,
                      );
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: TextField(
                    autofocus: true,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: '搜索频道名或节目名',
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                    onChanged: (q) => setState(() {
                      query = q.trim().toLowerCase();
                      active = 0;
                    }),
                    onSubmitted: (_) {
                      if (results.isNotEmpty) {
                        Navigator.pop(
                          context,
                          results[active.clamp(0, results.length - 1)].$1,
                        );
                      }
                    },
                  ),
                ),
              ),
              Expanded(
                child: results.isEmpty
                    ? Center(
                        child: Text(
                          query.isEmpty ? '输入频道号、名称或节目名' : '没有匹配的频道或节目',
                        ),
                      )
                    : ListView.builder(
                        itemCount: results.length,
                        itemBuilder: (context, i) {
                          final (c, desc) = results[i];
                          return ListTile(
                            selected: i == active,
                            selectedTileColor: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: .18),
                            leading: Icon(
                              store.isFavorite(c) ? Icons.star : Icons.live_tv,
                            ),
                            title: Text(c.name),
                            subtitle: Text(desc),
                            onTap: () => Navigator.pop(context, c),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

class GuideView extends StatefulWidget {
  const GuideView({super.key, required this.store});
  final TvStore store;
  @override
  State<GuideView> createState() => _GuideViewState();
}

class _GuideViewState extends State<GuideView> {
  String? group;
  String filter = '';
  int hours = 5;
  late final Timer timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final now = DateTime.now();
    final day = displayTime(s, now);
    final start = DateTime.fromMillisecondsSinceEpoch(
      now.millisecondsSinceEpoch ~/ 1800000 * 1800000 - 1800000,
    );
    final groups = <String, List<Channel>>{};
    for (final c in s.channels) {
      if (s.guide(c).isNotEmpty) (groups[c.group] ??= []).add(c);
    }
    final selected = groups.containsKey(group)
        ? group
        : groups.keys.firstOrNull;
    final list = filter.isEmpty
        ? groups[selected] ?? <Channel>[]
        : s.channels
              .where(
                (c) =>
                    c.name.toLowerCase().contains(filter) &&
                    s.guide(c).isNotEmpty,
              )
              .take(20)
              .toList();
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '节目表 · 今天 ${day.month}月${day.day}日',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (MediaQuery.sizeOf(context).width > 720)
              const Text(
                '已播完　 🔴 直播中　 未开始　　　 ',
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
            Text(hm(s, now)),
            IconButton(
              tooltip: '刷新节目表',
              onPressed: s.reloadEpg,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final h in [3, 5, 9])
                ChoiceChip(
                  label: Text('$h 小时'),
                  selected: hours == h,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => hours = h),
                ),
              SizedBox(
                width: 220,
                child: TextField(
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '搜索频道，例如 CCTV / 卫视',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) =>
                      setState(() => filter = value.trim().toLowerCase()),
                ),
              ),
              OutlinedButton(onPressed: s.reloadEpg, child: const Text('刷新')),
            ],
          ),
        ),
        if (list.isEmpty)
          Expanded(
            child: Center(
              child: Text(
                filter.isNotEmpty
                    ? '没有匹配的频道或节目单'
                    : s.epgError ??
                          (s.loading ? '正在加载节目单…' : '暂无匹配的节目单，请在设置中检查 XMLTV 源'),
              ),
            ),
          )
        else ...[
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final g in groups.keys)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Center(
                      child: ChoiceChip(
                        label: Text('$g  ${groups[g]!.length}'),
                        showCheckmark: false,
                        selectedColor: accent,
                        selected: g == selected,
                        onSelected: (_) => setState(() => group = g),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth < 680) {
                  return ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final c = list[i];
                      final programs = s
                          .guide(c)
                          .where((p) => p.end.isAfter(now))
                          .take(12);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextButton.icon(
                            onPressed: () => playChannel(context, s, c),
                            icon: const Icon(Icons.play_circle_outline),
                            label: Text(c.name),
                          ),
                          SizedBox(
                            height: 72,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              children: [
                                for (final p in programs)
                                  SizedBox(
                                    width: 170,
                                    child: program(s, c, p, now),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  );
                }
                final width = math.max(1000.0, box.maxWidth - 152);
                double x(DateTime t) =>
                    width *
                    (t.difference(start).inSeconds / (hours * 3600)).clamp(
                      0,
                      1,
                    );
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: width + 152,
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const SizedBox(width: 152, child: Text('频道')),
                            for (int i = 0; i < (hours == 3 ? 6 : hours); i++)
                              SizedBox(
                                width: width / (hours == 3 ? 6 : hours),
                                child: Text(
                                  hm(
                                    s,
                                    start.add(
                                      Duration(
                                        minutes: i * (hours == 3 ? 30 : 60),
                                      ),
                                    ),
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.white60,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: Stack(
                            children: [
                              ListView.builder(
                                itemCount: list.length,
                                itemExtent: 74,
                                itemBuilder: (context, i) {
                                  final c = list[i];
                                  return Row(
                                    children: [
                                      SizedBox(
                                        width: 152,
                                        child: TextButton(
                                          onPressed: () =>
                                              playChannel(context, s, c),
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                c.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                s.current(c)?.title ?? '暂无节目',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: Colors.white54,
                                                  fontSize: 11,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Stack(
                                          children: [
                                            for (final p in s.guide(c))
                                              if (x(p.end) > x(p.start))
                                                Positioned(
                                                  left: x(p.start),
                                                  width: x(p.end) - x(p.start),
                                                  top: 2,
                                                  bottom: 2,
                                                  child: program(s, c, p, now),
                                                ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                              Positioned(
                                top: 0,
                                bottom: 0,
                                left: 152 + x(now),
                                child: const IgnorePointer(
                                  child: ColoredBox(
                                    color: Colors.redAccent,
                                    child: SizedBox(width: 2),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget program(TvStore s, Channel c, Program p, DateTime now) {
    final past = !p.end.isAfter(now), future = p.start.isAfter(now);
    final marked = s.reminded(c, p);
    final label = '${hm(s, p.start)}–${hm(s, p.end)}  ${p.title}';
    void toggleReminder() {
      s.toggleReminder(c, p);
      setState(() {});
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(marked ? '已取消提醒' : '已预约 · $label')),
        );
    }

    final accent = Theme.of(context).colorScheme.primary;
    return Tooltip(
      message: future ? '$label · 右键预约' : label,
      child: Material(
        color: past
            ? Colors.white10
            : future
            ? const Color(0xff292a30)
            : accent.withValues(alpha: .45),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(
            color: marked ? Colors.amber : Colors.black,
            width: 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => playChannel(context, s, c),
          onSecondaryTap: future ? toggleReminder : null,
          onLongPress: future ? toggleReminder : null,
          child: LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth < 36) {
                return const Center(
                  child: Icon(Icons.circle, size: 5, color: Colors.white70),
                );
              }
              return Stack(
                children: [
                  if (!past && !future)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        minHeight: 3,
                        value:
                            (now.difference(p.start).inMilliseconds /
                                    p.end.difference(p.start).inMilliseconds)
                                .clamp(0.0, 1.0),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(7, 6, 7, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          p.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: past ? Colors.white38 : Colors.white,
                          ),
                        ),
                        if (box.maxWidth >= 75) ...[
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  hm(s, p.start),
                                  maxLines: 1,
                                  overflow: TextOverflow.clip,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: past
                                        ? Colors.white38
                                        : Colors.white60,
                                  ),
                                ),
                              ),
                              if (future)
                                InkWell(
                                  onTap: toggleReminder,
                                  borderRadius: BorderRadius.circular(99),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: .3),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      marked ? '已预约' : '预约',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
