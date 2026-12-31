import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

class _RespondingCodexSession extends FakeProcessSession {
  @override
  void writeLine(String line) {
    super.writeLine(line);
    if (line.contains('account/rateLimits/read')) {
      Future<void>.microtask(() {
        emit(
          jsonEncode({
            'id': 1,
            'result': {
              'rateLimits': {
                'limitId': 'codex',
                'primary': {
                  'usedPercent': 25,
                  'windowDurationMins': 300,
                  'resetsAt': 1794163949,
                },
                'secondary': {
                  'usedPercent': 62,
                  'windowDurationMins': 10080,
                  'resetsAt': 1794517920,
                },
                'rateLimitReachedType': null,
              },
              'rateLimitResetCredits': {'availableCount': 2},
            },
          }),
        );
        finish();
      });
    }
  }
}

void main() {
  late Directory temp;
  late File auth;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_codex_');
    auth = File('${temp.path}/auth.json');
    await auth.writeAsString(
      jsonEncode({
        'auth_mode': 'chatgpt',
        'tokens': {
          'access_token': 'test-access-token',
          'account_id': 'acct-123',
          'email': 'user@example.com',
        },
      }),
    );
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  ProviderContext context(http.Client client) => ProviderContext(
    paths: AppPaths(temp),
    http: client,
    process: FakeProcessRunner(),
    env: {'QDECK_CODEX_AUTH': auth.path},
    now: () => DateTime.utc(2026, 11, 8, 12),
    log: (_) {},
  );

  test('reads wham usage and credits', () async {
    final fixture = File('test/fixtures/codex-wham-usage.json')
        .readAsStringSync();
    final snapshot = await const CodexProvider().read(
      context(MockClient((_) async => http.Response(fixture, 200))),
    );

    expect(snapshot.provider, ProviderId.codex);
    expect(snapshot.windows, hasLength(2));
    expect(snapshot.windows[0].id, 'primary-5h');
    expect(snapshot.windows[1].id, 'secondary-7d');
    expect(snapshot.account.plan, 'plus');
    expect(snapshot.account.maskedEmail, 'us***@e***.com');
    expect(snapshot.credits?.note, contains('2 créditos de reset'));
  });

  test('uses app-server when codex binary is available', () async {
    final session = _RespondingCodexSession();
    final process = FakeProcessRunner(
      results: {
        'codex --version': const ProcessResultData(
          exitCode: 0,
          stdout: 'codex 1.0.0',
          stderr: '',
        ),
        'codex.cmd --version': const ProcessResultData(
          exitCode: 0,
          stdout: 'codex 1.0.0',
          stderr: '',
        ),
        r'where $PATH:codex': const ProcessResultData(
          exitCode: 0,
          stdout: 'C:\\tools\\codex.cmd',
          stderr: '',
        ),
        r'where $PATH:codex.cmd': const ProcessResultData(
          exitCode: 0,
          stdout: 'C:\\tools\\codex.cmd',
          stderr: '',
        ),
        'which codex': const ProcessResultData(
          exitCode: 0,
          stdout: '/usr/local/bin/codex',
          stderr: '',
        ),
        'which codex.cmd': const ProcessResultData(
          exitCode: 0,
          stdout: '/usr/local/bin/codex',
          stderr: '',
        ),
      },
      // O binário resolvido é que é iniciado; `.cmd` só via `cmd /c`.
      sessions: {
        r'cmd /c C:\tools\codex.cmd app-server': session,
        '/usr/local/bin/codex app-server': session,
      },
    );
    final ctx = ProviderContext(
      paths: AppPaths(temp),
      http: MockClient((_) async => http.Response('{}', 500)),
      process: process,
      env: {'QDECK_CODEX_AUTH': auth.path},
      now: () => DateTime.utc(2026, 11, 8, 12),
      log: (_) {},
    );

    final snapshot = await const CodexProvider().read(ctx);
    expect(snapshot.source, 'codex-app-server');
    expect(snapshot.confidence, Confidence.high);
    expect(snapshot.windows, hasLength(2));
    expect(snapshot.windows.first.id, 'primary-5h');
    expect(snapshot.windows.first.usedPercent, 25);
    expect(snapshot.credits?.note, contains('2 créditos de reset'));
  });

  test('detect encontra o codex embutido do Desktop fora do PATH', () async {
    final sep = Platform.pathSeparator;
    final binDir = Directory(
      '${temp.path}${sep}LocalAppData${sep}OpenAI${sep}Codex${sep}bin${sep}abc123',
    )..createSync(recursive: true);
    // Ambos os nomes: .exe no Windows, puro nos demais.
    File('${binDir.path}${sep}codex.exe').writeAsBytesSync(const [0]);
    File('${binDir.path}${sep}codex').writeAsBytesSync(const [0]);
    final ctx = ProviderContext(
      paths: AppPaths(temp),
      http: MockClient((_) async => http.Response('{}', 200)),
      // PATH sem codex: where/which respondem not-found (default do fake).
      process: FakeProcessRunner(),
      env: {
        'HOME': temp.path,
        'LOCALAPPDATA': '${temp.path}${sep}LocalAppData',
        'QDECK_CODEX_AUTH': auth.path,
      },
      now: () => DateTime.utc(2026, 11, 8, 12),
      log: (_) {},
    );

    final detection = await const CodexProvider().detect(ctx);
    final cliSurface = detection.surfaces.singleWhere(
      (s) => s.surface == ProviderSurface.cli,
    );
    expect(cliSurface.installed, isTrue);
    expect(cliSurface.location, contains('codex'));
    expect(cliSurface.location, isNot(contains(temp.path)));
    expect(cliSurface.location, startsWith('~'));
  });

  test('detect mascara o caminho do binário da CLI', () async {
    final binPath =
        '${temp.path}${Platform.pathSeparator}bin${Platform.pathSeparator}codex';
    final process = FakeProcessRunner(
      results: {
        r'where $PATH:codex': ProcessResultData(
          exitCode: 0,
          stdout: '$binPath\n',
          stderr: '',
        ),
        'which codex': ProcessResultData(
          exitCode: 0,
          stdout: '$binPath\n',
          stderr: '',
        ),
      },
    );
    final ctx = ProviderContext(
      paths: AppPaths(temp),
      http: MockClient((_) async => http.Response('{}', 200)),
      process: process,
      env: {'HOME': temp.path, 'QDECK_CODEX_AUTH': auth.path},
      now: () => DateTime.utc(2026, 11, 8, 12),
      log: (_) {},
    );

    final detection = await const CodexProvider().detect(ctx);
    final cli = detection.surfaces.singleWhere(
      (s) => s.surface == ProviderSurface.cli,
    );
    expect(cli.location, contains('codex'));
    expect(cli.location, isNot(contains(temp.path)));
    expect(cli.location, startsWith('~'));
  });

  test(
    'cancelamento derruba a sessão do app-server sem esperar o timeout',
    () async {
      // Sessão muda: nunca responde ao rateLimits/read.
      final session = FakeProcessSession();
      final process = FakeProcessRunner(
        results: {
          r'where $PATH:codex': const ProcessResultData(
            exitCode: 0,
            stdout: 'C:\\tools\\codex.cmd',
            stderr: '',
          ),
          r'where $PATH:codex.cmd': const ProcessResultData(
            exitCode: 0,
            stdout: 'C:\\tools\\codex.cmd',
            stderr: '',
          ),
          'which codex': const ProcessResultData(
            exitCode: 0,
            stdout: '/usr/local/bin/codex',
            stderr: '',
          ),
          'which codex.cmd': const ProcessResultData(
            exitCode: 0,
            stdout: '/usr/local/bin/codex',
            stderr: '',
          ),
        },
        sessions: {
          r'cmd /c C:\tools\codex.cmd app-server': session,
          '/usr/local/bin/codex app-server': session,
        },
      );
      final token = CancellationToken();
      final ctx = ProviderContext(
        paths: AppPaths(temp),
        http: MockClient((_) async => http.Response('{}', 500)),
        process: process,
        env: {'QDECK_CODEX_AUTH': auth.path},
        now: () => DateTime.utc(2026, 11, 8, 12),
        log: (_) {},
        cancellation: token,
      );

      final watch = Stopwatch()..start();
      final reading = const CodexProvider().read(ctx);
      for (var i = 0; i < 100 && session.written.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.written, isNotEmpty, reason: 'app-server deve iniciar');

      token.cancel();
      await expectLater(reading, throwsA(isA<TimeoutException>()));
      expect(
        watch.elapsed,
        lessThan(const Duration(seconds: 2)),
        reason: 'cancelar não pode esperar o timeout de 4s da etapa',
      );
      // A sessão foi fechada (exitCode completa no close do fake).
      await session.exitCode.timeout(const Duration(seconds: 2));
    },
  );

  test('maps 401 to authExpired', () async {
    expect(
      () => const CodexProvider().read(
        context(MockClient((_) async => http.Response('{}', 401))),
      ),
      throwsA(
        isA<QdeckException>().having(
          (e) => e.code,
          'code',
          QdeckErrorCode.authExpired,
        ),
      ),
    );
  });

  test(
    'auth.json ilegível vira credentialUnreadable, não notInstalled',
    () async {
      await auth.writeAsString('{ isso não é json');
      expect(
        () => const CodexProvider().read(
          context(MockClient((_) async => http.Response('{}', 200))),
        ),
        throwsA(
          isA<QdeckException>().having(
            (e) => e.code,
            'code',
            QdeckErrorCode.credentialUnreadable,
          ),
        ),
      );
    },
  );

  test('auth.json ausente continua notInstalled/authMissing', () async {
    await auth.delete();
    expect(
      () => const CodexProvider().read(
        context(MockClient((_) async => http.Response('{}', 200))),
      ),
      throwsA(
        isA<QdeckException>().having(
          (e) => e.code,
          'code',
          isNot(QdeckErrorCode.credentialUnreadable),
        ),
      ),
    );
  });
}
