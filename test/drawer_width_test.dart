import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_show/playback.dart';
import 'package:tv_show/store.dart';

class GuideStore extends TvStore {
  @override
  List<Program> guide(Channel channel) {
    if (channel.name == '空节目') return [];
    final now = DateTime.now();
    return [
      Program(
        start: now.subtract(const Duration(minutes: 5)),
        end: now.add(const Duration(minutes: 30)),
        title: '正在直播',
      ),
    ];
  }
}

void main() {
  testWidgets(
    'programme panel keeps its width when schedule availability changes',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final store = GuideStore()
        ..channels = [
          const Channel(name: '空节目', group: '综合', logo: '', urls: []),
          const Channel(name: '有节目', group: '综合', logo: '', urls: []),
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
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('drawer-epg-panel'));
      expect(tester.getSize(panel).width, 420);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.text('正在直播'), findsOneWidget);
      expect(tester.getSize(panel).width, 420);
    },
  );
}
