import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:tv_show/store.dart';

import 'guide.dart' show SearchPanel, hm;
import 'player/routing.dart';
import 'player/policy.dart' show nextNeighbour;
import 'player/stream.dart';
export 'player/stream.dart' show warmup, stopWarmup;

_PlayerPageState? _activePlayer;

/// Reminder actions may originate from the home route underneath the player.
void tuneOrPlay(BuildContext context, TvStore store, Channel channel) {
  final active = _activePlayer;
  if (active != null && active.mounted && identical(active.store, store)) {
    final route = ModalRoute.of(active.context);
    if (route != null && route.isActive) {
      Navigator.of(active.context).popUntil((r) => identical(r, route));
      active._pick(channel);
      return;
    }
  }
  unawaited(playChannel(context, store, channel));
}

Future<void> playChannel(
  BuildContext context,
  TvStore store,
  Channel channel,
) async {
  store.watch(channel);
  if (Platform.isAndroid) {
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
  }
  try {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => _PlayerPage(store, channel)),
    );
  } finally {
    if (Platform.isAndroid) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
  }
}

class _PlayerPage extends StatefulWidget {
  const _PlayerPage(this.store, this.channel);
  final TvStore store;
  final Channel channel;
  @override
  State<_PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<_PlayerPage> {
  late Channel channel = widget.channel;
  TvStore get store => widget.store;
  var stream = GlobalKey<LiveStreamState>();
  final focus = FocusNode();
  Timer? hide, jump, clock, prewarmTimer;
  String digits = '';
  int lastDirection = 1;
  DateTime? lastBackgroundTap;
  bool visible = true, muted = false, floating = false;
  static const floatingWindow = MethodChannel('tv_show/picture_in_picture');
  bool get canFloat => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  Future<void> toggleFloating() async {
    try {
      await floatingWindow.invokeMethod<bool>('setEnabled', !floating);
      if (mounted) setState(() => floating = !floating);
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message ?? '无法切换画中画')));
      }
    } on MissingPluginException {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('当前系统不支持画中画')));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _activePlayer = this;
    _autoHide();
    clock = Timer.periodic(const Duration(seconds: 15), (_) {
      if (visible) setState(() {});
    });
  }

  @override
  void dispose() {
    if (floating && canFloat) {
      unawaited(
        floatingWindow
            .invokeMethod<bool>('setEnabled', false)
            .catchError((_) => false),
      );
    }
    if (identical(_activePlayer, this)) _activePlayer = null;
    hide?.cancel();
    jump?.cancel();
    clock?.cancel();
    prewarmTimer?.cancel();
    stopWarmup();
    focus.dispose();
    super.dispose();
  }

  void _autoHide() {
    hide?.cancel();
    hide = Timer(const Duration(seconds: 5), () {
      if (stream.currentState?.failed != true) setState(() => visible = false);
    });
  }

  void _show() {
    if (!visible) setState(() => visible = true);
    _autoHide();
  }

  void _pick(Channel c) {
    jump?.cancel();
    prewarmTimer?.cancel();
    prewarmTimer = null;
    setState(() {
      digits = '';
      channel = c;
      stream = GlobalKey<LiveStreamState>();
    });
    store.watch(c);
    focus.requestFocus();
    _show();
  }

  void _considerPrewarm() {
    final player = stream.currentState;
    if (player == null ||
        !player.ready ||
        player.paused ||
        player.networkBuffering ||
        store.settings['hwDecode'] == '软解' ||
        (store.settings['dns'] ?? '') != '') {
      prewarmTimer?.cancel();
      prewarmTimer = null;
      stopWarmup();
      return;
    }
    if (prewarmTimer != null) return;
    prewarmTimer = Timer(const Duration(seconds: 3), () {
      prewarmTimer = null;
      if (!mounted ||
          stream.currentState?.ready != true ||
          stream.currentState?.paused != false ||
          stream.currentState?.networkBuffering != false) {
        return;
      }
      final channels = store.channels;
      final i = channels.indexWhere((item) => item.name == channel.name);
      final next = nextNeighbour(i, channels.length, direction: lastDirection);
      if (next != null) warmup(channels[next]);
    });
  }

  void _step(int delta) {
    lastDirection = delta < 0 ? -1 : 1;
    final list = store.channels;
    final i = stepIndex(
      list.indexWhere((c) => c.name == channel.name),
      delta,
      list.length,
    );
    if (i != null) _pick(list[i]);
  }

  void _digit(String digit) {
    jump?.cancel();
    setState(() => digits = digits.length >= 4 ? digit : digits + digit);
    jump = Timer(const Duration(milliseconds: 1100), () {
      final number = int.parse(digits);
      if (number < 1 || number > store.channels.length) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('第 $number 号没有频道'),
            duration: const Duration(seconds: 2),
          ),
        );
        setState(() => digits = '');
      } else {
        _pick(store.channels[number - 1]);
      }
    });
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final digit = event.character ?? key.keyLabel;
    if (RegExp(r'^\d$').hasMatch(digit)) {
      _digit(digit);
    } else if ([
      LogicalKeyboardKey.escape,
      LogicalKeyboardKey.backspace,
      LogicalKeyboardKey.goBack,
    ].contains(key)) {
      Navigator.maybePop(context);
    } else if ([
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.pageUp,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.channelUp,
    ].contains(key)) {
      _step(-1);
    } else if ([
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.pageDown,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.channelDown,
    ].contains(key)) {
      _step(1);
    } else if ([
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.numpadEnter,
    ].contains(key)) {
      _drawer();
    } else if (key == LogicalKeyboardKey.keyF ||
        key == LogicalKeyboardKey.slash) {
      _drawer(search: true);
    } else if (key == LogicalKeyboardKey.mediaPlayPause) {
      stream.currentState?.toggle();
      _show();
    } else if (key == LogicalKeyboardKey.keyP && canFloat) {
      unawaited(toggleFloating());
    } else if (key == LogicalKeyboardKey.keyM) {
      setState(() => muted = !muted);
      _show();
    } else if (key == LogicalKeyboardKey.keyR) {
      stream.currentState?.select(0);
      _show();
    } else if (key == LogicalKeyboardKey.keyL) {
      if (channel.urls.isNotEmpty) {
        stream.currentState?.select(
          ((stream.currentState?.line ?? -1) + 1) % channel.urls.length,
        );
      }
      _show();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _drawer({bool search = false}) async {
    hide?.cancel();
    jump?.cancel();
    setState(() => digits = '');
    final selected = search
        ? await showDialog<Channel>(
            context: context,
            builder: (_) => SearchPanel(store: store),
          )
        : await showGeneralDialog<Channel>(
            context: context,
            barrierDismissible: true,
            barrierLabel: '关闭频道列表',
            transitionDuration: const Duration(milliseconds: 180),
            transitionBuilder: (_, a, _, child) => SlideTransition(
              position: Tween(
                begin: const Offset(-1, 0),
                end: Offset.zero,
              ).animate(a),
              child: child,
            ),
            pageBuilder: (_, _, _) => _Drawer(store, channel),
          );
    if (!mounted) return;
    if (selected != null) {
      _pick(selected);
    } else {
      focus.requestFocus();
      _show();
    }
  }

  Widget _infoChip(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.white10,
      border: Border.all(color: Colors.white24),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      text,
      style: const TextStyle(fontSize: 11, color: Colors.white70),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final current = stream.currentState;
    final time = DateTime.now().toUtc().add(const Duration(hours: 8));
    final info = store.settings['infoPosition'] ?? 'bl';
    final right = info.endsWith('r');
    final top = info.startsWith('t');
    final program = store.current(channel);
    final favorite = store.isFavorite(channel);
    final color = Theme.of(context).colorScheme.primary;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: _key,
        child: MouseRegion(
          onHover: (_) => _show(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              final now = DateTime.now();
              if (lastBackgroundTap != null &&
                  now.difference(lastBackgroundTap!) <
                      const Duration(milliseconds: 300)) {
                lastBackgroundTap = null;
                _drawer();
                return;
              }
              lastBackgroundTap = now;
              if (visible) {
                setState(() => visible = false);
              } else {
                _show();
              }
            },
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0).abs() > 160) {
                _step(d.primaryVelocity! < 0 ? 1 : -1);
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                LiveStream(
                  key: stream,
                  store: store,
                  channel: channel,
                  audible: !muted,
                  onChanged: () {
                    if (!mounted) return;
                    setState(() {
                      if (stream.currentState?.failed == true) visible = true;
                    });
                    _considerPrewarm();
                  },
                ),
                if (visible)
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black87,
                            Colors.transparent,
                            Colors.transparent,
                            Colors.black87,
                          ],
                          stops: [0, .33, .61, 1],
                        ),
                      ),
                    ),
                  ),
                if (visible)
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Stack(
                        children: [
                          Align(
                            alignment: Alignment.topCenter,
                            child: Row(
                              children: [
                                BackButton(
                                  onPressed: () => Navigator.maybePop(context),
                                ),
                                Expanded(
                                  child: Text(
                                    channel.name,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                if (store.settings['beijing'] == true)
                                  Text(
                                    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
                                    style: const TextStyle(fontSize: 16),
                                  ),
                                IconButton(
                                  tooltip: '收藏频道',
                                  onPressed: () {
                                    store.toggleFavorite(channel);
                                    setState(() {});
                                    _show();
                                  },
                                  icon: Icon(
                                    favorite
                                        ? Icons.favorite
                                        : Icons.favorite_border,
                                    color: favorite ? Colors.redAccent : null,
                                  ),
                                ),
                                if (canFloat)
                                  Tooltip(
                                    message: floating ? '退出画中画' : '画中画',
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: toggleFloating,
                                      child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Icon(
                                          floating
                                              ? Icons.picture_in_picture_alt
                                              : Icons
                                                    .picture_in_picture_alt_outlined,
                                        ),
                                      ),
                                    ),
                                  ),
                                IconButton(
                                  tooltip: '频道列表',
                                  onPressed: _drawer,
                                  icon: const Icon(Icons.format_list_bulleted),
                                ),
                              ],
                            ),
                          ),
                          Positioned(
                            left: right ? null : 22,
                            right: right ? 22 : null,
                            top: top ? 70 : null,
                            bottom: top ? null : 58,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(28),
                              child: BackdropFilter(
                                filter: ImageFilter.blur(
                                  sigmaX: 28,
                                  sigmaY: 28,
                                ),
                                child: Container(
                                  key: const ValueKey(
                                    'player-information-card',
                                  ),
                                  width:
                                      (MediaQuery.sizeOf(context).width * .46)
                                          .clamp(280.0, 560.0),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 20,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(28),
                                    border: Border.all(color: Colors.white24),
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Color(0x66ffffff),
                                        Color(0x33111118),
                                        Color(0x44ffffff),
                                      ],
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          if (channel.logo.isNotEmpty) ...[
                                            Container(
                                              width: 84,
                                              height: 52,
                                              decoration: BoxDecoration(
                                                color: Colors.white10,
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              child: Image.network(
                                                channel.logo,
                                                fit: BoxFit.contain,
                                                errorBuilder: (_, _, _) =>
                                                    const Icon(Icons.live_tv),
                                              ),
                                            ),
                                            const SizedBox(width: 16),
                                          ],
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  channel.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 21,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  channel.group,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    color: Colors.white60,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 12),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          _infoChip('直播'),
                                          if (channel.urls.isNotEmpty)
                                            _infoChip(
                                              Uri.tryParse(channel.urls.first)
                                                      ?.scheme
                                                      .toUpperCase() ??
                                                  '网络',
                                            ),
                                          if (current?.line != null &&
                                              current!.timings.containsKey(
                                                current.line,
                                              ))
                                            _infoChip(
                                              current.timings[current.line] ==
                                                      null
                                                  ? '线路探测失败'
                                                  : '线路探测 ${current.timings[current.line]}ms',
                                            ),
                                        ],
                                      ),
                                      const Padding(
                                        padding: EdgeInsets.symmetric(
                                          vertical: 12,
                                        ),
                                        child: Divider(
                                          height: 1,
                                          color: Colors.white24,
                                        ),
                                      ),
                                      if (program == null)
                                        const Text(
                                          '暂无该频道的节目单',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Colors.white54,
                                          ),
                                        )
                                      else ...[
                                        Row(
                                          children: [
                                            const Text(
                                              '直播中',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: Colors.white70,
                                              ),
                                            ),
                                            const Spacer(),
                                            Text(
                                              '${hm(store, program.start)} – ${hm(store, program.end)}',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Colors.white60,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          program.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        LinearProgressIndicator(
                                          value:
                                              (DateTime.now()
                                                          .difference(
                                                            program.start,
                                                          )
                                                          .inMilliseconds /
                                                      program.end
                                                          .difference(
                                                            program.start,
                                                          )
                                                          .inMilliseconds)
                                                  .clamp(0.0, 1.0),
                                          minHeight: 3,
                                        ),
                                        for (final next
                                            in store
                                                .guide(channel)
                                                .where(
                                                  (p) => p.start.isAfter(
                                                    DateTime.now(),
                                                  ),
                                                )
                                                .take(2))
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 5,
                                            ),
                                            child: Text(
                                              '${hm(store, next.start)}  ${next.title}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Colors.white70,
                                              ),
                                            ),
                                          ),
                                      ],
                                      if (channel.urls.isNotEmpty) ...[
                                        const SizedBox(height: 12),
                                        SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: Row(
                                            children: [
                                              for (
                                                var i = 0;
                                                i < channel.urls.length;
                                                i++
                                              )
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        right: 8,
                                                      ),
                                                  child: TextButton(
                                                    style: TextButton.styleFrom(
                                                      backgroundColor:
                                                          current?.line == i
                                                          ? color.withValues(
                                                              alpha: .35,
                                                            )
                                                          : Colors.white10,
                                                      foregroundColor:
                                                          Colors.white,
                                                    ),
                                                    onPressed: () {
                                                      current?.select(i);
                                                      _show();
                                                    },
                                                    child: Text(
                                                      '线路 ${i + 1}${current?.timings.containsKey(i) == true ? ' · ${current?.timings[i] == null ? '超时' : '${current?.timings[i]}ms'}' : ''}',
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                IconButton(
                                  tooltip: '上一台',
                                  onPressed: () => _step(-1),
                                  icon: const Icon(Icons.skip_previous_rounded),
                                ),
                                IconButton(
                                  tooltip: '播放或暂停',
                                  onPressed: () {
                                    current?.toggle();
                                    _show();
                                  },
                                  icon: Icon(
                                    current?.paused == true ||
                                            current?.failed == true
                                        ? Icons.play_arrow_rounded
                                        : Icons.pause_rounded,
                                  ),
                                ),
                                IconButton(
                                  tooltip: '下一台',
                                  onPressed: () => _step(1),
                                  icon: const Icon(Icons.skip_next_rounded),
                                ),
                                IconButton(
                                  tooltip: '静音',
                                  onPressed: () {
                                    setState(() => muted = !muted);
                                    _show();
                                  },
                                  icon: Icon(
                                    muted
                                        ? Icons.volume_off_outlined
                                        : Icons.volume_up_outlined,
                                  ),
                                ),
                                IconButton(
                                  tooltip: '重连',
                                  onPressed: () {
                                    current?.select(current.line ?? 0);
                                    _show();
                                  },
                                  icon: const Icon(Icons.refresh),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (digits.isNotEmpty)
                  Center(
                    child: Text(
                      digits,
                      style: const TextStyle(
                        fontSize: 64,
                        fontWeight: FontWeight.bold,
                        shadows: [Shadow(blurRadius: 12)],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Drawer extends StatefulWidget {
  const _Drawer(this.store, this.current);
  final TvStore store;
  final Channel current;
  @override
  State<_Drawer> createState() => _DrawerState();
}

class _DrawerState extends State<_Drawer> {
  late final channels = <String, Channel>{
    for (final c in [
      ...widget.store.favorites,
      ...widget.store.channels.where((c) => c.group == widget.current.group),
    ])
      c.name: c,
  }.values.take(80).toList();
  late int index = channels
      .indexWhere((c) => c.name == widget.current.name)
      .clamp(0, channels.isEmpty ? 0 : channels.length - 1);
  late final scroll = ScrollController(initialScrollOffset: index * 60.0);
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Widget panel({required Key key, required Widget child}) => ClipRRect(
    borderRadius: BorderRadius.circular(24),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
      child: Material(
        key: key,
        color: const Color(0xCC121216),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Colors.white12),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final now = DateTime.now();
    final selected = channels.isEmpty ? null : channels[index];
    final programmes = selected == null
        ? <Program>[]
        : widget.store.guide(selected);
    var current = programmes.indexWhere(
      (p) => !now.isBefore(p.start) && now.isBefore(p.end),
    );
    if (current < 0) current = programmes.indexWhere((p) => p.end.isAfter(now));
    if (current < 0 && programmes.isNotEmpty) current = programmes.length - 1;
    final shown = current < 0
        ? <Program>[]
        : programmes
              .skip((current - 4).clamp(0, programmes.length))
              .take(13)
              .toList();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            final k = event.logicalKey;
            if ([
              LogicalKeyboardKey.arrowLeft,
              LogicalKeyboardKey.backspace,
              LogicalKeyboardKey.escape,
            ].contains(k)) {
              Navigator.pop(context);
            } else if (channels.isEmpty) {
              return KeyEventResult.ignored;
            } else if ([
              LogicalKeyboardKey.enter,
              LogicalKeyboardKey.space,
              LogicalKeyboardKey.select,
              LogicalKeyboardKey.numpadEnter,
            ].contains(k)) {
              Navigator.pop(context, channels[index]);
            } else if ([
              LogicalKeyboardKey.arrowUp,
              LogicalKeyboardKey.pageUp,
              LogicalKeyboardKey.arrowDown,
              LogicalKeyboardKey.pageDown,
            ].contains(k)) {
              setState(
                () => index =
                    (index +
                            ([
                                  LogicalKeyboardKey.arrowUp,
                                  LogicalKeyboardKey.pageUp,
                                ].contains(k)
                                ? -1
                                : 1))
                        .clamp(0, channels.length - 1),
              );
              if (scroll.hasClients) {
                scroll.jumpTo(
                  (index * 60 - scroll.position.viewportDimension / 2 + 30)
                      .clamp(0.0, scroll.position.maxScrollExtent),
                );
              }
            } else {
              return KeyEventResult.ignored;
            }
            return KeyEventResult.handled;
          },
          child: LayoutBuilder(
            builder: (context, size) {
              final leftWidth = (size.maxWidth * .47).clamp(160.0, 360.0);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: leftWidth,
                    child: panel(
                      key: const ValueKey('channel-drawer'),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 22, 14, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 8),
                              child: Text(
                                '频道列表',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Expanded(
                              child: ListView.builder(
                                controller: scroll,
                                itemCount: channels.length,
                                itemExtent: 60,
                                itemBuilder: (context, i) {
                                  final c = channels[i];
                                  final playing = i == index;
                                  final no =
                                      widget.store.channels.indexWhere(
                                        (item) => item.name == c.name,
                                      ) +
                                      1;
                                  final thumb =
                                      c.urls.isNotEmpty &&
                                          widget.store.source.id == 'default'
                                      ? Uri.http('20.205.8.91', '/frame', {
                                          'u': c.urls.first,
                                        }).toString()
                                      : '';
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Material(
                                      color: playing
                                          ? accent.withValues(alpha: .22)
                                          : Colors.white.withValues(alpha: .05),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                        side: BorderSide(
                                          color: playing
                                              ? accent.withValues(alpha: .6)
                                              : Colors.white12,
                                        ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        onTap: () => Navigator.pop(context, c),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 8,
                                          ),
                                          child: Row(
                                            children: [
                                              ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                child: SizedBox(
                                                  width: 56,
                                                  height: 32,
                                                  child: thumb.isEmpty
                                                      ? const ColoredBox(
                                                          color: Color(
                                                            0xff111111,
                                                          ),
                                                        )
                                                      : Image.network(
                                                          thumb,
                                                          fit: BoxFit.cover,
                                                          errorBuilder: (_, _, _) =>
                                                              const ColoredBox(
                                                                color: Color(
                                                                  0xff111111,
                                                                ),
                                                              ),
                                                        ),
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      '$no  ${c.name}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: Colors.white,
                                                      ),
                                                    ),
                                                    Text(
                                                      '${widget.store.isFavorite(c) ? '已收藏 · ' : ''}${c.group}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 10,
                                                        color: Colors.white54,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: (size.maxWidth - leftWidth - 16).clamp(0.0, 420.0),
                    child: panel(
                      key: const ValueKey('drawer-epg-panel'),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              selected == null
                                  ? '节目单'
                                  : '${selected.name} · 节目单',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Expanded(
                              child: shown.isEmpty
                                  ? const Padding(
                                      padding: EdgeInsets.symmetric(
                                        vertical: 20,
                                      ),
                                      child: Text(
                                        '这个频道暂无节目单数据',
                                        style: TextStyle(
                                          color: Colors.white54,
                                          fontSize: 12,
                                        ),
                                      ),
                                    )
                                  : ListView.builder(
                                      itemCount: shown.length,
                                      itemBuilder: (context, i) {
                                        final p = shown[i];
                                        final live =
                                            !now.isBefore(p.start) &&
                                            now.isBefore(p.end);
                                        final past = !p.end.isAfter(now);
                                        return Opacity(
                                          opacity: past ? .45 : 1,
                                          child: Container(
                                            margin: const EdgeInsets.only(
                                              bottom: 8,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 13,
                                              vertical: 7,
                                            ),
                                            decoration: BoxDecoration(
                                              color: live
                                                  ? accent.withValues(
                                                      alpha: .18,
                                                    )
                                                  : Colors.white.withValues(
                                                      alpha: .04,
                                                    ),
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: Border.all(
                                                color: live
                                                    ? accent.withValues(
                                                        alpha: .5,
                                                      )
                                                    : Colors.white10,
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                Text(
                                                  '${hm(widget.store, p.start)} – ${hm(widget.store, p.end)}',
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: Colors.white60,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Text(
                                                    p.title,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                ),
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 2,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: live
                                                        ? accent
                                                        : Colors.white10,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          99,
                                                        ),
                                                  ),
                                                  child: Text(
                                                    live
                                                        ? '正在播'
                                                        : past
                                                        ? '已播'
                                                        : '未开始',
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Colors.white70,
                                                    ),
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
                        ),
                      ),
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

class MultiView extends StatefulWidget {
  const MultiView({super.key, required this.store});
  final TvStore store;
  @override
  State<MultiView> createState() => _MultiViewState();
}

class _MultiViewState extends State<MultiView> {
  int main = 0;
  final picks = <Channel>[];
  String? source;
  void _sync() {
    final store = widget.store;
    if (source != store.source.id) {
      picks.clear();
      source = store.source.id;
      main = 0;
    }
    final all = {for (final c in store.channels) c.name: c};
    picks.removeWhere((c) => !all.containsKey(c.name));
    for (var i = 0; i < picks.length; i++) {
      picks[i] = all[picks[i].name]!;
    }
    for (final c in store.favorites.followedBy(store.channels)) {
      if (picks.length == 4) break;
      if (!picks.any((item) => item.name == c.name)) picks.add(c);
    }
    if (main >= picks.length) main = 0;
  }

  void _next(int i) {
    final all = widget.store.channels;
    final n = stepIndex(
      all.indexWhere((c) => c.name == picks[i].name),
      1,
      all.length,
    );
    if (n != null) setState(() => picks[i] = all[n]);
  }

  @override
  Widget build(BuildContext context) {
    // Release all four native decoders while another route owns the screen.
    if (ModalRoute.isCurrentOf(context) == false) {
      return const SizedBox.shrink();
    }
    _sync();
    if (picks.isEmpty) return const Center(child: Text('还没有可播放的频道'));
    final accent = Theme.of(context).colorScheme.primary;
    return LayoutBuilder(
      builder: (context, size) {
        final narrow = size.maxWidth < 560;
        final columns = narrow ? 1 : 2;
        final extent = narrow
            ? size.maxWidth * 9 / 16
            : (size.maxHeight.isFinite
                      ? (size.maxHeight - 10) / 2
                      : size.maxWidth * 9 / 32)
                  .clamp(150.0, double.infinity);
        return GridView.builder(
          itemCount: picks.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: extent,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemBuilder: (context, i) {
            final c = picks[i];
            final active = main == i;
            return Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(14),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  width: 2,
                  color: active ? accent : Colors.white12,
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => main = i),
                    child: LiveStream(
                      key: ValueKey((source, c.name, c.urls.join('|'))),
                      store: widget.store,
                      channel: c,
                      multi: true,
                      audible: active,
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: ColoredBox(
                      color: Colors.black54,
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => setState(() => main = i),
                            tooltip: active ? '主音轨' : '设为主音轨',
                            icon: Icon(
                              active ? Icons.volume_up : Icons.volume_off,
                              color: active ? accent : Colors.white70,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              c.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => _next(i),
                            child: const Text('换台'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
