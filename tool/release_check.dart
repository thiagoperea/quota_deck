/// Confere se a versão está coerente em todo o repositório.
///
/// Usado pelo CI (job `verify`, antes dos builds) e por
/// `dart tool/tasks.dart check-release [tag]`.
///
///   dart tool/release_check.dart            # só consistência
///   dart tool/release_check.dart v0.7.2     # consistência + tag
///
/// Sai com 0 se tudo bate, 1 se há divergência, 64 em uso incorreto.
library;

import 'dart:io';

const _pubspecs = [
  'app/pubspec.yaml',
  'packages/models/pubspec.yaml',
  'packages/core/pubspec.yaml',
  'packages/cli/pubspec.yaml',
];

const _changelogs = [
  'CHANGELOG.md',
  'packages/models/CHANGELOG.md',
  'packages/core/CHANGELOG.md',
  'packages/cli/CHANGELOG.md',
];

final _semver = RegExp(r'^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$');

/// Raiz do repositório, resolvida a partir da localização deste script.
Directory repoRoot() {
  final script = File.fromUri(Platform.script).absolute;
  return script.parent.parent;
}

/// Lista de problemas encontrados (vazia = tudo certo).
///
/// [tag] aceita `v0.7.2` ou `0.7.2`; `null` pula a comparação com a tag.
List<String> checkRelease(Directory root, {String? tag}) {
  final problems = <String>[];
  String path(String relative) => '${root.path}/$relative';

  String? read(String relative) {
    final file = File(path(relative));
    if (!file.existsSync()) {
      problems.add('arquivo ausente: $relative');
      return null;
    }
    return file.readAsStringSync();
  }

  // Fonte da verdade: app/pubspec.yaml.
  final versions = <String, String>{};
  for (final relative in _pubspecs) {
    final text = read(relative);
    if (text == null) continue;
    final match = RegExp(
      r'^version:\s*(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)(?:\+\d+)?\s*$',
      multiLine: true,
    ).firstMatch(text);
    if (match == null) {
      problems.add('$relative: version: ausente ou ilegível');
      continue;
    }
    versions[relative] = match.group(1)!;
  }

  void constant(String relative, String name) {
    final text = read(relative);
    if (text == null) return;
    final match = RegExp("const String $name = '([^']*)';").firstMatch(text);
    if (match == null) {
      problems.add('$relative: constante $name não encontrada');
      return;
    }
    versions[relative] = match.group(1)!;
  }

  constant('app/lib/src/version.dart', 'appVersion');
  constant('packages/cli/lib/src/version.dart', 'cliVersion');

  final expected = versions['app/pubspec.yaml'];
  if (expected == null) return problems;
  if (!_semver.hasMatch(expected)) {
    problems.add('app/pubspec.yaml: versão "$expected" não é X.Y.Z');
  }
  versions.forEach((file, value) {
    if (value != expected) {
      problems.add('$file: $value != $expected (app/pubspec.yaml)');
    }
  });

  if (tag != null) {
    final bare = tag.startsWith('v') ? tag.substring(1) : tag;
    if (bare != expected) {
      problems.add('tag $tag != app/pubspec.yaml $expected');
    }
  }

  final heading = RegExp(
    '^#{1,3}\\s*v?${RegExp.escape(expected)}\\b',
    multiLine: true,
  );
  for (final relative in _changelogs) {
    final text = read(relative);
    if (text != null && !heading.hasMatch(text)) {
      problems.add('$relative: sem entrada para $expected');
    }
  }
  return problems;
}

void main(List<String> args) {
  if (args.length > 1) {
    stderr.writeln('uso: dart tool/release_check.dart [tag]');
    exit(64);
  }
  final root = repoRoot();
  final problems = checkRelease(root, tag: args.isEmpty ? null : args.first);
  if (problems.isEmpty) {
    stdout.writeln('versões coerentes.');
    return;
  }
  for (final problem in problems) {
    stderr.writeln('erro: $problem');
  }
  exit(1);
}
