import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_show/settings/pairing.dart';
import 'package:http/http.dart' as http;

void main() {
  test(
    'pairing rejects wrong tokens and bad sources, accepts only one submission',
    () async {
      final server = await Pairing.open(address: InternetAddress.loopbackIPv4);
      addTearDown(server.close);
      final link = server.link;
      expect((await http.get(link.replace(path: '/other'))).statusCode, 404);
      expect((await http.get(link)).body, contains('M3U'));
      expect(
        (await http.post(link, body: {'url': 'file:///tmp'})).statusCode,
        400,
      );
      final body = {'url': 'https://test.example/list?a=1&b=2', 'name': '我的电视'};
      expect((await http.post(link, body: body)).statusCode, 200);
      final data = await server.submission;
      expect(data.name, body['name']);
      expect(data.url, body['url']);
      expect((await http.post(link, body: body)).statusCode, 410);
    },
  );
}
