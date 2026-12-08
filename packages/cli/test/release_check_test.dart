import 'dart:io';

import 'package:test/test.dart';

import '../../../tool/release_check.dart';

Future<Directory> fixture(
  String version, {
  Map<String, String> overrides = const {},
}) async {
  final root = await Directory.systemTemp.createTemp('qdeck_release_check_');
  addTearDown(() => root.delete(recursive: true));

  Future<void> write(String relative, String content) async {
    final file = File('${root.path}/$relative');
    await file.parent.create(recursive: true);
    await file.writeAsString(overrides[relative] ?? content);
  }

  await write('app/pubspec.yaml', 'name: quota_deck\nversion: $version+7\n');
  await write(
    'app/lib/src/version.dart',
    "const String appVersion = '$version';\n",
  );
  for (final pkg in ['models', 'core', 'cli']) {
    await write(
      'packages/$pkg/pubspec.yaml',
      'name: quota_deck_$pkg\nversion: $version\n',
    );
    await write('packages/$pkg/CHANGELOG.md', '# $version\n\n- nota.\n');
  }
  await write(
    'packages/cli/lib/src/version.dart',
    "const String cliVersion = '$version';\n",
  );
  await write('CHANGELOG.md', '# Changelog\n\n## $version\n');
  return root;
}

void main() {
  test('versão coerente passa', () async {
    final root = await fixture('0.9.0');
    expect(checkRelease(root), isEmpty);
    expect(checkRelease(root, tag: 'v0.9.0'), isEmpty);
  });

  test('pré-release é aceita e a tag precisa bater nela', () async {
    final root = await fixture('0.9.0-beta.1');
    expect(checkRelease(root), isEmpty);
    expect(checkRelease(root, tag: 'v0.9.0-beta.1'), isEmpty);
    expect(checkRelease(root, tag: 'v0.9.0'), contains(contains('tag')));
  });

  test('pubspec divergente é reportado', () async {
    final root = await fixture(
      '0.9.0',
      overrides: {'packages/cli/pubspec.yaml': 'name: x\nversion: 0.8.0\n'},
    );
    final problems = checkRelease(root);
    expect(problems, hasLength(1));
    expect(problems.single, contains('packages/cli/pubspec.yaml'));
    expect(problems.single, contains('0.8.0'));
  });

  test('constante divergente é reportada', () async {
    final root = await fixture(
      '0.9.0',
      overrides: {
        'app/lib/src/version.dart': "const String appVersion = '0.8.0';\n",
      },
    );
    final problems = checkRelease(root);
    expect(problems.any((p) => p.contains('app/lib/src/version.dart')), isTrue);
  });

  test('changelog sem a versão é reportado', () async {
    final root = await fixture(
      '0.9.0',
      overrides: {'packages/core/CHANGELOG.md': '# 0.8.0\n'},
    );
    final problems = checkRelease(root);
    expect(
      problems.any((p) => p.contains('packages/core/CHANGELOG.md')),
      isTrue,
    );
  });

  test('arquivo ausente é reportado sem lançar', () async {
    final root = await fixture('0.9.0');
    await File('${root.path}/packages/models/CHANGELOG.md').delete();
    final problems = checkRelease(root);
    expect(
      problems.any((p) => p.contains('packages/models/CHANGELOG.md')),
      isTrue,
    );
  });
}
