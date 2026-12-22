import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late Directory temp;
  late String agy;
  final fixture = File('test/fixtures/antigravity-cli-usage.json')
      .readAsStringSync();

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_agy_');
    final binary = File('${temp.path}/.local/bin/agy');
    await binary.create(recursive: true);
    // Mesmo formato que o adapter monta (separador da plataforma).
    agy = [temp.path, '.local', 'bin', 'agy'].join(Platform.pathSeparator);
  });

  tearDown(() async => temp.delete(recursive: true));

  ScriptedProcessRunner runner({
    String version = '1.6.1',
    String? stdout,
    String stderr = '',
    int exitCode = 0,
  }) => ScriptedProcessRunner((executable, args) {
    if (args.first == '--version') {
      return ProcessResultData(exitCode: 0, stdout: '$version\n', stderr: '');
    }
    if (args.first == '-p') {
      return ProcessResultData(
        exitCode: exitCode,
        stdout: stdout ?? fixture,
        stderr: stderr,
      );
    }
    return null;
  });

  ProviderContext context(ProcessRunner process, {http.Client? client}) =>
      ProviderContext(
        paths: AppPaths(temp),
        http: client ?? MockClient((_) async => http.Response('{}', 500)),
        process: process,
        env: {'HOME': temp.path},
        now: () => DateTime.utc(2026, 12, 22, 12),
        log: (_) {},
      );

  Matcher failsWith(QdeckErrorCode code) =>
      throwsA(isA<QdeckException>().having((e) => e.code, 'code', code));

  Future<void> writeHub() async {
    final file = File('${temp.path}/.gemini/antigravity/daemon/hub_49195.json');
    await file.create(recursive: true);
    await file.writeAsString(
      jsonEncode({'pid': 1234, 'httpPort': 49195, 'csrfToken': 'csrf-test'}),
    );
  }

  test('app fechado: lê pela CLI com os mesmos ids do RPC', () async {
    final process = runner();
    final snapshot = await const AntigravityProvider().read(context(process));

    expect(snapshot.source, 'antigravity-cli');
    expect(snapshot.surface, ProviderSurface.cli);
    expect(snapshot.windows.map((w) => w.id), [
      'gemini-weekly',
      'gemini-5h',
      '3p-weekly',
      '3p-5h',
    ]);
    expect(snapshot.windows.first.usedPercent, closeTo(1.5, 0.01));
    expect(snapshot.windows.first.source, SourceKind.cli);
    expect(snapshot.windows.first.resetsAt, isNotNull);
    expect(snapshot.windows.last.resetsAt, isNull);
    expect(snapshot.windows.last.group, 'Claude Models');
    expect(process.calls, contains('$agy -p /usage --output-format json'));
  });

  test('hub com processo morto cai para a CLI', () async {
    await writeHub();
    final snapshot = await const AntigravityProvider().read(context(runner()));
    expect(snapshot.source, 'antigravity-cli');
  });

  for (final version in ['1.1.11', '1.0.99', 'desconhecida']) {
    test('versão "$version" não recebe /usage', () async {
      final process = runner(version: version);
      await expectLater(
        const AntigravityProvider().read(context(process)),
        failsWith(QdeckErrorCode.providerNotRunning),
      );
      expect(process.calls.where((c) => c.contains('/usage')), isEmpty);
    });
  }

  test('versão mínima é aceita', () async {
    final snapshot = await const AntigravityProvider().read(
      context(runner(version: '1.1.12')),
    );
    expect(snapshot.windows, isNotEmpty);
  });

  test('resposta que foi ao modelo é recusada', () async {
    final body = jsonDecode(fixture) as Map<String, dynamic>;
    body['num_turns'] = 1;
    await expectLater(
      const AntigravityProvider().read(
        context(runner(stdout: jsonEncode(body))),
      ),
      failsWith(QdeckErrorCode.schemaChanged),
    );
  });

  test('saída que não é JSON vira schemaChanged', () async {
    await expectLater(
      const AntigravityProvider().read(context(runner(stdout: 'oi'))),
      failsWith(QdeckErrorCode.schemaChanged),
    );
  });

  test('falha de login não copia a saída da CLI', () async {
    final process = runner(
      exitCode: 1,
      stdout: '',
      stderr: 'Please sign in: someone@example.com',
    );
    await expectLater(
      const AntigravityProvider().read(context(process)),
      throwsA(
        isA<QdeckException>()
            .having((e) => e.code, 'code', QdeckErrorCode.authExpired)
            .having((e) => e.message, 'message', isNot(contains('example'))),
      ),
    );
  });

  test('detect lista a CLI sem executá-la', () async {
    final process = runner();
    final detection = await const AntigravityProvider().detect(
      context(process),
    );
    final cli = detection.surfaces.firstWhere(
      (s) => s.surface == ProviderSurface.cli,
    );
    expect(detection.detected, isTrue);
    expect(cli.installed, isTrue);
    expect(process.calls.where((c) => c.startsWith(agy)), isEmpty);
  });
}
