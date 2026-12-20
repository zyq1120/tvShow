import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_show/store.dart';

import 'routing.dart';
import 'policy.dart';

class _Session {
  _Session(this.url, bool hardware) {
    controller = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        hwdec: hardware ? null : 'no',
      ),
    );
  }
  final String url;
  final player = Player();
  late final VideoController controller;
  bool closed = false;
  bool prepared = false;
  void close() {
    if (closed) return;
    closed = true;
    unawaited(player.dispose());
  }
}

_Session? _warm;
Timer? _expiry;
bool isPrewarmed(Channel channel) =>
    channel.urls.isNotEmpty &&
    _warm?.url == channel.urls.first &&
    _warm?.prepared == true;
void stopWarmup() {
  _expiry?.cancel();
  _warm?.close();
  _warm = null;
}

/// Never keep multiple speculative decoders alive.
void warmup(Channel c) {
  if (c.urls.isEmpty || _warm?.url == c.urls.first) return;
  stopWarmup();
  final candidate = _warm = _Session(c.urls.first, true);
  _expiry = Timer(const Duration(seconds: 30), stopWarmup);
  () async {
    try {
      await candidate.player.setVolume(0);
      if (!identical(candidate, _warm)) return;
      await candidate.player.open(Media(candidate.url), play: false);
      if (identical(candidate, _warm) && !candidate.closed) {
        candidate.prepared = true;
      }
    } catch (_) {
      if (identical(candidate, _warm)) stopWarmup();
    }
  }();
}

class LiveStream extends StatefulWidget {
  const LiveStream({
    super.key,
    required this.store,
    required this.channel,
    this.audible = true,
    this.multi = false,
    this.onChanged,
  });
  final TvStore store;
  final Channel channel;
  final bool audible, multi;
  final VoidCallback? onChanged;
  @override
  State<LiveStream> createState() => LiveStreamState();
}

class LiveStreamState extends State<LiveStream> {
  late LineOrder order;
  int? line;
  bool failed = false, ready = false;
  _Session? _session;
  Timer? watchdog, stabilityTimer;
  late AdaptiveBuffer adaptive;
  LineHealth health = LineHealth();
  Stopwatch? firstFrame;
  bool stalled = false;
  StreamSubscription<Duration>? position;
  StreamSubscription<bool>? buffering, completed;
  SharedPreferences? prefs;
  final probes = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  late final String keyPrefix =
      'play.${widget.store.source.id}.${widget.channel.name}';
  Map<String, dynamic> get settings => widget.store.settings;
  List<String> get urls => widget.channel.urls;
  Map<int, int?> get timings => order.latencies;
  bool get paused => ready && !(_session?.player.state.playing ?? false);
  bool get networkBuffering => _session?.player.state.buffering ?? true;
  @override
  void initState() {
    super.initState();
    order = LineOrder(0, 0, false);
    adaptive = AdaptiveBuffer((settings['buffer'] as num?) ?? 2);
    _init();
  }

  Future<void> _init() async {
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    if (!mounted || _session != null) return;
    health = LineHealth.decode(prefs?.getString('$keyPrefix.health'));
    final saved = prefs?.getInt('$keyPrefix.line') ?? 0;
    select(
      settings['autoLine'] == false
          ? saved
          : health.preferred(urls, saved, DateTime.now()),
    );
    if (!widget.multi && urls.length > 1) {
      for (var i = 0; i < urls.length; i++) {
        unawaited(_probe(i));
      }
    }
  }

  Future<void> _probe(int i) async {
    final uri = Uri.tryParse(urls[i]);
    if (uri == null || !['http', 'https'].contains(uri.scheme)) return;
    final clock = Stopwatch()..start();
    int? ms;
    try {
      final request = await probes
          .getUrl(uri)
          .timeout(const Duration(seconds: 4));
      final response = await request.close().timeout(
        const Duration(seconds: 4),
      );
      if (response.statusCode < 400) ms = clock.elapsedMilliseconds;
      await response.listen((_) {}).cancel();
    } catch (_) {}
    if (!mounted) return;
    order.latencies[i] = ms;
    if (ms == null &&
        !ready &&
        line == i &&
        settings['autoLine'] != false &&
        urls.length > 1) {
      _advance();
    } else {
      widget.onChanged?.call();
    }
  }

  void select(int index) {
    final times = Map<int, int?>.of(timings);
    order = LineOrder(urls.length, index, settings['autoLine'] != false);
    order.latencies.addAll(times);
    _advance(recordFailure: false);
  }

  void _release() {
    watchdog?.cancel();
    stabilityTimer?.cancel();
    stalled = false;
    position?.cancel();
    buffering?.cancel();
    completed?.cancel();
    _session?.close();
    _session = null;
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  void _advance({bool recordFailure = true}) {
    if (recordFailure &&
        line != null &&
        (!ready || stalled) &&
        line! < urls.length) {
      health.failure(urls[line!], DateTime.now());
      if (prefs != null) {
        unawaited(prefs!.setString('$keyPrefix.health', health.encode()));
      }
    }
    _release();
    ready = false;
    line = order.next();
    failed = line == null;
    if (failed) {
      _refresh();
      return;
    }
    final url = urls[line!];
    firstFrame = Stopwatch()..start();
    final hw = settings['hwDecode'] != '软解';
    final reuse =
        _warm?.url == url &&
        _warm?.prepared == true &&
        hw &&
        (settings['dns'] ?? '') == '';
    if (reuse) {
      _session = _warm;
      _warm = null;
    } else {
      _session = _Session(url, hw);
    }
    stopWarmup();
    _refresh();
    final active = _session!;
    _guard(active);
    unawaited(_start(active, reuse));
  }

  void _guard(_Session active) {
    watchdog?.cancel();
    watchdog = Timer(Duration(seconds: ready ? 14 : 10), () {
      if (active == _session) _advance();
    });
  }

  Future<void> _start(_Session active, bool reuse) async {
    final player = active.player;
    try {
      final native = player.platform;
      if (native is NativePlayer) {
        final low = settings['lowLatency'] == true;
        final buffer = low
            ? adaptive.seconds
            : (adaptive.seconds * 3).clamp(0.5, 30.0);
        await native.setProperty('cache-secs', '$buffer');
        if (active.closed) return;
        await native.setProperty('demuxer-readahead-secs', '$buffer');
        if (active.closed) return;
        final dns = settings['dns']?.toString() ?? '';
        if (InternetAddress.tryParse(dns) != null) {
          await native.setProperty('demuxer-lavf-o', 'dns_servers=$dns');
        }
      }
      if (active.closed) return;
      await player.setVolume(widget.audible ? 100 : 0);
      if (active.closed) return;
      if (reuse) {
        if (player.state.playlist.medias.isEmpty) {
          await player.open(Media(active.url));
        } else {
          await player.play();
        }
      } else {
        await player.open(Media(active.url));
      }
      if (active.closed) return;
      completed = player.stream.completed.listen((done) {
        if (!done || active.closed) return;
        if (!ready || player.state.duration == Duration.zero) {
          _advance();
        } else {
          prefs?.remove('$keyPrefix.pos');
          _refresh();
        }
      });
      if (player.state.completed) {
        _advance();
        return;
      }
      await active.controller.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 11),
      );
      if (active.closed) return;
      watchdog?.cancel();
      ready = true;
      health.success(
        active.url,
        firstFrame?.elapsedMilliseconds ?? 4000,
        DateTime.now(),
      );
      if (prefs != null) {
        unawaited(prefs!.setString('$keyPrefix.health', health.encode()));
      }
      prefs?.setInt('$keyPrefix.line', line!);
      _refresh();
      buffering = player.stream.buffering.listen((waiting) {
        if (active.closed) return;
        if (waiting) {
          if (!stalled) {
            stalled = true;
            health.stall(active.url);
            if (prefs != null) {
              unawaited(prefs!.setString('$keyPrefix.health', health.encode()));
            }
            adaptive.stall();
            _applyAdaptive(active);
          }
          _guard(active);
        } else {
          stalled = false;
          watchdog?.cancel();
        }
        _refresh();
      });
      stabilityTimer = Timer.periodic(const Duration(seconds: 60), (_) {
        if (!active.closed && !stalled && active.player.state.playing) {
          adaptive.stable();
          _applyAdaptive(active);
        }
      });
      if (widget.multi || settings['resume'] != true) return;
      final saved = prefs?.getInt('$keyPrefix.pos') ?? 0;
      if (saved > 5 && saved < player.state.duration.inSeconds - 5) {
        await player.seek(Duration(seconds: saved));
      }
      if (active.closed) return;
      var previous = -1;
      position = player.stream.position.listen((pos) {
        if (active.closed || player.state.duration.inSeconds < 10) return;
        final seconds = pos.inSeconds;
        if (seconds ~/ 5 == previous) return;
        previous = seconds ~/ 5;
        prefs?.setInt('$keyPrefix.pos', seconds);
      });
    } catch (_) {
      if (!active.closed) _advance();
    }
  }

  void _applyAdaptive(_Session active) {
    final native = active.player.platform;
    if (native is NativePlayer) {
      final value = settings['lowLatency'] == true
          ? adaptive.seconds
          : (adaptive.seconds * 3).clamp(0.5, 30.0);
      unawaited(native.setProperty('cache-secs', '$value').catchError((_) {}));
      unawaited(
        native
            .setProperty('demuxer-readahead-secs', '$value')
            .catchError((_) {}),
      );
    }
  }

  @override
  void didUpdateWidget(LiveStream oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.audible != oldWidget.audible) {
      _session?.player.setVolume(widget.audible ? 100 : 0);
    }
  }

  Future<void> toggle() async {
    if (failed) {
      select(0);
      return;
    }
    final current = _session;
    if (current == null || !ready) return;
    await current.player.playOrPause();
    if (!current.closed) _refresh();
  }

  @override
  void dispose() {
    probes.close(force: true);
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aspect = settings['aspect'];
    final ratio = switch (aspect) {
      '16:9' => 16 / 9,
      '4:3' => 4 / 3,
      _ => null,
    };
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_session != null)
            Video(
              key: ObjectKey(_session),
              controller: _session!.controller,
              controls: NoVideoControls,
              resumeUponEnteringForegroundMode: true,
              aspectRatio: ratio,
              fit: aspect == '全屏拉伸' ? BoxFit.fill : BoxFit.contain,
            ),
          if (failed)
            Center(
              child: TextButton.icon(
                onPressed: urls.isEmpty ? null : () => select(0),
                icon: const Icon(Icons.refresh),
                label: Text(urls.isEmpty ? '暂无线路' : '连接失败 · 重试'),
              ),
            ),
          if (!failed && (!ready || _session?.player.state.buffering == true))
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    ready ? '正在缓冲' : '连接线路 ${(line ?? 0) + 1} / ${urls.length}',
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
