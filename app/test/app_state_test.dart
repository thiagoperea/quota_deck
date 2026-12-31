import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';
import 'support/review_apis.dart';

import 'package:quota_deck/src/api/quota_api.dart';
import 'package:quota_deck/src/desktop/update_service.dart';
import 'package:quota_deck/src/state/app_state.dart';
import 'package:quota_deck/src/state/envelope_merge.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

/// Fake com falhas alternáveis (refresh/detecção/histórico), para os
/// estados de erro por provedor e por subsistema (Pontos 3 e 8).
class _ToggleFailApi extends ScriptedApi {
  bool shouldFailRefresh = false;
  bool shouldFailDetect = false;
  bool shouldFailHistory = false;

  @override
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  }) async {
    if (shouldFailRefresh) {
      throw const ApiException('Falha simulada no refresh.');
    }
    return super.refresh(provider: provider, forceDetect: forceDetect);
  }

  @override
  Future<List<DetectionResult>> detect() async {
    if (shouldFailDetect) {
      throw const ApiException('Falha simulada na detecção.');
    }
    return super.detect();
  }

  @override
  Future<HistorySummary> fetchHistory({
    required ProviderId provider,
    required String windowId,
    int hours = 24,
  }) async {
    if (shouldFailHistory) {
      throw const ApiException('Falha simulada no histórico.');
    }
    return super.fetchHistory(
      provider: provider,
      windowId: windowId,
      hours: hours,
    );
  }
}

/// API controlada para provar que refreshes concorrentes não são descartados.
class _GatedApi implements QuotaApi {
  int refreshCalls = 0;
  final List<ProviderId?> refreshedProviders = [];
  final List<Completer<void>> gates = [];

  SnapshotEnvelope _envelope() => SnapshotEnvelope(
    generatedAt: DateTime.utc(2026, 11, 10, 12),
    results: [
      ProviderSnapshot(
        provider: ProviderId.opencode,
        account: const AccountInfo(label: 'OpenCode'),
        windows: [
          QuotaWindow(
            id: 'weekly',
            label: 'Semanal (7d)',
            kind: WindowKind.weekly,
            usedPercent: 20,
            remainingPercent: 80,
            status: QuotaStatus.ok,
            source: SourceKind.api,
          ),
        ],
        source: 'test',
        fetchedAt: DateTime.utc(2026, 11, 10, 12),
      ),
    ],
  );

  @override
  Future<SummaryPayload> fetchSummary() async => SummaryPayload(
    envelope: _envelope(),
    config: AppConfig.defaults().copyWith(onboardingCompleted: true),
    meta: const ApiMeta(version: 'test'),
  );

  @override
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  }) async {
    refreshCalls += 1;
    refreshedProviders.add(provider);
    final gate = Completer<void>();
    gates.add(gate);
    await gate.future;
    return _envelope();
  }

  @override
  Future<List<DetectionResult>> detect() async => const [];

  @override
  Future<List<DoctorCheck>> fetchDoctor() async => const [];

  @override
  Future<HistorySummary> fetchHistory({
    required ProviderId provider,
    required String windowId,
    int hours = 24,
  }) async => HistorySummary(
    provider: provider,
    windowId: windowId,
    samples: const [],
    burnRatePerHour: 0,
  );

  @override
  Future<AppConfig> fetchSettings() async => AppConfig.defaults();

  @override
  Future<AppConfig> saveSettings(AppConfig config) async => config;

  @override
  Future<void> close() async {}
}

/// Detecção diz "autenticado" mas a leitura falha por login (caso real do
/// Codex): a UI precisa mostrar o erro, não o check verde.
class _AuthMismatchApi extends FakeQuotaApi {
  @override
  Future<List<DetectionResult>> detect() async => [
    for (final id in ProviderId.values)
      DetectionResult.fromSurfaces(
        provider: id,
        surfaces: const [
          SurfaceState(
            surface: ProviderSurface.desktop,
            installed: true,
            authenticated: true,
          ),
        ],
      ),
  ];

  @override
  Future<SummaryPayload> fetchSummary() async {
    final base = await super.fetchSummary();
    return SummaryPayload(
      envelope: SnapshotEnvelope(
        generatedAt: base.envelope.generatedAt,
        results: [
          for (final result in base.envelope.results)
            result.provider == ProviderId.codex
                ? result.copyWith(
                    surface: ProviderSurface.desktop,
                    errors: const [
                      QdeckErrorInfo(
                        code: 'AUTH_EXPIRED',
                        message: 'Codex retornou 401.',
                      ),
                    ],
                  )
                : result,
        ],
      ),
      config: base.config,
      meta: base.meta,
    );
  }
}

class _FixedUpdateService extends UpdateService {
  String version = '9.0.0';

  @override
  Future<UpdateInfo?> check({
    required String currentVersion,
    Duration timeout = const Duration(seconds: 8),
  }) async => UpdateInfo(
    version: version,
    url: 'https://github.com/thiagoperea/quota_deck/releases/tag/v$version',
  );
}

void main() {
  test('banner de update dispensado não volta para a mesma versão', () async {
    final dir = await Directory.systemTemp.createTemp('qdeck_dismiss_');
    addTearDown(() => dir.delete(recursive: true));
    final store = UpdateDismissalStore(
      File('${dir.path}${Platform.pathSeparator}update_dismissed.json'),
    );
    final service = _FixedUpdateService();

    final first = AppState(
      FakeQuotaApi(),
      updateService: service,
      updateDismissalStore: store,
    );
    addTearDown(first.dispose);
    await first.checkForUpdates(force: true);
    expect(first.update?.version, '9.0.0');
    first.dismissUpdate();
    expect(first.update, isNull);
    // A gravação é em segundo plano: espera o arquivo aparecer.
    for (var i = 0; i < 100 && await store.load() == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    // Nova execução do app: mesma versão continua dispensada.
    final second = AppState(
      FakeQuotaApi(),
      updateService: service,
      updateDismissalStore: store,
    );
    addTearDown(second.dispose);
    await second.checkForUpdates(force: true);
    expect(second.update, isNull);

    // Versão mais nova volta a avisar.
    service.version = '9.1.0';
    await second.checkForUpdates(force: true);
    expect(second.update?.version, '9.1.0');
  });

  test('initialize carrega summary, configurações e histórico', () async {
    final api = FakeQuotaApi();
    final state = AppState(api);
    addTearDown(state.dispose);

    await state.initialize();

    expect(state.loading, isFalse);
    expect(state.error, isNull);
    expect(state.hasData, isTrue);
    expect(state.visibleSnapshots, hasLength(4));
    expect(state.config.theme, 'dark');
    expect(state.tightest?.snapshot.provider, ProviderId.opencode);
    expect(state.tightest?.window.id, 'weekly');
    // KPI "Maior folga" (Ponto 15): janela menos usada do conjunto.
    expect(state.loosest, isNotNull);
    expect(
      state.loosest!.window.usedPercent,
      lessThanOrEqualTo(state.tightest!.window.usedPercent),
    );
    expect(
      state.estimatedAvailablePercent,
      closeTo(100 - state.loosest!.window.usedPercent, 0.001),
    );
    expect(state.nextReset, isNotNull);
    expect(state.nextReset!.snapshot.provider, isNot(ProviderId.codex));
    expect(state.upcomingResets(), isNotEmpty);
    expect(state.estimatedAvailablePercent, isNotNull);
    expect(state.enabledProviderCount, 4);
    expect(state.config.onboardingCompleted, isFalse);

    await state.detectProviders();
    expect(state.detections, hasLength(4));
    expect(state.installedProviders, hasLength(4));
    final claude = state.detectionFor(ProviderId.claude);
    expect(claude, isNotNull);
    expect(claude!.installedSurfaces, isNotEmpty);
  });

  test('primeira execução habilita só provedores detectados', () async {
    final state = AppState(
      FakeQuotaApi(
        installedProviders: {ProviderId.opencode, ProviderId.codex},
        config: AppConfig.defaults().copyWith(
          onboardingCompleted: false,
          refreshSeconds: 0,
        ),
      ),
    );
    addTearDown(state.dispose);

    await state.initialize();
    await state.detectProviders();

    expect(state.config.isEnabled(ProviderId.opencode), isTrue);
    expect(state.config.isEnabled(ProviderId.codex), isTrue);
    expect(state.config.isEnabled(ProviderId.antigravity), isFalse);
    expect(state.config.isEnabled(ProviderId.claude), isFalse);
  });

  test('refresh atualiza o envelope sem perder os cards', () async {
    final api = FakeQuotaApi();
    final state = AppState(api);
    addTearDown(state.dispose);
    await state.initialize();
    final before = state.envelope!.generatedAt;

    await state.refresh();

    expect(state.error, isNull);
    expect(state.envelope!.generatedAt.isAfter(before), isTrue);
    expect(state.visibleSnapshots, hasLength(4));
    expect(state.refreshing, isFalse);
  });

  test('falha inicial vira erro amigável e permite retry', () async {
    final state = AppState(FakeQuotaApi(failSummary: true));
    addTearDown(state.dispose);

    await state.initialize();

    expect(state.loading, isFalse);
    expect(state.hasData, isFalse);
    expect(state.error, contains('Falha simulada'));
    expect(state.visibleSnapshots, isEmpty);
  });

  test('falha no refresh mantém o snapshot anterior', () async {
    final state = AppState(FakeQuotaApi(failRefresh: true));
    addTearDown(state.dispose);
    await state.initialize();
    final before = state.envelope!.generatedAt;

    await state.refresh();

    expect(state.error, contains('Falha simulada'));
    expect(state.envelope!.generatedAt, before);
    expect(state.refreshing, isFalse);
  });

  test('saveSettings persiste no core e reflete no estado', () async {
    final api = FakeQuotaApi();
    final state = AppState(api);
    addTearDown(state.dispose);
    await state.initialize();

    final next = state.config.copyWith(
      refreshSeconds: 120,
      providers: {...state.config.providers, 'opencode': false},
    );
    final saved = await state.saveSettings(next);

    expect(saved, isTrue);
    expect(state.config.refreshSeconds, 120);
    expect(state.config.isEnabled(ProviderId.opencode), isFalse);
    expect(
      state.visibleSnapshots.any(
        (snapshot) => snapshot.provider == ProviderId.opencode,
      ),
      isFalse,
    );
    expect((await api.fetchSettings()).refreshSeconds, 120);
  });

  test('falha ao salvar configurações retorna false e mensagem', () async {
    final state = AppState(FakeQuotaApi(failSettings: true));
    addTearDown(state.dispose);
    await state.initialize();

    final saved = await state.saveSettings(state.config);

    expect(saved, isFalse);
    expect(state.error, contains('Falha simulada'));
    expect(state.saving, isFalse);
  });

  test('loadHistory busca amostras para uma janela', () async {
    final state = AppState(FakeQuotaApi());
    addTearDown(state.dispose);
    await state.initialize();

    final history = await state.loadHistory(
      ProviderId.opencode,
      'rolling-5h',
      hours: 12,
    );

    expect(history, isNotNull);
    expect(history!.samples, hasLength(12));
    expect(history.burnRatePerHour, greaterThan(0));
  });

  test('saveSettings aplica a inicialização automática no sistema', () async {
    bool? applied;
    final state = AppState(
      FakeQuotaApi(),
      onLaunchAtLoginChanged: (enabled) async {
        applied = enabled;
        return true;
      },
    );
    addTearDown(state.dispose);
    await state.initialize();

    await state.saveSettings(state.config.copyWith(launchAtLogin: true));

    expect(applied, isTrue);
    expect(state.config.launchAtLogin, isTrue);
    expect(state.error, isNull);
  });

  test(
    'autostart recusado pelo SO reverte o launchAtLogin (Ponto 17)',
    () async {
      final state = AppState(
        FakeQuotaApi(),
        onLaunchAtLoginChanged: (_) async => false,
      );
      addTearDown(state.dispose);
      await state.initialize();
      expect(state.config.launchAtLogin, isFalse);

      await state.saveSettings(state.config.copyWith(launchAtLogin: true));

      expect(state.config.launchAtLogin, isFalse);
      expect(state.error, contains('inicialização automática'));
    },
  );

  test('detecção explícita liga o detectado sem desligar os demais', () async {
    final state = AppState(
      FakeQuotaApi(
        installedProviders: {ProviderId.opencode, ProviderId.codex},
        config: AppConfig.defaults().copyWith(
          onboardingCompleted: true,
          refreshSeconds: 0,
          providers: const {
            'opencode': false,
            'codex': false,
            'antigravity': true,
            'claude': false,
          },
        ),
      ),
    );
    addTearDown(state.dispose);
    await state.initialize();

    expect(state.config.isEnabled(ProviderId.opencode), isFalse);

    await state.redetect();

    expect(state.config.isEnabled(ProviderId.opencode), isTrue);
    expect(state.config.isEnabled(ProviderId.codex), isTrue);
    expect(state.config.isEnabled(ProviderId.antigravity), isTrue);
  });

  test('ordem e visibilidade personalizadas afetam o painel', () async {
    final state = AppState(FakeQuotaApi());
    addTearDown(state.dispose);
    await state.initialize();

    await state.saveSettings(
      state.config.copyWith(providerOrder: const ['claude', 'opencode']),
    );
    expect(state.visibleSnapshots.first.provider, ProviderId.claude);

    final claude = state.visibleSnapshots.first;
    final windowId = claude.windows.first.id;
    await state.saveSettings(
      state.config.withWindowVisibility(
        ProviderId.claude,
        windowId,
        WindowVisibility.hidden,
      ),
    );

    expect(
      state.windowsFor(claude).any((window) => window.id == windowId),
      isFalse,
    );
  });

  test('ponto 2: oculta fora do risco; sob demanda conta na folga', () async {
    final state = AppState(FakeQuotaApi());
    addTearDown(state.dispose);
    await state.initialize();

    final opencode = state.visibleSnapshots.firstWhere(
      (s) => s.provider == ProviderId.opencode,
    );
    // Sem filtro, a semanal (21%) é a mais apertada do conjunto.
    expect(state.tightest?.window.id, 'weekly');
    expect(state.worstRiskWindow(opencode)?.id, 'weekly');

    // Oculta: sai da folga, do ranking de risco e dos próximos resets.
    await state.saveSettings(
      state.config.withWindowVisibility(
        ProviderId.opencode,
        'weekly',
        WindowVisibility.hidden,
      ),
    );
    expect(state.tightest?.window.id, isNot('weekly'));
    expect(state.worstRiskWindow(opencode)?.id, isNot('weekly'));
    expect(
      state.riskWindowsFor(opencode).any((w) => w.id == 'weekly'),
      isFalse,
    );

    await state.saveSettings(
      state.config.withWindowVisibility(
        ProviderId.opencode,
        'rolling-5h',
        WindowVisibility.hidden,
      ),
    );
    expect(
      state
          .upcomingResets(limit: 20)
          .any(
            (r) =>
                r.snapshot.provider == ProviderId.opencode &&
                r.window.id == 'rolling-5h',
          ),
      isFalse,
    );

    // Sob demanda: recolhida na tela, mas continua contando.
    await state.saveSettings(
      state.config.withWindowVisibility(
        ProviderId.opencode,
        'weekly',
        WindowVisibility.onDemand,
      ),
    );
    expect(state.tightest?.window.id, 'weekly');
    expect(state.worstRiskWindow(opencode)?.id, 'weekly');
  });

  test(
    'ponto 4: resets simultâneos de grupos distintos não deduplicam',
    () async {
      final state = AppState(FakeQuotaApi());
      addTearDown(state.dispose);
      await state.initialize();

      // Fixture: Gemini e Claude/GPT (Antigravity) resetam "5 horas" no mesmo
      // instante — com o grupo na chave de dedup, os dois aparecem.
      final ids = state
          .upcomingResets(limit: 20)
          .where((r) => r.snapshot.provider == ProviderId.antigravity)
          .map((r) => r.window.id)
          .toSet();
      expect(ids, containsAll(<String>['gemini-5h', '3p-5h']));
    },
  );

  test('ponto 3: falha de refresh marca só o provedor tentado', () async {
    final api = _ToggleFailApi();
    final state = AppState(api);
    addTearDown(state.dispose);
    await state.initialize();
    expect(state.anyRefreshFailed, isFalse);

    api.shouldFailRefresh = true;
    await state.refresh(provider: ProviderId.opencode);
    expect(state.refreshFailedFor(ProviderId.opencode), isTrue);
    expect(state.refreshFailedFor(ProviderId.codex), isFalse);
    expect(state.anyRefreshFailed, isTrue);

    // Sucesso do mesmo provedor limpa só ele.
    api.shouldFailRefresh = false;
    await state.refresh(provider: ProviderId.opencode);
    expect(state.refreshFailedFor(ProviderId.opencode), isFalse);
    expect(state.anyRefreshFailed, isFalse);

    // Refresh completo falho marca todos.
    api.shouldFailRefresh = true;
    await state.refresh();
    expect(state.refreshFailedFor(ProviderId.opencode), isTrue);
    expect(state.refreshFailedFor(ProviderId.claude), isTrue);
  });

  test('ponto 8: falha de detecção e de histórico ficam visíveis', () async {
    final api = _ToggleFailApi()..shouldFailDetect = true;
    final state = AppState(api);
    addTearDown(state.dispose);
    await state.initialize();

    // initialize roda a detecção na 1ª execução: a falha não é engolida.
    expect(state.detectionError, contains('detectar'));

    api.shouldFailDetect = false;
    await state.redetect();
    expect(state.detectionError, isNull);

    api.shouldFailHistory = true;
    final failed = await state.loadHistory(ProviderId.opencode, 'weekly');
    expect(failed, isNull);
    expect(state.historyFailed, isTrue);

    api.shouldFailHistory = false;
    final ok = await state.loadHistory(ProviderId.opencode, 'weekly');
    expect(ok, isNotNull);
    expect(state.historyFailed, isFalse);
  });

  test(
    'ponto 10: isRefreshingProvider reflete o refresh em andamento',
    () async {
      final api = _GatedApi();
      final state = AppState(api);
      addTearDown(state.dispose);
      await state.initialize();
      expect(state.isRefreshingProvider(ProviderId.opencode), isFalse);

      final pending = state.refresh(provider: ProviderId.opencode);
      await Future<void>.delayed(Duration.zero);
      expect(state.isRefreshingProvider(ProviderId.opencode), isTrue);
      expect(state.isRefreshingProvider(ProviderId.codex), isFalse);

      api.gates.first.complete();
      await pending;
      expect(state.isRefreshingProvider(ProviderId.opencode), isFalse);
    },
  );

  test('refresh concorrente espera e dispara uma segunda rodada', () async {
    final api = _GatedApi();
    final state = AppState(api);
    addTearDown(state.dispose);
    await state.initialize();

    final first = state.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(api.refreshCalls, 1);

    // Chega durante a primeira rodada: não pode ser descartado.
    final concurrent = state.refresh();
    api.gates.first.complete();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(
      api.refreshCalls,
      2,
      reason: 'o pedido concorrente deve gerar uma nova rodada',
    );

    api.gates.last.complete();
    await Future.wait([first, concurrent]);
    expect(state.refreshing, isFalse);
    expect(state.error, isNull);
  });

  test(
    'detecção não contradiz a leitura: superfície com erro vira sem login',
    () async {
      final state = AppState(_AuthMismatchApi());
      await state.initialize();

      final codex = state.detectionFor(ProviderId.codex);
      expect(codex, isNotNull);
      expect(codex!.authenticated, isFalse);
      expect(codex.surfaces.first.authenticated, isFalse);
      expect(codex.surfaces.first.reason, contains('Login necessário'));

      final opencode = state.detectionFor(ProviderId.opencode);
      expect(opencode!.authenticated, isTrue);
    },
  );

  group('refresh de um provedor', () {
    test('o fake espelha o core: devolve só o provedor pedido', () async {
      final api = FakeQuotaApi();
      final partial = await api.refresh(provider: ProviderId.codex);
      expect(partial.results.map((s) => s.provider).toSet(), {
        ProviderId.codex,
      });
    });

    test('mantém os outros provedores no envelope', () async {
      final api = FakeQuotaApi();
      final state = AppState(api);
      addTearDown(state.dispose);
      await state.initialize();
      final order = [
        for (final snapshot in state.envelope!.results) snapshot.provider,
      ];
      final claudeBefore = state.envelope!.byProvider(ProviderId.claude)!;
      final opencodeBefore = state.envelope!.byProvider(ProviderId.opencode)!;

      await state.refresh(provider: ProviderId.opencode);

      expect(state.error, isNull);
      expect([
        for (final snapshot in state.envelope!.results) snapshot.provider,
      ], order);
      expect(state.visibleSnapshots, hasLength(4));
      expect(
        state.envelope!.byProvider(ProviderId.claude)!.fetchedAt,
        claudeBefore.fetchedAt,
      );
      expect(
        state.envelope!
            .byProvider(ProviderId.opencode)!
            .fetchedAt
            .isAfter(opencodeBefore.fetchedAt),
        isTrue,
      );
    });

    test('merge refaz os erros e preserva erros globais', () {
      ProviderSnapshot snap(ProviderId id, {List<QdeckErrorInfo>? errors}) =>
          ProviderSnapshot(
            provider: id,
            account: AccountInfo(label: id.displayName),
            windows: const [],
            source: 'test',
            fetchedAt: DateTime.utc(2026, 1, 1),
            errors: errors ?? const [],
          );
      const global = QdeckErrorInfo(code: 'CONFIG', message: 'global');
      const oldCodex = QdeckErrorInfo(code: 'NETWORK', message: 'offline');
      const newCodex = QdeckErrorInfo(code: 'AUTH_EXPIRED', message: '401');
      const claudeErr = QdeckErrorInfo(code: 'RATE_LIMITED', message: '429');
      final previous = SnapshotEnvelope(
        generatedAt: DateTime.utc(2026, 1, 1),
        results: [
          snap(ProviderId.claude, errors: [claudeErr]),
          snap(ProviderId.codex, errors: [oldCodex]),
          snap(ProviderId.opencode),
        ],
        errors: const [global, claudeErr, oldCodex],
      );
      final fresh = SnapshotEnvelope(
        generatedAt: DateTime.utc(2026, 1, 2),
        results: [
          snap(ProviderId.codex, errors: [newCodex]),
        ],
        errors: const [newCodex],
      );

      final merged = mergeRefreshedEnvelope(
        previous: previous,
        fresh: fresh,
        provider: ProviderId.codex,
      );

      expect(merged.generatedAt, DateTime.utc(2026, 1, 2));
      expect(
        [for (final s in merged.results) s.provider],
        [ProviderId.claude, ProviderId.codex, ProviderId.opencode],
      );
      expect(merged.byProvider(ProviderId.codex)!.errors, [newCodex]);
      expect(merged.errors.map((e) => e.code), [
        'CONFIG',
        'RATE_LIMITED',
        'AUTH_EXPIRED',
      ]);

      // Refresh completo substitui tudo.
      expect(
        mergeRefreshedEnvelope(
          previous: previous,
          fresh: fresh,
          provider: null,
        ),
        same(fresh),
      );
    });
  });

  group('fila de refresh', () {
    test('refresh completo pendente não é rebaixado por um parcial', () async {
      final api = _GatedApi();
      final state = AppState(api);
      addTearDown(state.dispose);
      await state.initialize();

      final first = state.refresh(provider: ProviderId.claude);
      await Future<void>.delayed(Duration.zero);
      final full = state.refresh();
      final single = state.refresh(provider: ProviderId.codex);
      api.gates.first.complete();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(api.refreshedProviders, [ProviderId.claude, null]);

      api.gates.last.complete();
      await Future.wait([first, full, single]);
      expect(api.refreshedProviders, [ProviderId.claude, null]);
      expect(state.refreshing, isFalse);
    });

    test('pedidos parciais distintos são todos atendidos', () async {
      final api = _GatedApi();
      final state = AppState(api);
      addTearDown(state.dispose);
      await state.initialize();

      final first = state.refresh(provider: ProviderId.claude);
      await Future<void>.delayed(Duration.zero);
      final a = state.refresh(provider: ProviderId.codex);
      final b = state.refresh(provider: ProviderId.opencode);
      for (var i = 0; i < 50 && state.refreshing; i++) {
        for (final gate in api.gates) {
          if (!gate.isCompleted) gate.complete();
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future.wait([first, a, b]);
      expect(api.refreshedProviders, [
        ProviderId.claude,
        ProviderId.codex,
        ProviderId.opencode,
      ]);
    });
  });

  group('configuração', () {
    test('detecção grava pela fila, sobre a escolha mais recente', () async {
      final api = ScriptedApi(
        installedProviders: {ProviderId.opencode, ProviderId.codex},
        config: AppConfig.defaults().copyWith(
          onboardingCompleted: true,
          refreshSeconds: 0,
          providers: const {
            'opencode': false,
            'codex': true,
            'antigravity': true,
            'claude': true,
          },
        ),
      );
      final state = AppState(api);
      addTearDown(state.dispose);
      await state.initialize();
      await state.detectProviders();

      api.saveGate = Completer<void>();
      final userSave = state.saveSettings(
        state.config.copyWith(
          refreshSeconds: 120,
          providers: {...state.config.providers, 'claude': false},
        ),
      );
      final detection = state.redetect();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      api.saveGate!.complete();
      api.saveGate = null;
      await Future.wait([userSave, detection]);

      expect(api.maxConcurrentSaves, 1, reason: 'gravações em série');
      final persisted = await api.fetchSettings();
      expect(persisted.refreshSeconds, 120, reason: 'escolha do usuário');
      expect(persisted.isEnabled(ProviderId.claude), isFalse);
      expect(persisted.isEnabled(ProviderId.opencode), isTrue);
      expect(state.config.refreshSeconds, 120);
      expect(state.config.isEnabled(ProviderId.opencode), isTrue);
    });

    test('preview de tema não altera nem persiste o config', () async {
      final api = ScriptedApi(
        installedProviders: {ProviderId.opencode},
        config: AppConfig.defaults().copyWith(
          theme: 'dark',
          onboardingCompleted: true,
          refreshSeconds: 0,
          providers: const {'opencode': false},
        ),
      );
      final state = AppState(api);
      addTearDown(state.dispose);
      await state.initialize();
      await state.detectProviders();

      state.applyThemePreview('light');
      expect(state.themeMode, ThemeMode.light);
      expect(state.config.theme, 'dark');

      // Uma gravação em segundo plano enquanto o preview está ativo.
      await state.redetect();
      expect(api.savedConfigs, isNotEmpty);
      expect(api.savedConfigs.every((c) => c.theme == 'dark'), isTrue);
      expect(state.themeMode, ThemeMode.light);

      state.clearThemePreview();
      expect(state.themeMode, ThemeMode.dark);
    });
  });

  group('initialize', () {
    test(
      'falha inicial agenda nova tentativa e polling; carrega dedupe',
      () async {
        final store = CountingNotificationStore();
        final api = ScriptedApi(summaryFailures: 1);
        final state = AppState(
          api,
          notificationStore: store,
          initRetryBaseDelay: const Duration(milliseconds: 20),
        );
        addTearDown(state.dispose);

        await state.initialize();
        expect(state.error, contains('Falha simulada'));
        expect(store.loads, 1, reason: 'dedupe carregado mesmo com falha');
        expect(state.hasPendingInitRetry, isTrue);
        expect(state.isPolling, isTrue);

        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(api.summaryCalls, 2);
        expect(state.error, isNull);
        expect(state.hasData, isTrue);
        expect(state.hasPendingInitRetry, isFalse);
        expect(store.loads, 1, reason: 'não recarrega o dedupe');
      },
    );
  });

  group('janela oculta', () {
    test('sem notificações ainda lê devagar para a bandeja', () async {
      var now = DateTime(2026, 12, 1, 12);
      final api = ScriptedApi(
        config: AppConfig.defaults().copyWith(
          onboardingCompleted: true,
          notificationsEnabled: false,
          refreshSeconds: 60,
        ),
      );
      final state = AppState(api, clock: () => now);
      addTearDown(state.dispose);
      await state.initialize();
      state.setWindowActive(false);
      final base = api.refreshCalls;

      now = now.add(const Duration(minutes: 5));
      state.pollTick();
      expect(api.refreshCalls, base, reason: 'oculta: intervalo lento');

      now = now.add(const Duration(minutes: 11));
      state.pollTick();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(api.refreshCalls, base + 1);

      now = now.add(const Duration(minutes: 1));
      state.pollTick();
      expect(api.refreshCalls, base + 1);
    });

    test('mostrar a janela não força leitura se a última foi agora', () async {
      var now = DateTime(2026, 12, 1, 12);
      final api = ScriptedApi(
        config: AppConfig.defaults().copyWith(
          onboardingCompleted: true,
          refreshSeconds: 0,
        ),
      );
      final state = AppState(api, clock: () => now);
      addTearDown(state.dispose);
      await state.initialize();
      final base = api.refreshCalls;

      state.setWindowActive(false);
      now = now.add(const Duration(seconds: 10));
      state.setWindowActive(true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(api.refreshCalls, base);

      state.setWindowActive(false);
      now = now.add(const Duration(minutes: 2));
      state.setWindowActive(true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(api.refreshCalls, base + 1);
    });
  });

  test('notificação de teste devolve o resultado real do serviço', () async {
    final okState = AppState(
      SingleWindowApi(used: 10),
      notifier: RecordingNotifier(),
    );
    addTearDown(okState.dispose);
    expect(await okState.sendTestNotification(), isTrue);

    final failState = AppState(
      SingleWindowApi(used: 10),
      notifier: FailingNotifier(),
    );
    addTearDown(failState.dispose);
    expect(await failState.sendTestNotification(), isFalse);

    final noneState = AppState(SingleWindowApi(used: 10));
    addTearDown(noneState.dispose);
    expect(await noneState.sendTestNotification(), isFalse);
  });

  test('estado de notificação só é salvo quando muda', () async {
    final store = CountingNotificationStore();
    final state = AppState(
      SingleWindowApi(used: 85),
      notifier: RecordingNotifier(),
      notificationStore: store,
    );
    addTearDown(state.dispose);

    await state.initialize();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final afterFirst = store.saves;
    expect(afterFirst, greaterThan(0));

    await state.refresh(silent: true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(store.saves, afterFirst);
  });

  test('aviso de bandeja vai para o estado uma única vez', () async {
    final state = AppState(SingleWindowApi(used: 10));
    addTearDown(state.dispose);
    expect(state.trayWarning, isNull);

    var notified = 0;
    state.addListener(() => notified++);
    state.setTrayWarning('sem bandeja');
    state.setTrayWarning('sem bandeja');
    expect(state.trayWarning, 'sem bandeja');
    expect(notified, 1);
  });

  test('travessia com a janela ativa também avisa, uma vez só', () async {
    final api = SingleWindowApi(used: 85);
    final notifier = RecordingNotifier();
    final state = AppState(api, notifier: notifier);
    addTearDown(state.dispose);

    await state.initialize();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(notifier.shown, hasLength(1), reason: 'janela pode estar coberta');

    state.setWindowActive(false);
    await state.refresh(silent: true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(
      notifier.shown,
      hasLength(1),
      reason: 'o aviso de 85% não se repete ao esconder a janela',
    );

    api.used = 97;
    await state.refresh(silent: true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(notifier.shown, hasLength(2));
    expect(notifier.shown.last.title, contains('limite'));
  });

  test(
    'atenção ordena por severidade, não pela ordem dos cards (Ponto 12)',
    () async {
      final state = AppState(FakeQuotaApi(scenario: FakeScenario.statuses));
      addTearDown(state.dispose);
      await state.initialize();

      final providers = [for (final s in state.attentionProviders) s.provider];
      // statuses: opencode/antigravity/claude têm janela limited (rank 4);
      // codex só warning (rank 2) — por último, mesmo vindo antes de um
      // limited na ordem dos cards.
      expect(providers, hasLength(4));
      expect(providers.last, ProviderId.codex);
      expect(providers.take(3).toSet(), {
        ProviderId.opencode,
        ProviderId.antigravity,
        ProviderId.claude,
      });
    },
  );
}
