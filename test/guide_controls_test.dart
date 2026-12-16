import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tv_show/guide.dart';
import 'package:tv_show/store.dart';

void main() {
  testWidgets('guide tools remain usable without programme data on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = TvStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GuideView(store: store)),
      ),
    );
    await tester.tap(find.text('9 小时'));
    await tester.pump();
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '9 小时'))
          .selected,
      isTrue,
    );
    await tester.enterText(find.byType(TextField), 'CCTV');
    await tester.pump();
    expect(find.text('没有匹配的频道或节目单'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
