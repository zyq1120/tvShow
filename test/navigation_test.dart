import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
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
  testWidgets('search uses arrow keys and enter to select a channel', (
    tester,
  ) async {
    final store = library();
    addTearDown(store.dispose);
    Channel? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await showDialog<Channel>(
                context: context,
                builder: (_) => SearchPanel(store: store),
              );
            },
            child: const Text('搜索'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected?.name, 'CCTV-2');
  });
}
