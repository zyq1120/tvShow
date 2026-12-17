import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'store.dart';
import 'playback.dart';
import 'main.dart' show badge;

const priority = ['中国-综合', '中国-新闻', '中国-体育', '中国-电影', '中国-少儿', '中国-纪录'];

class ChannelGrid extends StatefulWidget {
  const ChannelGrid({
    super.key,
    required this.store,
    required this.favorites,
    required this.onGroup,
    required this.onSettings,
  });
  final TvStore store;
  final bool favorites;
  final ValueChanged<String> onGroup;
  final VoidCallback onSettings;
  @override
  State<ChannelGrid> createState() => ChannelGridState();
}

class ChannelGridState extends State<ChannelGrid> {
  final scroll = ScrollController();
  final chips = ScrollController();
  int active = 0;
  List<String> names = [];
  List<int> starts = [];
  double stride = 218;
  @override
  void initState() {
    super.initState();
    scroll.addListener(track);
  }

  @override
  void dispose() {
    scroll.dispose();
    chips.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ChannelGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.favorites != widget.favorites) {
      active = 0;
      if (scroll.hasClients) scroll.jumpTo(0);
    }
  }

  void track() {
    if (widget.favorites || starts.isEmpty || !scroll.hasClients) return;
    final next = starts.lastIndexWhere((i) => i * stride <= scroll.offset + 2);
    if (next < 0 || next == active) return;
    setState(() => active = next);
    widget.onGroup(names[next]);
    if (chips.hasClients) {
      chips.animateTo(
        (next * 90.0 - 60).clamp(0.0, chips.position.maxScrollExtent),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    }
  }

  void relative(int delta) => jump(active + delta);
  void jump(int i) {
    if (!scroll.hasClients || i < 0 || i >= starts.length) return;
    scroll.animateTo(
      (starts[i] * stride).clamp(0.0, scroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 370),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final items = widget.favorites ? store.favorites : store.channels;
    if (items.isEmpty) {
      if (store.loading && !widget.favorites) {
        return const Center(child: CircularProgressIndicator());
      }
      return Center(
        child: widget.favorites
            ? const Text(
                '还没有收藏频道\n在“正在播放”页点击卡片左上角的星标即可收藏',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60, height: 2),
              )
            : FilledButton.icon(
                onPressed: widget.onSettings,
                icon: const Icon(Icons.add),
                label: const Text('添加直播源'),
              ),
      );
    }
    final groups = <String, List<Channel>>{};
    final ids = {for (final (i, c) in store.channels.indexed) c.name: i + 1};
    for (final c in items) {
      (groups[widget.favorites ? '我的收藏频道' : c.group] ??= []).add(c);
    }
    names = [
      ...priority.where(groups.containsKey),
      ...groups.keys.where((g) => !priority.contains(g)),
    ];
    return LayoutBuilder(
      builder: (context, limits) {
        final cols = limits.maxWidth >= 880
            ? 4
            : limits.maxWidth >= 650
            ? 3
            : limits.maxWidth >= 300
            ? 2
            : 1;
        final small = limits.maxWidth < 650;
        final gap = small ? 10.0 : 18.0;
        final h = small ? 148.0 : 200.0;
        stride = h + gap;
        final rows = <List<Channel>>[];
        starts = [];
        for (final g in names) {
          starts.add(rows.length);
          final list = groups[g]!;
          for (var i = 0; i < list.length; i += cols) {
            rows.add(list.sublist(i, (i + cols).clamp(0, list.length)));
          }
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.favorites)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '我的收藏频道   ${items.length} 个',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 20,
                  ),
                ),
              )
            else
              SizedBox(
                height: 47,
                child: ListView.separated(
                  controller: chips,
                  scrollDirection: Axis.horizontal,
                  itemCount: names.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => Center(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: active == i
                            ? Theme.of(context).colorScheme.primary
                            : Colors.white10,
                        foregroundColor: active == i
                            ? Colors.white
                            : Colors.white60,
                        side: const BorderSide(color: Colors.white12),
                        minimumSize: const Size(50, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        textStyle: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      onPressed: () => jump(i),
                      child: Text(names[i]),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 10),
            Expanded(
              child: ListView.builder(
                clipBehavior: Clip.none,
                controller: scroll,
                itemCount: rows.length,
                itemExtent: stride,
                scrollCacheExtent: const ScrollCacheExtent.pixels(100),
                padding: EdgeInsets.only(
                  top: 3,
                  bottom: (limits.maxHeight - stride - 38).clamp(
                    24.0,
                    double.infinity,
                  ),
                ),
                itemBuilder: (context, i) => Padding(
                  padding: EdgeInsets.only(bottom: gap),
                  child: Row(
                    spacing: gap,
                    children: [
                      for (int j = 0; j < cols; j++)
                        Expanded(
                          child: j >= rows[i].length
                              ? const SizedBox()
                              : ChannelCard(
                                  store: store,
                                  channel: rows[i][j],
                                  number: ids[rows[i][j].name] ?? 0,
                                ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class ChannelCard extends StatefulWidget {
  const ChannelCard({
    super.key,
    required this.store,
    required this.channel,
    required this.number,
  });
  final Channel channel;
  final TvStore store;
  final int number;
  @override
  State<ChannelCard> createState() => _ChannelCardState();
}

class _ChannelCardState extends State<ChannelCard> {
  bool hover = false, focused = false;
  @override
  Widget build(BuildContext context) {
    final store = widget.store, c = widget.channel;
    final selected = hover || focused;
    final accent = Theme.of(context).colorScheme.primary;
    final ping = store.pings[c.name];
    final v6 = c.urls.first.contains('[');
    final ip = v6 ? const Color(0xff34c759) : const Color(0xff0a84ff);
    final fav = store.isFavorite(c);
    final radius = BorderRadius.circular(
      store.settings['theme'] == 'smartisan' ? 8 : 20,
    );
    const empty = Center(
      child: Icon(Icons.live_tv_outlined, size: 47, color: Colors.white24),
    );
    Widget logo() => c.logo.isEmpty
        ? empty
        : Padding(
            padding: const EdgeInsets.all(14),
            child: Image.network(
              c.logo,
              fit: BoxFit.contain,
              cacheWidth: 400,
              errorBuilder: (_, _, _) => empty,
            ),
          );
    // Private M3U links must never be sent to the public thumbnail service.
    final frame = Uri.http('20.205.8.91', '/frame', {
      'u': c.urls.first,
      if (store.frameRevision > 0) ...{
        'fresh': '1',
        'r': '${store.frameRevision}',
      },
    });
    return Focus(
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.keyS) {
          store.toggleFavorite(c);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AnimatedScale(
        scale: selected ? 1.025 : 1,
        duration: const Duration(milliseconds: 210),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: radius,
            color: Colors.white10,
            boxShadow: ifSelected(selected, accent),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: selected ? accent : Colors.white12,
              width: selected ? 2 : 1,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (store.source.id == 'default')
                Image.network(
                  frame.toString(),
                  fit: BoxFit.cover,
                  cacheWidth: 480,
                  errorBuilder: (_, _, _) => logo(),
                  frameBuilder: (_, child, index, _) =>
                      index == null ? logo() : child,
                )
              else
                logo(),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0xc9000000)],
                  ),
                ),
              ),
              Positioned(
                top: 10,
                right: 10,
                child: badge(
                  ping == null
                      ? '未测'
                      : ping < 0
                      ? '超时'
                      : '${ping}ms',
                  size: 10,
                  color: ping == null
                      ? Colors.white60
                      : ping < 0 || ping > 999
                      ? Colors.redAccent
                      : ping > 300
                      ? Colors.orange
                      : Colors.greenAccent,
                ),
              ),
              Positioned(
                bottom: 10,
                left: 11,
                right: 11,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      spacing: 6,
                      children: [
                        Text(
                          '${widget.number}',
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white60,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            c.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: ip.withValues(alpha: .14),
                            border: Border.all(
                              color: ip.withValues(alpha: .32),
                            ),
                          ),
                          child: Text(
                            v6 ? 'IPv6' : 'IPv4',
                            style: TextStyle(
                              fontSize: 9,
                              color: ip,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            c.group,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        Text(
                          '${c.urls.length} 源',
                          style: const TextStyle(
                            fontSize: 9,
                            color: Colors.white54,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => playChannel(context, store, c),
                  onLongPress: () => store.toggleFavorite(c),
                  onHover: (v) => setState(() => hover = v),
                  onFocusChange: (v) => setState(() => focused = v),
                  borderRadius: radius,
                ),
              ),
              Positioned(
                left: 6,
                top: 5,
                child: IconButton(
                  tooltip: fav ? '取消收藏' : '收藏',
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black38,
                    minimumSize: const Size.square(32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => store.toggleFavorite(c),
                  icon: Icon(
                    fav ? Icons.star_rounded : Icons.star_border_rounded,
                    size: 19,
                    color: fav ? Colors.amber : Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<BoxShadow>? ifSelected(bool on, Color color) => on
      ? [BoxShadow(color: color.withValues(alpha: .4), blurRadius: 16)]
      : null;
}
