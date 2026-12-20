import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tv_show/channel_logo.dart';

void main() {
  testWidgets('logo tries the next candidate after an image error', (
    tester,
  ) async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChannelLogo(
            urls: const ['bad', 'good'],
            placeholder: const Text('无台标'),
            imageProvider: (url) =>
                MemoryImage(url == 'bad' ? Uint8List.fromList([0, 1]) : png),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('channel-logo-good')), findsOneWidget);
    expect(find.text('无台标'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
