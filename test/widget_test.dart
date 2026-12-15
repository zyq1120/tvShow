import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tv_show/main.dart';
import 'package:tv_show/store.dart';

void main() {
  for (final width in [375.0, 1280.0]) {
    testWidgets('Navigation, favorites and search at $width', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = TvStore();
      await tester.pumpWidget(TvApp(store: store));
      await tester.tap(find.text('我的收藏'));
      await tester.pumpAndSettle();
      expect(find.textContaining('还没有收藏频道'), findsOneWidget);
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), '无此频道');
      await tester.pump();
      expect(find.text('没有匹配的频道或节目'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    });
  }
}
