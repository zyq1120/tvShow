import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'store.dart';
import 'playback.dart';
import 'settings.dart';
import 'channels.dart';
import 'guide.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final store = TvStore();
  runApp(TvApp(store: store));
  unawaited(store.init());
}

class TvApp extends StatelessWidget {
  const TvApp({super.key, required this.store});
  final TvStore store;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final classic = store.settings['theme'] == 'smartisan';
      final color = classic ? const Color(0xffc93b2b) : const Color(0xff0a84ff);
      return MaterialApp(
        title: 'APTV',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: classic
              ? const Color(0xff242426)
              : Colors.black,
          colorScheme: ColorScheme.fromSeed(
            seedColor: color,
            brightness: Brightness.dark,
          ).copyWith(primary: color, onPrimary: Colors.white),
          focusColor: color.withValues(alpha: .45),
          splashFactory: NoSplash.splashFactory,
        ),
        home: Home(store: store),
      );
    },
  );
}

const tabs = ['正在播放', '我的收藏', '多屏', '节目表', '设置'];

class Home extends StatefulWidget {
  const Home({super.key, required this.store});
  final TvStore store;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  TvStore get store => widget.store;
  int tab = 0;
  final grid = GlobalKey<ChannelGridState>();
  String digits = '';
  Timer? digitTimer;
  bool started = false;
  String? group;
  @override
  void initState() {
    super.initState();
    store.onReminder = (c, p) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('《${p.title}》开始了 · ${c.name}'),
          duration: const Duration(seconds: 12),
          action: SnackBarAction(
            label: '切台',
            onPressed: () => tuneOrPlay(context, store, c),
          ),
        ),
      );
    };
  }

  @override
  void dispose() {
    digitTimer?.cancel();
    store.onReminder = null;
    stopWarmup();
    super.dispose();
  }

  void select(int i) {
    if (tab == i) {
      grid.currentState?.jump(0);
      return;
    }
    if (tab == 1) stopWarmup();
    setState(() {
      tab = i;
      group = null;
    });
    if (i == 1 &&
        store.settings['prewarmFavs'] == true &&
        store.favorites.isNotEmpty) {
      warmup(store.favorites.first);
    }
  }

  void search() async {
    final c = await showDialog<Channel>(
      context: context,
      builder: (_) => SearchPanel(store: store),
    );
    if (mounted && c != null) playChannel(context, store, c);
  }

  void jumpNumber() {
    digitTimer?.cancel();
    final n = int.tryParse(digits) ?? 0;
    setState(() => digits = '');
    if (n > 0 && n <= store.channels.length) {
      playChannel(context, store, store.channels[n - 1]);
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有这个频道号')));
    }
  }

  KeyEventResult handleKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent ||
        ModalRoute.of(context)?.isCurrent != true ||
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null) {
      return KeyEventResult.ignored;
    }
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.slash || key == LogicalKeyboardKey.keyF) {
      search();
    } else if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack) {
      select(0);
    } else if (key == LogicalKeyboardKey.enter && digits.isNotEmpty) {
      jumpNumber();
    } else if (HardwareKeyboard.instance.isShiftPressed &&
        (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      grid.currentState?.relative(
        key == LogicalKeyboardKey.arrowRight ? 1 : -1,
      );
    } else if (RegExp(r'^[0-9]$').hasMatch(e.character ?? key.keyLabel)) {
      final ch = e.character ?? key.keyLabel;
      setState(
        () => digits = (digits.length >= 4 ? '' : digits) + ch,
      );
      digitTimer?.cancel();
      digitTimer = Timer(const Duration(milliseconds: 1050), jumpNumber);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (!started && store.channels.isNotEmpty) {
      started = true;
      final name = store.settings['defaultChannel'];
      final target = store.channels.where((c) => c.name == name).firstOrNull;
      if (target != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) playChannel(context, store, target);
        });
      }
    }
    final w = MediaQuery.sizeOf(context).width;
    final compact = w < 1030;
    final inset = w < 680
        ? 12.0
        : compact
        ? 22.0
        : 50.0;
    final nav = Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 20, vertical: 7),
      decoration: pill(const Color(0xdd141418)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < tabs.length; i++)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 5),
              child: TextButton(
                autofocus: i == 0,
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 10 : 16,
                    vertical: 7,
                  ),
                  foregroundColor: i == tab ? Colors.white : Colors.white60,
                  backgroundColor: i == tab
                      ? Theme.of(context).colorScheme.primary
                      : Colors.transparent,
                ),
                onPressed: () => select(i),
                child: Text(
                  tabs[i],
                  style: TextStyle(fontSize: compact ? 13 : 15),
                ),
              ),
            ),
        ],
      ),
    );
    final status = Row(
      children: [
        Expanded(
          child: GestureDetector(
            onDoubleTap: () => grid.currentState?.jump(0),
            child: Text(
              tab == 0
                  ? group ?? store.channels.firstOrNull?.group ?? 'APTV 直播'
                  : tabs[tab],
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ),
        if (w > 460)
          badge(
            '${tab == 1 ? store.favorites.length : store.channels.length} 个频道',
          ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (w > 520)
          badge(
            store.latency == null ? '待同步' : '●  ${store.latency}ms',
            color: store.latency == null
                ? Colors.white54
                : const Color(0xff34c759),
          ),
        IconButton(
          tooltip: '搜索',
          onPressed: search,
          icon: const Icon(Icons.search, size: 21),
        ),
        DecoratedBox(
          decoration: pill(Colors.white10),
          child: TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              minimumSize: const Size(74, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: store.loading ? null : store.sync,
            icon: const Icon(Icons.sync, size: 16),
            label: Text(store.loading ? '同步中' : '同步'),
          ),
        ),
      ],
    );
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) select(0);
      },
      child: Scaffold(
        body: Focus(
          onKeyEvent: handleKey,
          child: SafeArea(
            child: Stack(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    inset,
                    compact ? 6 : 28,
                    inset,
                    8,
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 205,
                                ),
                                child: status,
                              ),
                            ),
                          ),
                          if (!compact) nav,
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: FittedBox(child: actions),
                            ),
                          ),
                        ],
                      ),
                      if (compact) FittedBox(child: nav),
                      const SizedBox(height: 14),
                      if (store.error != null && tab == 0)
                        Text(
                          store.error!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.amber),
                        ),
                      Expanded(
                        child: switch (tab) {
                          2 => MultiView(store: store),
                          3 => GuideView(store: store),
                          4 => SettingsView(store: store),
                          _ => ChannelGrid(
                            key: grid,
                            store: store,
                            favorites: tab == 1,
                            onSettings: () => select(4),
                            onGroup: (g) {
                              if (mounted && tab == 0 && group != g) {
                                setState(() => group = g);
                              }
                            },
                          ),
                        },
                      ),
                    ],
                  ),
                ),
                if (digits.isNotEmpty)
                  Positioned(
                    right: 35,
                    top: 80,
                    child: badge(digits, size: 36),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

BoxDecoration pill(Color color) => BoxDecoration(
  color: color,
  borderRadius: BorderRadius.circular(99),
  border: Border.all(color: Colors.white12),
);
Widget badge(String label, {Color color = Colors.white60, double size = 11}) =>
    Container(
      decoration: pill(const Color(0x991d1d21)),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      child: Text(
        label,
        style: TextStyle(fontSize: size, color: color),
      ),
    );
