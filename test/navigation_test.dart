import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tv_show/guide.dart';
import 'package:tv_show/store.dart';
import 'package:tv_show/main.dart';

void main() {
  TvStore library() => TvStore()
    ..channels = [
      for (final (i, name) in ['CCTV-2', '新闻', '体育'].indexed)
        Channel(
          name: name,
          group: '分组$i',
          logo: '',
          urls: ['https://example.com/live'],
        ),
    ];
  testWidgets('Exact channel number precedes partial name matches', (
    tester,
  ) async {
    final store = library();
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(home: SearchPanel(store: store)));
    await tester.enterText(find.byType(TextField), '2');
    await tester.pump();
    expect(
      tester.getTopLeft(find.text('新闻')).dy,
      lessThan(tester.getTopLeft(find.text('CCTV-2')).dy),
    );
  });
  testWidgets('Short last group remains selected after jump', (tester) async {
    final store = library();
    addTearDown(store.dispose);
    await tester.pumpWidget(TvApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分组2').first);
    await tester.pumpAndSettle();
    expect(find.text('分组2'), findsNWidgets(3));
  });
}
