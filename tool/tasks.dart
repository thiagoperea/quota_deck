import 'dart:io';

import 'release_check.dart';

const _packages = ['packages/models', 'packages/core', 'packages/cli'];

/// Diretórios gerados que o `clean` pode apagar sem medo.
const _artifacts = [
  'app/.dart_tool',
  'app/build',
  'app/.flutter-plugins',
  'app/.flutter-plugins-dependencies',
  'app/macos/Flutter/ephemeral',
  'app/macos/Pods',
  'app/macos/.symlinks',
  'app/windows/flutter/ephemeral',
  'app/linux/flutter/ephemeral',
  'packages/models/.dart_tool',
  'packages/models/build',
  'packages/core/.dart_tool',
  'packages/core/build',
  'packages/cli/.dart_tool',
  'packages/cli/build',
  '.dart_tool',
];

const _usage = '''
qdeck tasks:
  setup | format | analyze | test | test-core | test-app
  build-windows | build-macos | build-linux
  cli-install   (dart pub global activate do qdeck)
  run-windows | run-macos | run-linux
  cli -- <args>
  bump <versão> [build]   (atualiza app, pacotes, versões de código e
                           cria o esqueleto nos CHANGELOG.md dos pacotes)
  check-release [tag]     (versões coerentes em pubspecs, constantes e
                           CHANGELOGs; com tag, confere a tag também)
  clean       (apaga apenas artefatos do projeto; não mexe no pub cache)
  installer   (Windows, Inno Setup no PATH)
''';

Future<void> main(List<String> args) async {
  // Todos os caminhos abaixo são relativos à raiz do repositório; resolve a
  // partir do script para funcionar de qualquer diretório.
  final root = repoRoot();
  if (!File('${root.path}/app/pubspec.yaml').existsSync() ||
      !Directory('${root.path}/packages').existsSync()) {
    stderr.writeln(
      'erro: não achei a raiz do repositório (esperado app/ e packages/ em '
      '${root.path}). Rode `dart tool/tasks.dart` a partir de um checkout.',
    );
    exit(66);
  }
  Directory.current = root;

  final task = args.isEmpty ? 'help' : args.first;
  final rest = args.skip(1).toList(growable: false);
  switch (task) {
    case 'setup':
      await _preflight();
      for (final pkg in _packages) {
        await _run(_dart, ['pub', 'get'], cwd: pkg);
      }
      await _run(_flutter, ['pub', 'get'], cwd: 'app');
    case 'format':
      for (final pkg in _packages) {
        await _run(_dart, ['format', 'lib', 'test'], cwd: pkg);
      }
      await _run(_dart, ['format', 'tool'], cwd: 'packages/core');
      await _run(_dart, ['format', 'tool'], cwd: '.');
      await _run(_dart, ['format', 'lib', 'test'], cwd: 'app');
    case 'analyze':
      for (final pkg in _packages) {
        await _run(_dart, ['analyze'], cwd: pkg);
      }
      await _run(_dart, ['analyze', 'lib', 'test'], cwd: 'app');
    case 'test':
      for (final pkg in _packages) {
        await _run(_dart, ['test'], cwd: pkg);
      }
      await _run(_flutter, ['test'], cwd: 'app');
    case 'test-core':
      for (final pkg in _packages) {
        await _run(_dart, ['test'], cwd: pkg);
      }
    case 'test-app':
      await _run(_flutter, ['test'], cwd: 'app');
    case 'cli-install':
      await _run(_dart, [
        'pub',
        'global',
        'activate',
        '--source',
        'path',
        '.',
      ], cwd: 'packages/cli');
    case 'build-windows':
      await _run(_flutter, ['build', 'windows', '--release'], cwd: 'app');
    case 'build-macos':
      await _run(_flutter, ['build', 'macos', '--release'], cwd: 'app');
    case 'build-linux':
      await _run(_flutter, ['build', 'linux', '--release'], cwd: 'app');
    case 'run-windows':
      await _run(_flutter, ['run', '-d', 'windows'], cwd: 'app');
    case 'run-macos':
      await _run(_flutter, ['run', '-d', 'macos'], cwd: 'app');
    case 'run-linux':
      await _run(_flutter, ['run', '-d', 'linux'], cwd: 'app');
    case 'cli':
      await _run(_dart, [
        'run',
        'bin/qdeck.dart',
        ...rest,
      ], cwd: 'packages/cli');
    case 'bump':
      await _bump(rest);
    case 'check-release':
      if (rest.length > 1) {
        stderr.writeln('uso: dart tool/tasks.dart check-release [tag]');
        exit(64);
      }
      final problems = checkRelease(
        root,
        tag: rest.isEmpty ? null : rest.first,
      );
      if (problems.isEmpty) {
        stdout.writeln('versões coerentes.');
      } else {
        for (final problem in problems) {
          stderr.writeln('erro: $problem');
        }
        exit(1);
      }
    case 'clean':
      await _clean();
    case 'installer':
      if (!Platform.isWindows) {
        stderr.writeln(
          'O alvo installer usa Inno Setup no Windows. '
          'Rode em uma máquina Windows ou use o zip de build.',
        );
        exit(64);
      }
      final sourceDir = Directory(
        '${Directory.current.path}\\app\\build\\windows\\x64\\runner\\Release',
      );
      if (!File('${sourceDir.path}\\quota_deck.exe').existsSync()) {
        stderr.writeln(
          'erro: não achei quota_deck.exe em ${sourceDir.path}. '
          'Rode `build-windows` antes do installer.',
        );
        exit(1);
      }
      if (!await _succeeds('where', ['iscc'])) {
        stderr.writeln(
          'erro: ISCC (Inno Setup 6+) não encontrado no PATH. '
          'Instale o Inno Setup ou abra o PowerShell de desenvolvedor.',
        );
        exit(1);
      }
      await _run('iscc', [
        '/DMyAppVersion=${await _version()}',
        '/DSourceDir=${Directory.current.path}\\app\\build\\windows\\x64\\runner\\Release',
        'installer\\quota_deck.iss',
      ]);
    case 'help':
      stdout.writeln(_usage);
    default:
      stderr.writeln('Tarefa desconhecida: $task');
      stderr.writeln();
      stderr.writeln(_usage);
      exit(64);
  }
}

String get _dart => Platform.isWindows ? 'dart.exe' : 'dart';
String get _flutter => Platform.isWindows ? 'flutter.bat' : 'flutter';

Future<String> _version() async {
  final content = await File('app/pubspec.yaml').readAsString();
  final match = RegExp(
    r'^version:\s*([0-9]+(?:\.[0-9]+){1,2}(?:-[0-9A-Za-z.-]+)?)',
    multiLine: true,
  ).firstMatch(content);
  if (match == null) {
    stderr.writeln(
      'erro: não consegui ler `version:` em app/pubspec.yaml; '
      'recusando seguir com versão inventada.',
    );
    exit(1);
  }
  return match.group(1)!;
}

/// Avisos de pré-requisito: `setup` não deve falhar por causa disso, mas
/// também não deve fingir que o build vai funcionar.
Future<void> _preflight() async {
  if (Platform.isMacOS) {
    final hasXcode = await _succeeds('xcodebuild', ['-version']);
    if (!hasXcode) {
      stderr.writeln(
        'aviso: Xcode completo não encontrado. `dart`/testes funcionam, '
        'mas `build-macos` vai falhar (instale Xcode e rode '
        '`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`).',
      );
    } else {
      final hasPods = await _succeeds('pod', ['--version']);
      if (!hasPods && Directory('app/macos/Pods').existsSync()) {
        stderr.writeln(
          'aviso: CocoaPods não encontrado; o build macOS pode falhar.',
        );
      }
    }
  }
  if (Platform.isLinux) {
    for (final tool in ['cmake', 'ninja', 'pkg-config']) {
      if (!await _succeeds(tool, ['--version'])) {
        stderr.writeln('aviso: $tool não encontrado; build-linux vai falhar.');
      }
    }
  }
}

Future<bool> _succeeds(String executable, List<String> args) async {
  try {
    final result = await Process.run(executable, args);
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// Atualiza a versão em todos os lugares que a exibem.
///
/// Fonte única de verdade: `app/pubspec.yaml`. Esta tarefa propaga para os
/// pacotes, para as constantes usadas em runtime e para o `pubspec.lock`.
Future<void> _bump(List<String> args) async {
  final version = args.isEmpty ? '' : args.first;
  if (!RegExp(r'^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$').hasMatch(version)) {
    stderr.writeln('uso: dart tool/tasks.dart bump 0.7.1 [build]');
    exit(64);
  }
  final buildArg = args.length > 1 ? args[1] : null;
  if (buildArg != null && !RegExp(r'^\d+$').hasMatch(buildArg)) {
    stderr.writeln(
      'erro: build deve ser numérico (ex.: 13); veio "$buildArg".',
    );
    exit(64);
  }

  final appPubspec = File('app/pubspec.yaml');
  if (!appPubspec.existsSync()) {
    stderr.writeln('erro: app/pubspec.yaml não encontrado.');
    exit(1);
  }
  final current = RegExp(
    r'^version:\s*[0-9]+(?:\.[0-9]+){1,2}(?:-[0-9A-Za-z.-]+)?\+(\d+)',
    multiLine: true,
  ).firstMatch(appPubspec.readAsStringSync());
  final nextBuild =
      buildArg ?? '${(int.tryParse(current?.group(1) ?? '0') ?? 0) + 1}';

  // Alvos com o texto final já calculado: pré-validação antes de qualquer
  // escrita, para um regex que não casa abortar sem deixar metade aplicada.
  final targets = <(File, Pattern, String)>[
    (
      appPubspec,
      RegExp(r'^version:\s*.*$', multiLine: true),
      'version: $version+$nextBuild',
    ),
    (
      File('app/lib/src/version.dart'),
      RegExp(r"const String appVersion = '[^']*';"),
      "const String appVersion = '$version';",
    ),
    for (final pkg in _packages)
      (
        File('$pkg/pubspec.yaml'),
        RegExp(r'^version:\s*.*$', multiLine: true),
        'version: $version',
      ),
    (
      File('packages/cli/lib/src/version.dart'),
      RegExp(r"const String cliVersion = '[^']*';"),
      "const String cliVersion = '$version';",
    ),
  ];
  final problems = <String>[];
  final snapshots = <File, String?>{};
  final planned = <File, String>{};
  for (final (file, from, to) in targets) {
    if (!file.existsSync()) {
      problems.add('${file.path} não existe');
      continue;
    }
    final text = file.readAsStringSync();
    snapshots[file] = text;
    final updated = text.replaceFirst(from, to);
    if (updated == text) {
      problems.add('nada para trocar em ${file.path}');
      continue;
    }
    planned[file] = updated;
  }
  // CHANGELOGs dos pacotes entram no snapshot/rollback também.
  final changelogFiles = [
    for (final pkg in _packages) File('$pkg/CHANGELOG.md'),
  ];
  for (final file in changelogFiles) {
    snapshots[file] = file.existsSync() ? file.readAsStringSync() : null;
  }
  if (problems.isNotEmpty) {
    stderr.writeln('bump abortado — nenhum arquivo foi alterado:');
    for (final problem in problems) {
      stderr.writeln('  $problem');
    }
    exit(1);
  }

  void rollback() {
    for (final entry in snapshots.entries) {
      final original = entry.value;
      try {
        if (original == null) {
          if (entry.key.existsSync()) entry.key.deleteSync();
        } else {
          entry.key.writeAsStringSync(original);
        }
      } catch (_) {}
    }
  }

  for (final entry in planned.entries) {
    entry.key.writeAsStringSync(entry.value);
  }

  // CHANGELOGs dos pacotes: cria o esqueleto da versão se ainda não existir,
  // para o `check-release` não passar com changelog velho.
  for (final file in changelogFiles) {
    final text = snapshots[file] ?? '';
    final heading = RegExp(
      '^#{1,3}\\s*v?${RegExp.escape(version)}\\b',
      multiLine: true,
    );
    if (heading.hasMatch(text)) continue;
    file.writeAsStringSync(
      '# $version\n\n'
      '- Versão alinhada com o app (sem mudanças próprias; edite se houver).\n'
      '\n$text',
    );
  }

  // O lockfile do app carrega a versão dos path deps. Qualquer falha aqui
  // restaura a árvore inteira (nada de meio-bumped).
  Future<int> runCode(
    String executable,
    List<String> arguments, {
    String? cwd,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: cwd,
      mode: ProcessStartMode.inheritStdio,
    );
    return process.exitCode;
  }

  var code = await runCode(_flutter, ['pub', 'get'], cwd: 'app');
  if (code == 0) {
    for (final pkg in _packages) {
      code = await runCode(_dart, ['pub', 'get'], cwd: pkg);
      if (code != 0) break;
    }
  }
  if (code != 0) {
    rollback();
    stderr.writeln(
      'bump falhou na etapa pub get (exit $code); arquivos restaurados.',
    );
    exit(code);
  }

  stdout.writeln(
    'versão $version+$nextBuild aplicada em app, models, core e cli.\n'
    'Falta atualizar o CHANGELOG.md da raiz (e revisar os esqueletos em '
    'packages/*/CHANGELOG.md). Depois: dart tool/tasks.dart check-release',
  );
}

Future<void> _clean() async {
  for (final path in _artifacts) {
    final directory = Directory(path);
    final file = File(path);
    if (directory.existsSync()) {
      await directory.delete(recursive: true);
      stdout.writeln('removido $path');
    } else if (file.existsSync()) {
      await file.delete();
      stdout.writeln('removido $path');
    }
  }
  stdout.writeln(
    'Artefatos do projeto removidos. O pub cache global foi preservado '
    '(use `dart pub cache clean` se realmente quiser limpá-lo).',
  );
}

Future<void> _run(String executable, List<String> args, {String? cwd}) async {
  final label = cwd == null ? executable : '$cwd> $executable';
  stdout.writeln('> $label ${args.join(' ')}');
  final process = await Process.start(
    executable,
    args,
    workingDirectory: cwd,
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  if (code != 0) exit(code);
}
