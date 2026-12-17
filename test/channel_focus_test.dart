import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tv_show/channels.dart';
import 'package:tv_show/store.dart';

void main() {
  testWidgets(
    'hover draws rounded focus border above the preview and removes it on exit',
    (tester) async {
      final store = TvStore();
      addTearDown(store.dispose);
      const channel = Channel(
        name: '测试',
        group: '综合',
        logo: '',
        urls: ['https://example.com/live'],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 200,
                child: ChannelCard(store: store, channel: channel, number: 1),
              ),
            ),
          ),
        ),
      );
      final card = find.byType(AnimatedContainer);
      BoxDecoration overlay() =>
          tester.widget<AnimatedContainer>(card).foregroundDecoration!
              as BoxDecoration;
      expect((overlay().border! as Border).top.width, 1);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(0, 0));
      await mouse.moveTo(tester.getCenter(find.byType(ChannelCard)));
      await tester.pumpAndSettle();
      expect((overlay().border! as Border).top.width, 2);
      expect(overlay().borderRadius, BorderRadius.circular(20));
      await mouse.moveTo(const Offset(0, 0));
      await tester.pumpAndSettle();
      expect((overlay().border! as Border).top.width, 1);
      await mouse.removePointer();
    },
  );
}
