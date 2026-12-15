import 'dart:io';

/// Stable versions only. Build numbers must increase even across major bumps.
void main(List<String> args) {
  if (args.length != 1 ||
      !{'check', 'major', 'minor', 'patch'}.contains(args.single)) {
    stderr.writeln('dart run tool/version.dart check|major|minor|patch');
    exitCode = 64;
    return;
  }
  final file = File('pubspec.yaml');
  final raw = file.readAsStringSync();
  final pattern = RegExp(
    r'^version: (0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\+([1-9]\d*)$',
    multiLine: true,
  );
  final match = pattern.firstMatch(raw);
  if (match == null) {
    throw const FormatException('Expected MAJOR.MINOR.PATCH+BUILD');
  }
  final parts = List.generate(4, (i) => int.parse(match[i + 1]!));
  final level = ['major', 'minor', 'patch'].indexOf(args.single);
  if (level >= 0) {
    parts[level]++;
    for (int i = level + 1; i < 3; i++) {
      parts[i] = 0;
    }
    parts[3]++;
  }
  final version = parts.take(3).join('.');
  final next = '$version+${parts.last}';
  if (parts.last > 2100000000) throw StateError('Android versionCode overflow');
  if (level >= 0) {
    file.writeAsStringSync(raw.replaceFirst(pattern, 'version: $next'));
  } else {
    final tag = Platform.environment['GITHUB_REF'];
    if (tag != null &&
        tag.startsWith('refs/tags/') &&
        tag != 'refs/tags/v$version') {
      throw StateError('Tag does not match v$version');
    }
    if (!File('CHANGELOG.md').readAsStringSync().contains('## [$version]')) {
      throw StateError('Missing CHANGELOG section for $version');
    }
  }
  stdout.writeln(next);
}
