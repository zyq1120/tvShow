import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_show/settings.dart';
import 'package:tv_show/store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('narrow settings and subscription form fit a phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final store = TvStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsView(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('手动添加'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });
  testWidgets('theme selector applies the chosen prototype style', (
    tester,
  ) async {
    final store = TvStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsView(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('setting-segment-theme')), findsOneWidget);
    await tester.ensureVisible(find.text('锤子 UI'));
    await tester.tap(find.text('锤子 UI'));
    await tester.pumpAndSettle();
    expect(store.settings['theme'], 'smartisan');
    await tester.tap(find.text('苹果 UI'));
    await tester.pumpAndSettle();
    expect(store.settings['theme'], 'apple');
  });
  testWidgets('subscription switches enable or disable sources independently', (
    tester,
  ) async {
    final store = TvStore(
      client: MockClient(
        (request) async => request.url.path.endsWith('.xml')
            ? http.Response('', 503)
            : http.Response(
                '#EXTM3U\n#EXTINF:-1,Test\nhttps://example.org/live\n',
                200,
              ),
      ),
    );
    addTearDown(store.dispose);
    await tester.runAsync(
      () => store.addSource('第二源', 'https://example.org/second', ''),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsView(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(store.enabledSources.length, 2);
    await tester.ensureVisible(find.byTooltip('停用 第二源'));
    await tester.tap(find.byTooltip('停用 第二源'));
    await tester.pumpAndSettle();
    expect(store.enabledSources.map((s) => s.name), isNot(contains('第二源')));
    expect(store.enabledSources.length, 1);
    await tester.tap(find.byTooltip('启用 第二源'));
    await tester.pumpAndSettle();
    expect(store.enabledSources.length, 2);
  });
}
