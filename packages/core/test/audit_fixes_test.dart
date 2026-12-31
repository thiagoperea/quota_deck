import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_core/src/discovery.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late Directory temp;
  final clock = DateTime.utc(2026, 11, 8, 12);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_audit_');
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  test('lock impossível de criar respeita waitTimeout', () async {
    final target = File('${temp.path}/cache.json');
    // Diretório no lugar do `.lock`: o create falha e o delete de roubo também.
    await Directory('${target.path}.lock').create();
    await expectLater(
      acquireExclusiveLock(
        target,
        // Sem isso o diretório recém-criado não é "velho" e o roubo, que é
        // onde o laço girava, nem é tentado.
        stealAfter: Duration.zero,
        waitTimeout: const Duration(milliseconds: 200),
      ),
      throwsA(isA<Exception>()),
    );
  }, timeout: const Timeout(Duration(seconds: 5)));

  Future<ProviderSnapshot> readClaude({
    required Duration sampleAge,
    required bool withCreds,
  }) async {
    final creds = File('${temp.path}/credentials.json');
    if (withCreds) {
      await creds.writeAsString(
        jsonEncode({
          'claudeAiOauth': {
            'accessToken': 'claude-test-token',
            'expiresAt': 1795000000000,
          },
        }),
      );
    }
    final data = Directory('${temp.path}/local/Claude-Data/claude_test');
    await data.create(recursive: true);
    await File('${data.path}/plan-usage-history.json').writeAsString(
      jsonEncode({
        'samples': [
          {
            't': clock.subtract(sampleAge).millisecondsSinceEpoch,
            'u': {'fh': 100, 'sd': 10},
          },
        ],
      }),
    );
    return const ClaudeProvider().read(
      ProviderContext(
        paths: AppPaths(temp),
        http: MockClient((_) async => http.Response('{}', 401)),
        process: FakeProcessRunner(),
        env: {
          'HOME': '${temp.path}/home',
          'USERPROFILE': '${temp.path}/home',
          'LOCALAPPDATA': '${temp.path}/local',
          'QDECK_CLAUDE_CREDS': creds.path,
        },
        now: () => clock,
        log: (_) {},
      ),
    );
  }

  test('401 não fica escondido atrás do histórico', () async {
    final snapshot = await readClaude(
      sampleAge: const Duration(minutes: 10),
      withCreds: true,
    );
    expect(snapshot.source, 'claude-desktop-history');
    expect(snapshot.errors.single.code, QdeckErrorCode.authExpired.wireName);
  });

  test('amostra mais velha que a janela é descartada', () async {
    final snapshot = await readClaude(
      sampleAge: const Duration(hours: 6),
      withCreds: true,
    );
    expect(snapshot.windows.map((w) => w.id), ['desktop_seven_day']);
  });

  test('histórico inteiro vencido vira erro', () async {
    await expectLater(
      readClaude(sampleAge: const Duration(days: 40), withCreds: true),
      throwsA(isA<QdeckException>()),
    );
  });

  test('sem token, o histórico recente segue sem erro', () async {
    final snapshot = await readClaude(
      sampleAge: const Duration(minutes: 10),
      withCreds: false,
    );
    expect(snapshot.errors, isEmpty);
  });

  test(
    'fallback com erro não substitui leitura mais recente em cache',
    () async {
      var failing = false;
      final service = DefaultQuotaService(
        paths: AppPaths(temp),
        cache: SnapshotCache(),
        configStore: ConfigStore(File('${temp.path}/config.json')),
        historyStore: null,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        processRunner: FakeProcessRunner(),
        adapters: [
          _HistoryFallback(
            () => failing,
            DateTime.now().toUtc().subtract(const Duration(hours: 1)),
          ),
        ],
        env: const {},
        now: () => DateTime.now().toUtc(),
        log: (_) {},
      );
      Future<ProviderSnapshot> fetch() async => (await service.snapshot(
        providers: {ProviderId.claude},
        noCache: true,
      )).results.single;

      expect((await fetch()).source, 'api');
      failing = true;
      final snapshot = await fetch();
      expect(snapshot.source, 'api');
      expect(snapshot.stale, isTrue);
      expect(snapshot.errors.single.code, QdeckErrorCode.authExpired.wireName);
    },
  );

  test('which no Windows não procura no diretório atual', () async {
    final runner = ScriptedProcessRunner((_, _) => null);
    await SystemDiscovery(runner).which('codex');
    expect(runner.calls.single, r'where $PATH:codex');
  }, testOn: 'windows');

  test('ferramentas do Windows são chamadas pelo caminho completo', () {
    for (final tool in ['where', 'tasklist', 'taskkill', 'cmd', 'reg']) {
      expect(
        systemExecutable(tool).toLowerCase(),
        endsWith('\\system32\\$tool.exe'),
      );
    }
    expect(systemExecutable('codex'), 'codex');
  }, testOn: 'windows');
}

class _HistoryFallback implements ProviderAdapter {
  _HistoryFallback(this.failing, this.sampledAt);

  final bool Function() failing;
  final DateTime sampledAt;

  @override
  ProviderId get id => ProviderId.claude;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) async =>
      const DetectionResult(provider: ProviderId.claude, detected: true);

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async => ProviderSnapshot(
    provider: id,
    account: const AccountInfo(label: 'Claude'),
    windows: const [],
    source: failing() ? 'history' : 'api',
    sourceId: failing() ? 'history' : 'api',
    fetchedAt: failing() ? sampledAt : DateTime.now().toUtc(),
    errors: [
      if (failing())
        QdeckException(
          code: QdeckErrorCode.authExpired,
          provider: id,
          message: 'expirado',
        ).toInfo(),
    ],
  );

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async => const [];
}
