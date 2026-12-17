import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_show/playback.dart';
import 'package:tv_show/store.dart';

void main() {
  testWidgets(
    'player information card shows channel group and empty programme state',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = TvStore()
        ..channels = [
          const Channel(name: '测试频道', group: '综合频道', logo: '', urls: []),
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
      expect(
        find.byKey(const ValueKey('player-information-card')),
        findsOneWidget,
      );
      expect(find.text('综合频道'), findsOneWidget);
      expect(find.text('暂无该频道的节目单'), findsOneWidget);
    },
  );
}
