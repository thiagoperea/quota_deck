import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quota_deck/src/desktop/startup_args.dart';

void main() {
  test('reconhece --startup nos argumentos do entrypoint', () {
    expect(launchedAtStartup(const ['--startup']), isTrue);
  });

  test('sem --startup nos argumentos não usa flags da VM como fallback', () {
    // Antes, fora do Windows, `Platform.executableArguments` (flags da VM)
    // era consultado. Agora só os argumentos do app contam.
    if (!Platform.isWindows) {
      expect(launchedAtStartup(const ['--foo']), isFalse);
    }
    expect(launchedAtStartup(const ['--startupx']), isFalse);
  });

  test('linha de comando do Windows: --startup só como argumento', () {
    expect(
      commandLineHasStartupFlag(
        r'"C:\Apps\QuotaDeck\quota_deck.exe" --startup',
      ),
      isTrue,
    );
    expect(commandLineHasStartupFlag('quota_deck.exe "--startup"'), isTrue);
    expect(
      commandLineHasStartupFlag(r'"C:\x--startup\quota_deck.exe"'),
      isFalse,
    );
    expect(commandLineHasStartupFlag('quota_deck.exe'), isFalse);
  });

  test('runner macOS repassa os argumentos do processo para o Dart', () {
    final file = File('macos/Runner/MainFlutterWindow.swift');
    expect(file.existsSync(), isTrue, reason: 'rode a partir de app/');
    final source = file.readAsStringSync();
    expect(source, contains('dartEntrypointArguments'));
    expect(source, contains('CommandLine.arguments'));
    expect(source, contains('FlutterViewController(project: project)'));
  });
}
