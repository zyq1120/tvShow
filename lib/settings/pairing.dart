import '../data/feeds.dart' show validUrl;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

typedef Subscription = ({String name, String url, String epg});

class Pairing {
  final HttpServer _server;
  final Uri link;
  final _pending = Completer<Subscription>();
  Future<Subscription> get submission => _pending.future;

  Pairing._(this._server, this.link) {
    _server.listen(_handle, onError: (_) {});
  }

  static Future<Pairing> open({InternetAddress? address}) async {
    address ??= await _localAddress();
    final server = await HttpServer.bind(address, 0);
    final rng = Random.secure();
    final token = base64Url.encode(List.generate(24, (_) => rng.nextInt(256)));
    return Pairing._(
      server,
      Uri.http('${address.address}:${server.port}', '/$token'),
    );
  }

  static Future<InternetAddress> _localAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    interfaces.sort((a, b) => _priority(a.name).compareTo(_priority(b.name)));
    for (final interface in interfaces) {
      for (final ip in interface.addresses) {
        final bytes = ip.rawAddress;
        if (bytes[0] == 10 ||
            (bytes[0] == 192 && bytes[1] == 168) ||
            (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31)) {
          return ip;
        }
      }
    }
    throw const SocketException('请连接家庭局域网后再试');
  }

  static int _priority(String name) =>
      RegExp(r'^(en|wlan|eth)').hasMatch(name) ? 0 : 1;

  Future<void> close() async {
    await _server.close(force: true);
  }

  bool _claimed = false;
  Future<void> _handle(HttpRequest request) async {
    final out = request.response;
    out.headers.contentType = ContentType.html;
    out.headers.set('Cache-Control', 'no-store');
    out.headers.set('Referrer-Policy', 'no-referrer');
    out.headers.set(
      'Content-Security-Policy',
      "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'",
    );
    try {
      if (request.uri.path != link.path) {
        out.statusCode = 404;
      } else if (_claimed) {
        out.statusCode = 410;
      } else if (request.method == 'GET') {
        out.write(_page);
      } else if (request.method == 'POST') {
        if (request.contentLength < 1 || request.contentLength > 16384) {
          out.statusCode = 413;
        } else {
          final fields = Uri.splitQueryString(
            await utf8.decoder
                .bind(request)
                .join()
                .timeout(const Duration(seconds: 10)),
          );
          final name = fields['name']?.trim() ?? '';
          final url = fields['url']?.trim() ?? '';
          final epg = fields['epg']?.trim() ?? '';
          if (!validUrl(url) ||
              (epg.isNotEmpty && !validUrl(epg)) ||
              name.length > 80) {
            throw const FormatException();
          }
          if (_claimed) {
            out.statusCode = 410;
          } else {
            _claimed = true;
            out.write(
              '<meta name="viewport" content="width=device-width">已提交，请在播放设备上确认。',
            );
            try {
              await out.close();
            } on IOException {
              /* Phone disconnected. */
            }
            if (!_pending.isCompleted) {
              _pending.complete((name: name, url: url, epg: epg));
            }
            return;
          }
        }
      } else {
        out.statusCode = 405;
      }
    } catch (_) {
      if (!_claimed) {
        out.statusCode = 400;
        out.write('请返回并检查名称和 HTTP / HTTPS 地址。');
      }
    }
    try {
      await out.close();
    } on IOException {
      /* Phone disconnected. */
    }
  }
}

const _page = '''<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>APTV 添加直播源</title>
<style>body{background:#101116;color:#fff;font:16px system-ui;margin:8vh auto;padding:24px;max-width:460px}input,button{box-sizing:border-box;display:block;width:100%;padding:15px;margin:8px 0 24px;color:white;background:#232630;border:0;border-radius:12px;font-size:16px}button{background:#1265d9}</style>
<h2>APTV · 添加直播源</h2><form method="post">
<label>名称<input name="name" maxlength="80" placeholder="我的直播源"></label>
<label>M3U 地址<input required type="url" name="url" placeholder="https://"></label>
<label>XMLTV 地址（可选）<input type="url" name="epg" placeholder="https://"></label>
<button>发送至播放设备</button></form>请仅在可信网络中提交有权使用的订阅。</html>''';
