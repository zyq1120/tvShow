import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_show/playback.dart';
import 'package:tv_show/player/stream.dart';
import 'package:tv_show/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets('real decoder first frame and channel switch over throttled HTTP', (
    tester,
  ) async {
    const fixture = String.fromEnvironment(
      'APTV_WEAK_FIXTURE',
      defaultValue: '/tmp/aptv-weaknet.mp4',
    );
    final bytes = await File(fixture).readAsBytes();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var failedRequests = 0;
    server.listen((request) async {
      try {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (request.uri.path == '/bad.mp4') {
          failedRequests++;
          request.response.statusCode = HttpStatus.serviceUnavailable;
          await request.response.close();
          return;
        }
        final range = RegExp(r'bytes=(\d+)-(\d*)')
            .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
        final start = range == null
            ? 0
            : int.parse(range[1]!).clamp(0, bytes.length - 1);
        final end = range == null || range[2]!.isEmpty
            ? bytes.length - 1
            : int.parse(range[2]!).clamp(start, bytes.length - 1);
        request.response.statusCode = range == null
            ? HttpStatus.ok
            : HttpStatus.partialContent;
        request.response.headers.contentType = ContentType('video', 'mp4');
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        if (range != null) {
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${bytes.length}',
          );
        }
        request.response.contentLength = end - start + 1;
        if (request.method != 'HEAD') {
          for (var i = start; i <= end; i += 2048) {
            request.response.add(bytes.sublist(i, math.min(i + 2048, end + 1)));
            await request.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
        await request.response.close();
      } catch (_) {
        /* The player may cancel a connection during a switch. */
      }
    });
    addTearDown(() => server.close(force: true));
    final prefix = '__aptv_benchmark_${server.port}';
    addTearDown(() async {
      final preferences = await SharedPreferences.getInstance();
      for (final key in preferences.getKeys().where(
        (key) => key.startsWith('play.default.$prefix'),
      )) {
        await preferences.remove(key);
      }
    });
    final store = TvStore()
      ..channels = [
        for (var i = 0; i < 2; i++)
          Channel(
            name: '${prefix}_$i',
            group: '测试',
            logo: '',
            urls: ['http://127.0.0.1:${server.port}/$i.mp4'],
          ),
      ];
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  playChannel(context, store, store.channels.first),
              child: const Text('播放测试'),
            ),
          ),
        ),
      ),
    );
    Future<int> waitForFrame(Stopwatch watch, String channelName) async {
      while (watch.elapsed < const Duration(seconds: 35)) {
        await tester.pump(const Duration(milliseconds: 100));
        final stream = find.byType(LiveStream);
        if (stream.evaluate().isNotEmpty &&
            tester.widget<LiveStream>(stream).channel.name == channelName &&
            tester.state<LiveStreamState>(stream).ready) {
          return watch.elapsedMilliseconds;
        }
      }
      fail('Timed out waiting for video first frame');
    }

    final first = Stopwatch()..start();
    await tester.tap(find.text('播放测试'));
    final firstMs = await waitForFrame(first, '${prefix}_0');
    final warmupClock = Stopwatch()..start();
    while (!isPrewarmed(store.channels[1]) &&
        warmupClock.elapsed < const Duration(seconds: 12)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      isPrewarmed(store.channels[1]),
      isTrue,
      reason: 'Neighbour prewarm did not complete',
    );
    final switching = Stopwatch()..start();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final switchMs = await waitForFrame(switching, '${prefix}_1');
    stopWarmup();
    final coldSwitch = Stopwatch()..start();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    final coldSwitchMs = await waitForFrame(coldSwitch, '${prefix}_0');
    final failureName = '${prefix}_failure';
    final failureChannel = Channel(
      name: failureName,
      group: '测试',
      logo: '',
      urls: [
        'http://127.0.0.1:${server.port}/bad.mp4',
        'http://127.0.0.1:${server.port}/good.mp4',
      ],
    );
    store.channels = [failureChannel];
    final fallback = Stopwatch()..start();
    final homeContext = tester.element(find.text('播放测试', skipOffstage: false));
    tuneOrPlay(homeContext, store, failureChannel);
    await tester.pump();
    final fallbackMs = await waitForFrame(fallback, failureName);
    expect(failedRequests, greaterThan(0));
    expect(fallbackMs, lessThan(8000));
    expect(tester.state<LiveStreamState>(find.byType(LiveStream)).line, 1);
    // ignore: avoid_print
    print(
      'WEAK_NETWORK_BENCH latency=300ms throughput=~160kbps first_frame_ms=$firstMs warm_switch_ms=$switchMs cold_switch_ms=$coldSwitchMs failed_line_fallback_ms=$fallbackMs',
    );
    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 2)));
}
