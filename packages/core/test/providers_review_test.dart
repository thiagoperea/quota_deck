import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

class _AppServerSession extends FakeProcessSession {
  _AppServerSession(this.rateLimits);

  final Map<String, dynamic> rateLimits;

  @override
  void writeLine(String line) {
    super.writeLine(line);
    if (line.contains('account/rateLimits/read')) {
      Future<void>.microtask(() {
        emit(
          jsonEncode({
            'id': 1,
            'result': {'rateLimits': rateLimits},
          }),
        );
      });
    }
  }
}

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_review_');
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  final clock = DateTime.utc(2026, 11, 8, 12);

  group('codex', () {
    late File auth;

    setUp(() async {
      auth = File('${temp.path}/auth.json');
      await auth.writeAsString(
        jsonEncode({
          'auth_mode': 'chatgpt',
          'tokens': {'access_token': 'tok', 'account_id': 'acct'},
        }),
      );
    });

    ProviderContext ctx(http.Client client, {ProcessRunner? process}) =>
        ProviderContext(
          paths: AppPaths(temp),
          http: client,
          process: process ?? FakeProcessRunner(),
          env: {'QDECK_CODEX_AUTH': auth.path},
          now: () => clock,
          log: (_) {},
        );

    String wham({
      required double primary,
      required double secondary,
      bool limitReached = true,
      String? reachedType,
    }) => jsonEncode({
      'plan_type': 'plus',
      'rate_limit': {
        'allowed': !limitReached,
        'limit_reached': limitReached,
        'primary_window': {
          'used_percent': primary,
          'limit_window_seconds': 18000,
          'reset_at': 1794163949,
        },
        'secondary_window': {
          'used_percent': secondary,
          'limit_window_seconds': 604800,
          'reset_at': 1794517920,
        },
      },
      'rate_limit_reached_type': reachedType,
    });

    test('limit_reached marca só a janela que bateu 100%', () async {
      final snapshot = await const CodexProvider().read(
        ctx(
          MockClient(
            (_) async => http.Response(wham(primary: 40, secondary: 100), 200),
          ),
        ),
      );
      final byId = {for (final w in snapshot.windows) w.id: w};
      expect(byId['primary-5h']!.status, QuotaStatus.ok);
      expect(byId['secondary-7d']!.status, QuotaStatus.limited);
    });

    test('limit_reached sem janela em 100% marca só a mais usada', () async {
      final snapshot = await const CodexProvider().read(
        ctx(
          MockClient(
            (_) async => http.Response(wham(primary: 97, secondary: 30), 200),
          ),
        ),
      );
      final byId = {for (final w in snapshot.windows) w.id: w};
      expect(byId['primary-5h']!.status, QuotaStatus.limited);
      expect(byId['secondary-7d']!.status, QuotaStatus.ok);
    });

    test('rate_limit_reached_type escolhe a janela', () async {
      final snapshot = await const CodexProvider().read(
        ctx(
          MockClient(
            (_) async => http.Response(
              wham(primary: 10, secondary: 60, reachedType: 'secondary'),
              200,
            ),
          ),
        ),
      );
      final byId = {for (final w in snapshot.windows) w.id: w};
      expect(byId['primary-5h']!.status, QuotaStatus.ok);
      expect(byId['secondary-7d']!.status, QuotaStatus.limited);
    });

    ProcessRunner appServerRunner(ProcessSession session) =>
        ScriptedProcessRunner(
          (exe, args) => switch (exe) {
            'where' || 'which' => ProcessResultData(
              exitCode: 0,
              stdout: Platform.isWindows
                  ? 'C:\\npm\\codex\r\nC:\\npm\\codex.cmd\r\n'
                  : '/usr/local/bin/codex\n',
              stderr: '',
            ),
            _ => null,
          },
          sessions: {
            r'cmd /c C:\npm\codex.cmd app-server': session,
            '/usr/local/bin/codex app-server': session,
          },
        );

    test('app-server sem windowDurationMins não vira "0d"', () async {
      final session = _AppServerSession({
        'primary': {'usedPercent': 20},
        'secondary': {'usedPercent': 50, 'windowDurationMins': 10080},
        'rateLimitReachedType': null,
      });
      final snapshot = await const CodexProvider().read(
        ctx(
          MockClient((_) async => http.Response('{}', 500)),
          process: appServerRunner(session),
        ),
      );
      expect(snapshot.source, 'codex-app-server');
      final primary = snapshot.windows.firstWhere(
        (w) => w.id.startsWith('primary'),
      );
      expect(primary.id, 'primary');
      expect(primary.label, isNot(contains('0d')));
      expect(primary.label, 'Janela primária');
      expect(snapshot.windows.map((w) => w.id), contains('secondary-7d'));
    });

    test('app-server: rateLimitReachedType marca só a janela certa', () async {
      final session = _AppServerSession({
        'primary': {'usedPercent': 100, 'windowDurationMins': 300},
        'secondary': {'usedPercent': 40, 'windowDurationMins': 10080},
        'rateLimitReachedType': 'primary',
      });
      final snapshot = await const CodexProvider().read(
        ctx(
          MockClient((_) async => http.Response('{}', 500)),
          process: appServerRunner(session),
        ),
      );
      final byId = {for (final w in snapshot.windows) w.id: w};
      expect(byId['primary-5h']!.status, QuotaStatus.limited);
      expect(byId['secondary-7d']!.status, QuotaStatus.ok);
    });

    test('spawn usa o binário resolvido (cmd /c só para .cmd/.bat)', () {
      void check(String binary, bool windows, String exe, List<String> args) {
        final (gotExe, gotArgs) = CodexProvider.launchCommand(binary, [
          'app-server',
        ], windows: windows);
        expect(gotExe, exe);
        expect(gotArgs, args);
      }

      check(r'C:\npm\codex.cmd', true, 'cmd', [
        '/c',
        r'C:\npm\codex.cmd',
        'app-server',
      ]);
      check(r'C:\bin\codex.exe', true, r'C:\bin\codex.exe', ['app-server']);
      check('/opt/codex', false, '/opt/codex', ['app-server']);
    });

    test('CLI rodando não vira "Desktop instalado"', () async {
      // Processo `codex` existe, mas o executável é o da CLI (npm).
      final runner = ScriptedProcessRunner((exe, args) {
        switch (exe) {
          case 'tasklist':
            return const ProcessResultData(
              exitCode: 0,
              stdout: '"codex.exe","4242","Console","1","10.000 K"\r\n',
              stderr: '',
            );
          case 'ps':
            return const ProcessResultData(
              exitCode: 0,
              stdout:
                  '4242 /usr/local/lib/node_modules/@openai/codex/bin/codex\n',
              stderr: '',
            );
          case 'powershell':
            return const ProcessResultData(
              exitCode: 0,
              stdout:
                  '4242|C:\\Users\\me\\AppData\\Roaming\\npm\\node_modules\\'
                  '@openai\\codex\\vendor\\codex.exe\r\n',
              stderr: '',
            );
        }
        return null;
      });
      final detection = await const CodexProvider().detect(
        ctx(MockClient((_) async => http.Response('{}', 500)), process: runner),
      );
      final desktop = detection.surfaces.firstWhere(
        (s) => s.surface == ProviderSurface.desktop,
      );
      expect(desktop.installed, isFalse);
    });
  });

  group('claude', () {
    late File creds;
    late Directory localAppData;

    setUp(() async {
      creds = File('${temp.path}/credentials.json');
      await creds.writeAsString(
        jsonEncode({
          'claudeAiOauth': {
            'accessToken': 'claude-test-token',
            'expiresAt': 1795000000000,
            'subscriptionType': 'pro',
          },
        }),
      );
      localAppData = Directory('${temp.path}/local');
    });

    Future<void> writeHistory() async {
      final dataDir = Directory(
        '${localAppData.path}${Platform.pathSeparator}Claude-Data'
        '${Platform.pathSeparator}claude_test',
      );
      await dataDir.create(recursive: true);
      await File('${dataDir.path}/plan-usage-history.json').writeAsString(
        jsonEncode({
          'samples': [
            {
              't': DateTime.utc(2026, 11, 8, 11, 50).millisecondsSinceEpoch,
              'u': {'fh': 30, 'sd': 10},
            },
          ],
        }),
      );
    }

    Map<String, String> env() => {
      'HOME': '${temp.path}/home',
      'USERPROFILE': '${temp.path}/home',
      'LOCALAPPDATA': localAppData.path,
      'QDECK_CLAUDE_CREDS': creds.path,
    };

    test('429 do token da CLI cai no histórico levando o rate limit', () async {
      await writeHistory();
      var calls = 0;
      final snapshot = await const ClaudeProvider().read(
        ProviderContext(
          paths: AppPaths(temp),
          http: MockClient((_) async {
            calls++;
            return http.Response('{}', 429, headers: {'retry-after': '120'});
          }),
          process: FakeProcessRunner(),
          env: env(),
          now: () => clock,
          log: (_) {},
        ),
      );
      expect(calls, 1);
      expect(snapshot.source, 'claude-desktop-history');
      expect(snapshot.errors.single.code, 'RATE_LIMITED');
      expect(snapshot.errors.single.details?['retryAfterSeconds'], 120);
    });

    test('429 sem fallback relança rateLimited (não authMissing)', () async {
      await expectLater(
        const ClaudeProvider().read(
          ProviderContext(
            paths: AppPaths(temp),
            http: MockClient((_) async => http.Response('{}', 429)),
            process: FakeProcessRunner(),
            env: env(),
            now: () => clock,
            log: (_) {},
          ),
        ),
        throwsA(
          isA<QdeckException>().having(
            (e) => e.code,
            'code',
            QdeckErrorCode.rateLimited,
          ),
        ),
      );
    });

    test('serviço mantém o backoff quando o fallback leva o 429', () async {
      await writeHistory();
      var calls = 0;
      var now = clock;
      final cache = SnapshotCache();
      final service = DefaultQuotaService(
        paths: AppPaths(temp),
        cache: cache,
        configStore: ConfigStore(File('${temp.path}/config.json')),
        historyStore: null,
        httpClient: MockClient((_) async {
          calls++;
          return http.Response('{}', 429, headers: {'retry-after': '120'});
        }),
        processRunner: FakeProcessRunner(),
        env: env(),
        now: () => now,
        log: (_) {},
        adapters: const [ClaudeProvider()],
      );
      addTearDown(service.dispose);

      final first = await service.refresh(provider: ProviderId.claude);
      expect(first.results.single.provider, ProviderId.claude);
      expect(calls, 1);
      expect(cache.backoffUntil(ProviderId.claude, now: now), isNotNull);

      now = now.add(const Duration(seconds: 30));
      await service.refresh(provider: ProviderId.claude);
      expect(calls, 1, reason: 'backoff não pode ser limpo pelo fallback');
    });

    test('timeout na API da CLI ainda deixa o fallback rodar', () async {
      await writeHistory();
      final snapshot = await const ClaudeProvider().read(
        ProviderContext(
          paths: AppPaths(temp),
          http: MockClient((_) => Completer<http.Response>().future),
          process: FakeProcessRunner(),
          env: env(),
          now: () => clock,
          log: (_) {},
          budget: ReadBudget(const Duration(milliseconds: 300)),
        ),
      );
      expect(snapshot.source, 'claude-desktop-history');
    });
  });

  group('antigravity', () {
    late File hub;

    setUp(() async {
      final daemon = Directory('${temp.path}/.gemini/antigravity/daemon');
      await daemon.create(recursive: true);
      hub = File('${daemon.path}/hub_1.json');
      await hub.writeAsString(
        jsonEncode({
          'pid': 1234,
          'httpPort': 49195,
          'httpsPort': 0,
          'csrfToken': 'csrf',
        }),
      );
    });

    ScriptedProcessRunner tableRunner(String name) =>
        ScriptedProcessRunner((exe, args) {
          if (exe == 'tasklist' && args.contains('CSV')) {
            return ProcessResultData(
              exitCode: 0,
              stdout: '"$name.exe","1234","Console","1","1 K"\r\n',
              stderr: '',
            );
          }
          if (exe == 'ps') {
            return ProcessResultData(
              exitCode: 0,
              stdout: '1234 /opt/antigravity/$name\n',
              stderr: '',
            );
          }
          return null;
        });

    ProviderContext ctx(http.Client client, ProcessRunner runner) =>
        ProviderContext(
          paths: AppPaths(temp),
          http: client,
          process: runner,
          env: {'HOME': temp.path, 'USERPROFILE': temp.path},
          now: () => clock,
          log: (_) {},
        );

    test('ids únicos entre grupos; ids já únicos ficam estáveis', () async {
      final body = jsonEncode({
        'groups': [
          {
            'displayName': 'Gemini Models',
            'buckets': [
              {'bucketId': '5h', 'window': '5h', 'remainingFraction': 0.5},
              {'bucketId': 'gemini-weekly', 'remainingFraction': 0.9},
            ],
          },
          {
            'displayName': 'Claude Models',
            'buckets': [
              {'bucketId': '5h', 'window': '5h', 'remainingFraction': 0.2},
            ],
          },
        ],
      });
      final runner = tableRunner('language_server_windows_x64');
      final snapshot = await const AntigravityProvider().read(
        ctx(MockClient((_) async => http.Response(body, 200)), runner),
      );
      final ids = snapshot.windows.map((w) => w.id).toList();
      expect(ids.toSet(), hasLength(3));
      expect(ids, contains('gemini-weekly'));
      expect(ids, containsAll(['gemini-models:5h', 'claude-models:5h']));
      // Uma listagem só, sem tasklist por PID.
      expect(runner.calls.where((c) => c.contains('PID eq')), isEmpty);
    });

    test('PID reaproveitado por outro programa conta como morto', () async {
      await expectLater(
        const AntigravityProvider().read(
          ctx(
            MockClient((_) async => http.Response('{}', 200)),
            tableRunner('notepad'),
          ),
        ),
        throwsA(
          isA<QdeckException>().having(
            (e) => e.code,
            'code',
            QdeckErrorCode.providerNotRunning,
          ),
        ),
      );
    });
  });

  group('opencode', () {
    late File db;

    setUp(() async {
      final dataDir = Directory('${temp.path}/home/.local/share/opencode');
      await dataDir.create(recursive: true);
      db = File('${dataDir.path}/opencode.db');
    });

    ProviderContext ctx() => ProviderContext(
      paths: AppPaths(temp),
      http: MockClient((_) async => http.Response('{}', 200)),
      process: FakeProcessRunner(),
      env: {'HOME': '${temp.path}/home', 'USERPROFILE': '${temp.path}/home'},
      now: () => clock,
      log: (_) {},
    );

    test(
      'banco ilegível vira credentialUnreadable, não AUTH_MISSING',
      () async {
        await db.writeAsString('isto não é um banco sqlite, é lixo ' * 40);
        await expectLater(
          const OpenCodeProvider().read(ctx()),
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

    test(
      'banco travado por escrita (SQLITE_BUSY) é credentialUnreadable',
      () async {
        final writer = sqlite3.open(db.path);
        writer.execute(
          'CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT, '
          'value TEXT, active INTEGER)',
        );
        writer.execute('BEGIN EXCLUSIVE;');
        addTearDown(() {
          try {
            writer.execute('ROLLBACK;');
          } catch (_) {}
          writer.close();
        });
        await expectLater(
          const OpenCodeProvider().read(ctx()),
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
  });
}
