import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_show/playback.dart';
import 'package:tv_show/store.dart';

void main() {
  testWidgets(
    'remote selects channels and backs out of drawer before leaving playback',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = TvStore()
        ..channels = [
          for (final name in ['央视', '卫视'])
            Channel(name: name, group: '电视', logo: '', urls: []),
        ];
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  playChannel(context, store, store.channels.first),
              child: const Text('播放'),
            ),
          ),
        ),
      );
      final home = tester.element(find.text('播放'));
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(find.text('暂无线路'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.text('卫视'), findsNWidgets(2));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('频道列表'), findsOneWidget);
      expect(find.byKey(const ValueKey('drawer-epg-panel')), findsOneWidget);
      expect(find.text('卫视 · 节目单'), findsOneWidget);
      final drawer = tester.widget<Material>(
        find.byKey(const ValueKey('channel-drawer')),
      );
      expect(
        (drawer.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(24),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('频道列表'), findsNothing);
      for (final key in [LogicalKeyboardKey.keyF, LogicalKeyboardKey.slash]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '央视');
        await tester.pumpAndSettle();
        await tester.tap(find.text('央视').last);
        await tester.pumpAndSettle();
        expect(find.text('央视'), findsNWidgets(2));
        tuneOrPlay(home, store, store.channels.last);
        await tester.pumpAndSettle();
        expect(find.text('卫视'), findsNWidgets(2));
        expect(find.text('暂无线路', skipOffstage: false), findsOneWidget);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('播放'), findsOneWidget);
    },
  );

  testWidgets(
    'four screens share one audio track and release on full-screen playback',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = TvStore()
        ..channels = [
          for (var i = 0; i < 5; i++)
            Channel(name: '频道$i', group: '电视', logo: '', urls: []),
        ];
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MultiView(store: store)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('暂无线路'), findsNWidgets(4));
      await tester.tap(find.byTooltip('设为主音轨').first);
      await tester.pump();
      expect(find.byTooltip('主音轨'), findsOneWidget);
      final context = tester.element(find.byType(MultiView));
      playChannel(context, store, store.channels.last);
      await tester.pumpAndSettle();
      expect(find.text('暂无线路', skipOffstage: false), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('暂无线路'), findsNWidgets(4));
    },
  );
}
