import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:quota_deck/src/api/local_quota_api.dart';
import 'package:quota_deck/src/api/quota_api.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

class _FakeQuotaService implements QuotaService {
  AppConfig config = AppConfig.defaults();
  int refreshCalls = 0;

  SnapshotEnvelope _envelope() => SnapshotEnvelope(
    generatedAt: DateTime.utc(2026, 11, 8, 12),
    results: [
      ProviderSnapshot(
        provider: ProviderId.opencode,
        account: const AccountInfo(label: 'OpenCode Go', plan: 'Go'),
        windows: [
          QuotaWindow(
            id: 'rolling',
            label: 'Rolling 5h',
            kind: WindowKind.rolling,
            usedPercent: 4,
            remainingPercent: 96,
            resetsAt: DateTime.utc(2026, 11, 8, 18),
            status: QuotaStatus.ok,
            source: SourceKind.api,
          ),
        ],
        source: 'test',
        fetchedAt: DateTime.utc(2026, 11, 8, 12),
        confidence: Confidence.high,
      ),
    ],
  );

  @override
  Future<SnapshotEnvelope> snapshot({
    Set<ProviderId>? providers,
    bool noCache = false,
    bool includeDisabled = false,
  }) async => _envelope();

  @override
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  }) async {
    refreshCalls++;
    return _envelope();
  }

  @override
  Future<List<DetectionResult>> detect() async => const [];

  @override
  Future<List<DoctorCheck>> doctor() async => const [];

  @override
  Future<AppConfig> getConfig() async => config;

  @override
  Future<AppConfig> updateConfig(AppConfig next) async {
    config = next;
    return config;
  }

  @override
  Future<HistorySummary> history({
    required ProviderId provider,
    required String windowId,
    Duration window = const Duration(hours: 24),
  }) async => HistorySummary(
    provider: provider,
    windowId: windowId,
    samples: const [],
    burnRatePerHour: 0,
  );

  @override
  Future<void> dispose() async {}
}

void main() {
  late Directory temp;
  late _FakeQuotaService fake;
  late LocalQuotaApi api;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_local_api_');
    fake = _FakeQuotaService();
    api = LocalQuotaApi(
      paths: AppPaths(temp),
      serviceFactory: (_) async => fake,
    );
  });

  tearDown(() async {
    api.close();
    await temp.delete(recursive: true);
  });

  test('fetchSummary usa o core local e monta meta', () async {
    final summary = await api.fetchSummary();
    expect(summary.envelope.results.single.provider, ProviderId.opencode);
    expect(summary.envelope.results.single.windows.single.usedPercent, 4);
    expect(summary.config.refreshSeconds, 60);
    expect(summary.meta.dataDir, isNotNull);
    expect(summary.meta.providers, hasLength(4));
  });

  test('refresh, settings e history delegam ao serviço', () async {
    await api.refresh(provider: ProviderId.opencode);
    expect(fake.refreshCalls, 1);

    final saved = await api.saveSettings(
      fake.config.copyWith(theme: 'light', refreshSeconds: 120),
    );
    expect(saved.theme, 'light');
    expect(saved.refreshSeconds, 120);

    final history = await api.fetchHistory(
      provider: ProviderId.opencode,
      windowId: 'rolling',
    );
    expect(history.windowId, 'rolling');
  });

  test('worker em isolate próprio responde e persiste configuração', () async {
    final dir = await Directory.systemTemp.createTemp('qdeck-worker');
    final worker = LocalQuotaApi(paths: AppPaths(dir));
    try {
      final config = await worker.fetchSettings();
      expect(config.refreshSeconds, greaterThan(0));

      final saved = await worker.saveSettings(
        config.copyWith(refreshSeconds: 90),
      );
      expect(saved.refreshSeconds, 90);

      final again = await worker.fetchSettings();
      expect(again.refreshSeconds, 90);
    } finally {
      await worker.close();
      await dir.delete(recursive: true);
    }
  });

  test('friendlyCoreError traduz tipos crus e preserva mensagens boas', () {
    expect(
      friendlyCoreError(const ApiException('Configuração inválida.')),
      'Configuração inválida.',
    );

    final fs = friendlyCoreError(
      FileSystemException('denied', '/home/user/.codex/auth.json'),
    );
    expect(fs, contains('dados locais'));
    expect(fs, isNot(contains('FileSystemException')));

    final socket = friendlyCoreError(SocketException('no route'));
    expect(socket, contains('Sem conexão'));
    expect(socket, isNot(contains('SocketException')));

    final unknown = friendlyCoreError(StateError('boom'));
    expect(unknown, contains('Falha inesperada'));
    expect(unknown, isNot(contains('StateError')));
  });

  group('worker resiliente', workerTests);
}

/// Worker de teste: o comportamento vem do arquivo `mode` no dataDir
/// (`ok`, `crash` ou `hang`), para que cada isolate novo leia o modo atual.
void scriptedWorker(List<Object?> args) {
  final dataDir = args[0] as String;
  final host = args[1] as SendPort;
  final requests = ReceivePort();
  host.send(requests.sendPort);
  requests.listen((message) {
    if (message is! Map) return;
    final id = message['id'];
    if (message['op'] == 'shutdown') {
      requests.close();
      return;
    }
    final mode = File('$dataDir${Platform.pathSeparator}mode')
        .readAsStringSync()
        .trim();
    switch (mode) {
      case 'crash':
        throw StateError('worker quebrou');
      case 'hang':
        return;
      default:
        host.send({
          'id': id,
          'ok': true,
          'data': {'config': AppConfig.defaults().toJson(), 'checks': []},
        });
    }
  });
}

/// Worker serial lento: cada operação leva 400 ms e avisa `started` quando
/// começa de fato (depois de esperar as anteriores da fila).
void slowWorker(List<Object?> args) {
  final host = args[1] as SendPort;
  final requests = ReceivePort();
  host.send(requests.sendPort);
  var chain = Future<void>.value();
  requests.listen((message) {
    if (message is! Map) return;
    chain = chain.then((_) async {
      final id = message['id'];
      final op = message['op']?.toString() ?? '';
      if (op == 'shutdown') {
        requests.close();
        return;
      }
      host.send({'id': id, 'started': true});
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final Map<String, dynamic> data;
      if (op == 'saveSettings') {
        final callArgs = message['args'] as Map;
        data = {'config': callArgs['config']};
      } else if (op == 'settings') {
        data = {'config': AppConfig.defaults().toJson()};
      } else {
        data = {'checks': <Object?>[]};
      }
      host.send({'id': id, 'ok': true, 'data': data});
    });
  });
}

void workerTests() {
  late Directory dir;
  late File mode;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qdeck_worker_script_');
    mode = File('${dir.path}${Platform.pathSeparator}mode');
    await mode.writeAsString('ok');
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('chamadas concorrentes criam um único worker', () async {
    final api = LocalQuotaApi(
      paths: AppPaths(dir),
      workerEntrypoint: scriptedWorker,
    );
    addTearDown(api.close);
    await Future.wait([
      api.fetchSettings(),
      api.fetchSettings(),
      api.fetchDoctor(),
    ]);
    expect(api.spawnCount, 1);
  });

  test('worker que quebra falha na hora e é recriado', () async {
    await mode.writeAsString('crash');
    final api = LocalQuotaApi(
      paths: AppPaths(dir),
      workerEntrypoint: scriptedWorker,
      callTimeout: const Duration(seconds: 30),
    );
    addTearDown(api.close);

    final watch = Stopwatch()..start();
    await expectLater(api.fetchSettings(), throwsA(isA<ApiException>()));
    expect(
      watch.elapsed,
      lessThan(const Duration(seconds: 10)),
      reason: 'não pode esperar o timeout da chamada',
    );

    await mode.writeAsString('ok');
    final config = await api.fetchSettings();
    expect(config.refreshSeconds, greaterThan(0));
    expect(api.spawnCount, 2);
    expect(api.discardedClients, 1);
  });

  test('timeout conta da execução, não do tempo na fila (ack)', () async {
    // Cada op leva 400 ms no worker serial. A segunda passa ~400 ms na fila:
    // sem o ack `started`, o prazo de 650 ms venceria no meio da execução
    // dela (termina aos ~800 ms); com o ack, o prazo recomeça ao executá-la.
    final api = LocalQuotaApi(
      paths: AppPaths(dir),
      workerEntrypoint: slowWorker,
      callTimeout: const Duration(milliseconds: 650),
    );
    addTearDown(api.close);

    final first = api.fetchSettings();
    final second = api.saveSettings(
      AppConfig.defaults().copyWith(refreshSeconds: 90),
    );
    expect((await first).refreshSeconds, 60);
    expect((await second).refreshSeconds, 90);
  });

  test('worker travado é encerrado antes de ser descartado', () async {
    await mode.writeAsString('hang');
    final api = LocalQuotaApi(
      paths: AppPaths(dir),
      workerEntrypoint: scriptedWorker,
      callTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(api.close);

    await expectLater(
      api.fetchSettings(),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          contains('demorou'),
        ),
      ),
    );
    expect(api.discardedClients, 1);

    await mode.writeAsString('ok');
    await api.fetchSettings();
    expect(api.spawnCount, 2);
  });
}
