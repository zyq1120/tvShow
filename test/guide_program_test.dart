import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_show/guide.dart';
import 'package:tv_show/store.dart';

class GuideFixture extends TvStore {
  late final Program upcoming = Program(
    start: DateTime.now().add(const Duration(minutes: 30)),
    end: DateTime.now().add(const Duration(minutes: 60)),
    title: '晚间节目',
  );
  @override
  List<Program> guide(Channel channel) => [upcoming];
}

void main() {
  testWidgets(
    'future programme offers separate reminder and playback actions',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final store = GuideFixture()
        ..channels = [
          const Channel(name: '综合台', group: '综合', logo: '', urls: []),
        ];
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: GuideView(store: store)),
        ),
      );
      await tester.pump();
      expect(find.text('预约'), findsOneWidget);
      await tester.tap(find.text('预约'));
      await tester.pump();
      expect(store.reminded(store.channels.first, store.upcoming), isTrue);
      expect(find.text('已预约'), findsOneWidget);
      await tester.tap(find.text('晚间节目'));
      await tester.pumpAndSettle();
      expect(find.text('暂无线路'), findsOneWidget);
    },
  );
}
