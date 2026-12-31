import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';
import 'support/sample.dart';

/// `which` que passa a responder depois — simula instalar o binário com o app
/// aberto.
class _FlakyWhichRunner implements ProcessRunner {
  bool installed = false;

  @override
  Future<ProcessResultData> run(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    Duration timeout = const Duration(seconds: 10),
    String? workingDirectory,
  }) async {
    if (executable == 'which' || executable == 'where') {
      if (!installed) {
        return const ProcessResultData(exitCode: 1, stdout: '', stderr: '');
      }
      return ProcessResultData(
        exitCode: 0,
        stdout:
            '/usr/local/bin/${args.isEmpty ? 'x' : args.first.split(':').last}\n',
        stderr: '',
      );
    }
    if (executable == 'ps') {
      return const ProcessResultData(exitCode: 0, stdout: '', stderr: '');
    }
    return const ProcessResultData(exitCode: 1, stdout: '', stderr: '');
  }

  @override
  Future<ProcessSession> start(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
  }) async => throw UnimplementedError();
}

class _DiscoveryAdapter implements ProviderAdapter {
  @override
  ProviderId get id => ProviderId.opencode;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) async {
    final path = await ctx.discovery.firstBinary(['codex']);
    return DetectionResult(
      provider: id,
      detected: path != null,
      surfaces: [
        SurfaceState(
          surface: ProviderSurface.cli,
          installed: path != null,
          location: path,
        ),
      ],
    );
  }

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async =>
      sampleSnapshot(used: 1);

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async => const [];
}

class _FakeAdapter implements ProviderAdapter {
  int calls = 0;
  bool fail = false;
  bool rateLimit = false;
  int retryAfterSeconds = 120;
  String? rateLimitRetryAt;
  Object? throwable;

  @override
  ProviderId get id => ProviderId.opencode;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) async =>
      const DetectionResult(provider: ProviderId.opencode, detected: true);

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async {
    calls++;
    if (throwable != null) throw throwable!;
    if (rateLimit) {
      throw QdeckException(
        code: QdeckErrorCode.rateLimited,
        provider: ProviderId.opencode,
        message: 'slow down',
        details: rateLimitRetryAt != null
            ? {'retryAt': rateLimitRetryAt}
            : {'retryAfterSeconds': retryAfterSeconds},
      );
    }
    if (fail) {
      throw const QdeckException(
        code: QdeckErrorCode.network,
        provider: ProviderId.opencode,
        message: 'offline',
      );
    }
    return sampleSnapshot(used: calls * 10.0);
  }

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async => const [];
}

/// Leitura presa no [gate]: conta quantas vezes foi iniciada.
class _GatedAdapter implements ProviderAdapter {
  _GatedAdapter(
    this.gate, {
    this.providerId = ProviderId.opencode,
    this.detectGate,
  });

  final Completer<void> gate;
  final Completer<void>? detectGate;
  final ProviderId providerId;
  int reads = 0;
  int detects = 0;

  @override
  ProviderId get id => providerId;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) async {
    detects++;
    if (detectGate != null) await detectGate!.future;
    return DetectionResult(provider: providerId, detected: true);
  }

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async {
    reads++;
    await gate.future;
    return sampleSnapshot(provider: providerId, used: 42);
  }

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async => const [];
}

/// Leitura que nunca volta; registra o cancelamento pelo token.
class _CancelAwareAdapter implements ProviderAdapter {
  bool cancelled = false;

  @override
  ProviderId get id => ProviderId.opencode;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) async =>
      const DetectionResult(provider: ProviderId.opencode, detected: true);

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async {
    ctx.cancellation.onCancel(() => cancelled = true);
    return Completer<ProviderSnapshot>().future;
  }

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async => const [];
}

void main() {
  late Directory temp;
  late _FakeAdapter adapter;
  late DefaultQuotaService service;
  late SnapshotCache cache;
  late DateTime clock;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_service_');
    final paths = AppPaths(temp);
    final configStore = ConfigStore(paths.configFile);
    await configStore.save(AppConfig.defaults());
    adapter = _FakeAdapter();
    clock = DateTime.utc(2026, 11, 8, 12);
    cache = SnapshotCache();
    service = DefaultQuotaService(
      paths: paths,
      cache: cache,
      configStore: configStore,
      historyStore: null,
      httpClient: MockClient((_) async => http.Response('{}', 200)),
      processRunner: FakeProcessRunner(),
      env: const {},
      now: () => clock,
      log: (_) {},
      adapters: [adapter],
    );
  });

  tearDown(() async {
    await service.dispose();
    await temp.delete(recursive: true);
  });

  test('uses cache within ttl and refresh bypasses it', () async {
    final first = await service.snapshot();
    expect(first.results, hasLength(1));
    expect(adapter.calls, 1);

    final cached = await service.snapshot();
    expect(cached.results.first.windows.first.usedPercent, 10);
    expect(adapter.calls, 1);

    final refreshed = await service.refresh();
    expect(refreshed.results.first.windows.first.usedPercent, 20);
    expect(adapter.calls, 2);
  });

  test('falls back to stale cache on error', () async {
    await service.snapshot();
    adapter.fail = true;
    final result = await service.snapshot(noCache: true);
    final snapshot = result.results.first;
    expect(snapshot.stale, isTrue);
    expect(snapshot.errors, isNotEmpty);
    expect(snapshot.windows.first.usedPercent, 10);
  });

  test('falha de transporte vira NETWORK', () async {
    adapter.throwable = const SocketException('sem rota');
    final result = await service.snapshot();
    expect(result.results.first.errors.first.code, 'NETWORK');

    adapter.throwable = http.ClientException('proxy fechou');
    final again = await service.snapshot(noCache: true);
    expect(again.results.first.errors.first.code, 'NETWORK');
  });

  test('JSON inválido vira SCHEMA_CHANGED', () async {
    adapter.throwable = const FormatException('Unexpected character');
    final result = await service.snapshot();
    expect(result.results.first.errors.first.code, 'SCHEMA_CHANGED');
  });

  test(
    'erro desconhecido vira mensagem amigável, tipo só em details',
    () async {
      adapter.throwable = StateError('boom');
      final result = await service.snapshot();
      final error = result.results.first.errors.first;
      expect(error.message, contains('Falha ao consultar'));
      expect(error.message, isNot(contains('StateError')));
      expect(error.details?['runtimeType'], 'StateError');
    },
  );

  test('FileSystemException vira CREDENTIAL_UNREADABLE amigável', () async {
    adapter.throwable = FileSystemException('denied', '/home/user/secret');
    final result = await service.snapshot();
    final error = result.results.first.errors.first;
    expect(error.code, 'CREDENTIAL_UNREADABLE');
    expect(error.message, contains('dados locais'));
    expect(error.message, isNot(contains('FileSystemException')));
    expect(error.message, isNot(contains('secret')));
  });

  test('detect(force) revalida binário instalado depois da abertura', () async {
    final runner = _FlakyWhichRunner();
    final refreshable = DefaultQuotaService(
      paths: AppPaths(temp),
      cache: cache,
      configStore: ConfigStore(File('${temp.path}/config.json')),
      historyStore: null,
      httpClient: MockClient((_) async => http.Response('{}', 200)),
      processRunner: runner,
      env: const {},
      now: () => clock,
      log: (_) {},
      adapters: [_DiscoveryAdapter()],
    );
    addTearDown(refreshable.dispose);

    final before = await refreshable.detect();
    expect(before.single.detected, isFalse);

    runner.installed = true;
    final after = await refreshable.detect();
    expect(after.single.detected, isTrue);
    expect(after.single.surfaces.single.location, contains('codex'));
  });

  test(
    'refresh(forceDetect: true) revalida sem precisar de detect()',
    () async {
      final runner = _FlakyWhichRunner();
      final refreshable = DefaultQuotaService(
        paths: AppPaths(temp),
        cache: cache,
        configStore: ConfigStore(File('${temp.path}/config.json')),
        historyStore: null,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        processRunner: runner,
        env: const {},
        now: () => clock,
        log: (_) {},
        adapters: [_DiscoveryAdapter()],
      );
      addTearDown(refreshable.dispose);

      final before = await refreshable.refresh();
      expect(before.results.single.errors.first.code, 'NOT_INSTALLED');
      expect(before.results.single.windows, isEmpty);

      runner.installed = true;

      // Refresh comum continua usando a detecção em cache (5 min).
      final stillCached = await refreshable.refresh();
      expect(stillCached.results.single.errors.first.code, 'NOT_INSTALLED');

      final forced = await refreshable.refresh(forceDetect: true);
      expect(forced.results.single.errors, isEmpty);
      expect(forced.results.single.windows, isNotEmpty);
    },
  );

  test('updateConfig normaliza antes de gravar', () async {
    final saved = await service.updateConfig(
      AppConfig(
        providers: const {'opencode': true},
        refreshSeconds: -5,
        retentionDays: 0,
        warningThreshold: 95,
        criticalThreshold: 80,
      ),
    );
    expect(saved.refreshSeconds, 0);
    expect(saved.retentionDays, 1);
    expect(saved.warningThreshold, 95);
    expect(saved.criticalThreshold, 96);

    final stored = await service.getConfig();
    expect(stored.retentionDays, 1);
    expect(stored.criticalThreshold, 96);
  });

  group('single-flight e cancelamento', () {
    DefaultQuotaService gatedService(List<ProviderAdapter> adapters) {
      final svc = DefaultQuotaService(
        paths: AppPaths(temp),
        cache: SnapshotCache(),
        configStore: ConfigStore(File('${temp.path}/config2.json')),
        historyStore: null,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        processRunner: FakeProcessRunner(),
        env: const {},
        now: () => clock,
        log: (_) {},
        adapters: adapters,
      );
      addTearDown(svc.dispose);
      return svc;
    }

    test('snapshot concorrente idêntico faz uma leitura só', () async {
      final gate = Completer<void>();
      final gated = _GatedAdapter(gate);
      final svc = gatedService([gated]);

      final f1 = svc.snapshot(noCache: true);
      final f2 = svc.snapshot(noCache: true);
      final f3 = svc.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(gated.reads, 1);

      gate.complete();
      final results = await Future.wait([f1, f2, f3]);
      expect(gated.reads, 1);
      expect(gated.detects, 1);
      expect(results.every((r) => identical(r, results.first)), isTrue);
      expect(results.first.results.single.windows.single.usedPercent, 42);
    });

    test('provedores distintos concorrentes não se fundem', () async {
      final gate = Completer<void>();
      final a = _GatedAdapter(gate);
      final b = _GatedAdapter(gate, providerId: ProviderId.codex);
      final svc = gatedService([a, b]);

      final f1 = svc.snapshot(providers: {ProviderId.opencode}, noCache: true);
      final f2 = svc.snapshot(providers: {ProviderId.codex}, noCache: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(a.reads, 1);
      expect(b.reads, 1);

      gate.complete();
      final results = await Future.wait([f1, f2]);
      expect(results[0].results.single.provider, ProviderId.opencode);
      expect(results[1].results.single.provider, ProviderId.codex);
    });

    test('detect concorrente compartilha a sondagem', () async {
      final gate = Completer<void>();
      final gated = _GatedAdapter(gate, detectGate: gate);
      final svc = gatedService([gated]);

      final f1 = svc.detect();
      final f2 = svc.detect();
      final f3 = svc.detect();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(gated.detects, 1);

      gate.complete();
      final results = await Future.wait([f1, f2, f3]);
      expect(gated.detects, 1);
      expect(results.first.single.detected, isTrue);
    });

    test('timeout externo cancela o token da leitura', () async {
      final adapter = _CancelAwareAdapter();
      final svc = DefaultQuotaService(
        paths: AppPaths(temp),
        cache: SnapshotCache(),
        configStore: ConfigStore(File('${temp.path}/config2.json')),
        historyStore: null,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        processRunner: FakeProcessRunner(),
        env: const {},
        now: () => clock,
        log: (_) {},
        adapters: [adapter],
        providerBudget: const Duration(milliseconds: 100),
      );
      addTearDown(svc.dispose);

      final result = await svc.snapshot(noCache: true);
      expect(adapter.cancelled, isTrue);
      expect(result.results.single.errors.first.code, 'NETWORK');
    });
  });

  test('429 aplica backoff e não chama o adapter durante o bloqueio', () async {
    adapter.rateLimit = true;
    final first = await service.snapshot();
    expect(adapter.calls, 1);
    expect(first.results.first.errors.first.code, 'RATE_LIMITED');
    final retryAt = parseDate(
      first.results.first.errors.first.details?['retryAt'],
    );
    expect(retryAt, isNotNull);
    expect(retryAt!.isAfter(DateTime.utc(2026, 11, 8, 12)), isTrue);

    // Refresh manual também respeita o bloqueio (Retry-After de 120 s).
    final second = await service.refresh();
    expect(adapter.calls, 1);
    expect(second.results.first.errors.first.code, 'RATE_LIMITED');
  });

  test('Retry-After absurdo tem teto de 1h com jitter de ±20%', () async {
    adapter.rateLimit = true;
    adapter.retryAfterSeconds = 864000; // 10 dias
    final result = await service.snapshot(noCache: true);
    final info = result.results.single.errors.first;
    expect(info.code, 'RATE_LIMITED');
    final secs = info.details!['retryAfterSeconds'] as int;
    expect(secs, allOf(greaterThanOrEqualTo(2880), lessThanOrEqualTo(4320)));
    final until = cache.backoffUntil(ProviderId.opencode, now: clock)!;
    expect(
      until.difference(clock).inSeconds,
      allOf(greaterThanOrEqualTo(2880), lessThanOrEqualTo(4320)),
    );
  });

  test('Retry-After em HTTP-date usa o relógio injetado', () async {
    adapter.rateLimit = true;
    adapter.rateLimitRetryAt = formatDate(
      clock.add(const Duration(seconds: 120)),
    );
    final result = await service.snapshot(noCache: true);
    final info = result.results.single.errors.first;
    final secs = info.details!['retryAfterSeconds'] as int;
    expect(secs, allOf(greaterThanOrEqualTo(96), lessThanOrEqualTo(144)));
  });

  test('backoff expira e o próximo fetch volta a funcionar', () async {
    adapter.rateLimit = true;
    await service.snapshot();
    expect(adapter.calls, 1);
    await service.refresh();
    expect(adapter.calls, 1);

    clock = clock.add(const Duration(minutes: 3));
    adapter.rateLimit = false;
    final after = await service.refresh();
    expect(adapter.calls, 2);
    expect(after.results.first.errors, isEmpty);
    expect(cache.backoffUntil(ProviderId.opencode, now: clock), isNull);
  });
}
