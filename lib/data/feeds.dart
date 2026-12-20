import 'dart:convert';

import 'package:xml/xml_events.dart';

class Source {
  const Source({
    this.id = 'default',
    required this.name,
    required this.url,
    this.epg = '',
  });
  final String id, name, url, epg;
  Map<String, String> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'epg': epg,
  };
}

class Channel {
  const Channel({
    required this.name,
    required this.group,
    required this.logo,
    required this.urls,
    this.tvgId = '',
    this.additionalLogos = const [],
  });
  final String name, group, logo, tvgId;
  final List<String> urls;
  final List<String> additionalLogos;
  List<String> get logoCandidates =>
      {if (logo.isNotEmpty) logo, ...additionalLogos}.toList();
}

class Program {
  const Program({required this.start, required this.end, required this.title});
  final DateTime start, end;
  final String title;
}

bool validUrl(String url, {bool multicast = false}) {
  final u = Uri.tryParse(url);
  return u != null &&
      u.host.isNotEmpty &&
      !RegExp(r'[\s\\]').hasMatch(url) &&
      (u.isScheme('http') ||
          u.isScheme('https') ||
          multicast && (u.isScheme('udp') || u.isScheme('rtp')));
}

List<Channel> parseM3u(
  String input, {
  bool multiSource = true,
  bool multicast = false,
}) {
  final channels = <String, Channel>{};
  final attr = RegExp(r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
  String? meta;
  for (final raw in const LineSplitter().convert(input)) {
    final line = raw.trim();
    if (line.startsWith('#EXTINF:')) {
      meta = line;
      continue;
    }
    if (line.isEmpty || line.startsWith('#') || meta == null) continue;
    final header = meta;
    meta = null;
    if (!validUrl(line, multicast: multicast)) continue;
    final fields = <String, String>{};
    final stripped = header.replaceAllMapped(attr, (m) {
      fields[m[1]!.toLowerCase()] = (m[2] ?? m[3]!).trim();
      return '';
    });
    final comma = stripped.indexOf(',');
    if (comma < 0) continue;
    final name = stripped.substring(comma + 1).trim();
    if (name.isEmpty) continue;
    final old = channels[name];
    final urls = old?.urls ?? <String>[];
    if ((multiSource || urls.isEmpty) && !urls.contains(line)) {
      urls.add(line);
    }
    final logo = fields['tvg-logo'] ?? '';
    final group = fields['group-title'] ?? '';
    channels[name] = Channel(
      name: name,
      group: old?.group ?? (group.isEmpty ? '未分组' : group),
      logo: old != null && old.logo.isNotEmpty
          ? old.logo
          : validUrl(logo)
          ? logo
          : '',
      urls: urls,
      additionalLogos: [...?old?.logoCandidates, if (validUrl(logo)) logo],
      tvgId: old?.tvgId ?? fields['tvg-id'] ?? '',
    );
  }
  return channels.values.toList();
}

final _xmlTime = RegExp(
  r'^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)?\s*(?:([+-])(\d\d)(\d\d)|Z)?$',
);
DateTime? _time(String? text) {
  if (text == null) return null;
  final m = _xmlTime.firstMatch(text.trim());
  if (m == null) return null;
  int n(int i) => int.parse(m[i] ?? '0');
  final dt = DateTime.utc(n(1), n(2), n(3), n(4), n(5), n(6));
  if (dt.month != n(2) ||
      dt.day != n(3) ||
      n(4) > 23 ||
      n(5) > 59 ||
      n(6) > 59 ||
      n(8) > 23 ||
      n(9) > 59) {
    return null;
  }
  final offset = m[7] == null
      ? (text.trim().endsWith('Z') ? 0 : 480)
      : (m[7] == '-' ? -1 : 1) * (60 * n(8) + n(9));
  return dt.subtract(Duration(minutes: offset)).toLocal();
}

final _punct = RegExp(r'[\s\-_·.．、（）()【】\[\]]');
String guideKey(String name) => name.toUpperCase().replaceAll(_punct, '');

Map<String, List<Program>> parseXmltv(String input) {
  final result = <String, List<Program>>{};
  final aliases = <String, String>{};
  String id = '', field = '', title = '';
  DateTime? start, end;
  for (final e in parseEvents(
    input,
    validateNesting: true,
    validateDocument: true,
  )) {
    if (e is XmlStartElementEvent) {
      if (e.isSelfClosing) continue;
      switch (e.name) {
        case 'channel':
          id = e.getAttribute('id') ?? '';
        case 'programme':
          id = e.getAttribute('channel') ?? '';
          start = _time(e.getAttribute('start'));
          end = _time(e.getAttribute('stop'));
          title = '';
        case 'title':
        case 'display-name':
          field = e.name;
      }
    } else if (e is XmlEndElementEvent) {
      if (e.name == field) field = '';
      if (e.name == 'programme' &&
          id.isNotEmpty &&
          start != null &&
          end != null &&
          end.isAfter(start)) {
        (result[guideKey(id)] ??= []).add(
          Program(
            start: start,
            end: end,
            title: title.trim().isEmpty ? '未命名节目' : title.trim(),
          ),
        );
      }
    } else if (field.isNotEmpty) {
      final value = switch (e) {
        XmlTextEvent() => e.value,
        XmlCDATAEvent() => e.value,
        _ => '',
      };
      if (field == 'title') {
        title += value;
      } else if (value.trim().isNotEmpty) {
        aliases[guideKey(value)] = guideKey(id);
      }
    }
  }
  for (final list in result.values) {
    list.sort((a, b) => a.start.compareTo(b.start));
  }
  aliases.forEach((key, id) {
    if (result.containsKey(id)) result[key] ??= result[id]!;
  });
  return result;
}
