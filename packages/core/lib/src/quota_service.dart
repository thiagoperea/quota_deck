import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' as http_io;
import 'package:quota_deck_models/quota_deck_models.dart';

import 'cache.dart';
import 'config_store.dart';
import 'discovery.dart';
import 'errors.dart';
import 'history.dart';
import 'paths.dart';
import 'process_runner.dart';
import 'provider.dart';
import 'providers/antigravity.dart';
import 'providers/claude.dart';
import 'providers/codex.dart';
import 'providers/opencode.dart';

abstract class QuotaService {
  Future<SnapshotEnvelope> snapshot({
    Set<ProviderId>? providers,
    bool noCache = false,
    bool includeDisabled = false,
  });

  /// [forceDetect] revalida a detecção antes de ler (binário instalado
  /// depois do start deixa de constar como ausente). O polling não usa;
  /// botões "verificar agora" usam.
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  });

  Future<List<DetectionResult>> detect();

  Future<List<DoctorCheck>> doctor();

  Future<AppConfig> getConfig();

  Future<AppConfig> updateConfig(AppConfig config);

  Future<HistorySummary> history({
    required ProviderId provider,
    required String windowId,
    Duration window = const Duration(hours: 24),
  });

  Future<void> dispose();
}

class DefaultQuotaService implements QuotaService {
  final AppPaths paths;
  final SnapshotCache cache;
  final ConfigStore configStore;

  /// Histórico ativo; `null` quando desligado (ou indisponível). Muda em
  /// tempo de execução quando `historyEnabled` é alterado na configuração.
  HistoryStore? historyStore;

  /// Como abrir o histórico quando ele for (re)ligado em tempo de execução.
  /// `null`: o serviço não abre um banco sozinho (ex.: testes).
  final HistoryStore Function()? openHistory;
  final http.Client httpClient;
  final ProcessRunner processRunner;
  final Map<String, String> env;
  final DateTime Function() now;
  final void Function(String message) log;
  final List<ProviderAdapter> adapters;

  /// Aleatoriedade do jitter de backoff (injetável para testes).
  final Random random;

  DefaultQuotaService({
    required this.paths,
    required this.cache,
    required this.configStore,
    required this.historyStore,
    required this.httpClient,
    required this.processRunner,
    required this.env,
    required this.now,
    required this.log,
    required this.adapters,
    this.openHistory,
    this.providerBudget = StepTimeouts.providerBudget,
    this.detectTimeout = StepTimeouts.detect,
    Random? random,
  }) : random = random ?? Random() {
    if (historyStore != null) _lastPruneAt = now();
  }

  /// Orçamento total de uma leitura por provedor (todas as etapas e
  /// fallbacks). O timeout externo é este valor mais uma folga.
  final Duration providerBudget;

  /// Teto do `detect()` de cada adapter.
  final Duration detectTimeout;

  /// Intervalo da poda periódica do histórico enquanto o serviço roda.
  static const pruneInterval = Duration(hours: 24);

  DateTime? _lastPruneAt;

  static Future<DefaultQuotaService> create({
    AppPaths? paths,
    AppConfig? config,
    http.Client? httpClient,
    ProcessRunner? processRunner,
    Map<String, String>? env,
    bool enableHistory = true,
    void Function(String message)? log,
  }) async {
    final e = env ?? Platform.environment;
    final resolvedPaths = paths ?? AppPaths.forPlatform(env: e);
    await resolvedPaths.ensure();

    final configStore = ConfigStore(resolvedPaths.configFile);
    if (config != null) {
      await configStore.save(config);
    }
    final loadedConfig = await configStore.load();

    final cache = SnapshotCache(file: resolvedPaths.cacheFile);
    await cache.load();

    HistoryStore? history;
    HistoryStore openHistory() => HistoryStore.open(resolvedPaths.historyDb);
    if (enableHistory && loadedConfig.historyEnabled) {
      try {
        history = openHistory();
        history.prune(retentionDays: loadedConfig.retentionDays);
      } catch (err) {
        history = null;
      }
    }

    return DefaultQuotaService(
      paths: resolvedPaths,
      cache: cache,
      configStore: configStore,
      historyStore: history,
      httpClient: httpClient ?? http.Client(),
      processRunner: processRunner ?? const DartProcessRunner(),
      env: e,
      now: () => DateTime.now().toUtc(),
      log: log ?? (_) {},
      adapters: const [
        OpenCodeProvider(),
        AntigravityProvider(),
        CodexProvider(),
        ClaudeProvider(),
      ],
      openHistory: enableHistory ? openHistory : null,
    );
  }

  ProviderContext get _ctx => ProviderContext(
    paths: paths,
    http: httpClient,
    process: processRunner,
    env: env,
    now: now,
    log: log,
    discovery: _discovery,
  );

  SystemDiscovery? _discoveryInstance;
  SystemDiscovery get _discovery =>
      _discoveryInstance ??= SystemDiscovery(processRunner, env: env, now: now);

  List<DetectionResult>? _detections;
  DateTime? _detectionsAt;

  /// Detecção em andamento: quem chega no meio compartilha a mesma sondagem
  /// em vez de disparar a segunda (processos, `where`, Keychain) em paralelo.
  Future<List<DetectionResult>>? _detectInFlight;

  Future<List<DetectionResult>> _detectAll({bool force = false}) {
    final running = _detectInFlight;
    if (running != null) return running;
    late final Future<List<DetectionResult>> future;
    future = _detectAllNow(force: force).whenComplete(() {
      if (identical(_detectInFlight, future)) _detectInFlight = null;
    });
    _detectInFlight = future;
    return future;
  }

  Future<List<DetectionResult>> _detectAllNow({bool force = false}) async {
    final clock = now();
    final cached = _detections;
    if (!force &&
        cached != null &&
        _detectionsAt != null &&
        clock.difference(_detectionsAt!) < const Duration(minutes: 5)) {
      return cached;
    }
    if (force) {
      // Sem isso, binário instalado depois do start continua "ausente".
      _discovery.invalidate();
    }
    final ctx = _ctx;
    final undetermined = <ProviderId>{};
    final results = await Future.wait(
      adapters.map((adapter) async {
        try {
          // Uma sonda presa (Keychain, PowerShell, disco de rede) não pode
          // segurar a detecção de todos os outros provedores.
          return await adapter.detect(ctx).timeout(detectTimeout);
        } on TimeoutException {
          undetermined.add(adapter.id);
          return DetectionResult(
            provider: adapter.id,
            detected: false,
            reason: 'Detecção excedeu ${detectTimeout.inSeconds}s.',
          );
        } catch (_) {
          undetermined.add(adapter.id);
          return DetectionResult(
            provider: adapter.id,
            detected: false,
            reason: 'Falha na detecção',
          );
        }
      }),
    );
    _detections = results;
    _undetermined = undetermined;
    // Detecção incompleta não fica 5 min em cache.
    _detectionsAt = undetermined.isEmpty
        ? clock
        : clock.subtract(const Duration(minutes: 4));
    return results;
  }

  /// Provedores cuja detecção falhou/estourou: a leitura é tentada mesmo
  /// assim, em vez de anunciar "não instalado" por causa de uma sonda lenta.
  Set<ProviderId> _undetermined = const {};

  /// Leituras em andamento por chave (provedores+flags): chamadas idênticas
  /// concorrentes compartilham o mesmo Future. Sem isso, dois refreshes
  /// simultâneos dobram rede/processos — o timeout externo só abandona o
  /// primeiro, e o trabalho continua até o passo seguinte disparar de novo.
  final Map<String, Future<SnapshotEnvelope>> _inFlightSnapshots = {};

  static String _snapshotKey(
    Set<ProviderId>? providers,
    bool noCache,
    bool includeDisabled,
  ) {
    final ids = providers == null
        ? '*'
        : (providers.map((p) => p.wireName).toList()..sort()).join(',');
    return '$ids|$noCache|$includeDisabled';
  }

  @override
  Future<SnapshotEnvelope> snapshot({
    Set<ProviderId>? providers,
    bool noCache = false,
    bool includeDisabled = false,
  }) {
    final key = _snapshotKey(providers, noCache, includeDisabled);
    final running = _inFlightSnapshots[key];
    if (running != null) return running;
    late final Future<SnapshotEnvelope> future;
    future =
        _snapshot(
          providers: providers,
          noCache: noCache,
          includeDisabled: includeDisabled,
        ).whenComplete(() {
          if (identical(_inFlightSnapshots[key], future)) {
            _inFlightSnapshots.remove(key);
          }
        });
    _inFlightSnapshots[key] = future;
    return future;
  }

  Future<SnapshotEnvelope> _snapshot({
    Set<ProviderId>? providers,
    bool noCache = false,
    bool includeDisabled = false,
  }) async {
    final config = await configStore.load();
    final selected = adapters
        .where((adapter) {
          if (providers != null && !providers.contains(adapter.id)) {
            return false;
          }
          return includeDisabled || config.isEnabled(adapter.id);
        })
        .toList(growable: false);

    final detections = await _detectAll();
    final byProvider = {
      for (final detection in detections)
        if (!_undetermined.contains(detection.provider))
          detection.provider: detection,
    };
    _syncHistory(config);
    final ctx = _ctx;
    final results = await Future.wait(
      selected.map(
        (adapter) => _readOne(
          adapter,
          config,
          noCache: noCache,
          ctx: ctx,
          detection: byProvider[adapter.id],
        ),
      ),
    );

    await cache.save();

    final themed = [
      for (final result in results) _applyThresholds(result, config),
    ];
    return SnapshotEnvelope(
      generatedAt: now(),
      results: themed,
      errors: themed.expand((r) => r.errors).toList(growable: false),
    );
  }

  /// Recalcula o status de cada janela com os limites do usuário
  /// (`warningThreshold`/`criticalThreshold`); os provedores usam 80/95.
  /// `limited` vindo do provedor (sinal explícito da API) é preservado.
  static ProviderSnapshot _applyThresholds(
    ProviderSnapshot snapshot,
    AppConfig config,
  ) {
    if (snapshot.windows.isEmpty) return snapshot;
    var changed = false;
    final windows = [
      for (final window in snapshot.windows)
        () {
          if (window.status == QuotaStatus.limited ||
              window.status == QuotaStatus.unknown) {
            return window;
          }
          final status = statusForUsed(
            window.usedPercent,
            warningThreshold: config.warningThreshold,
            criticalThreshold: config.criticalThreshold,
          );
          if (status == window.status) return window;
          changed = true;
          return window.copyWith(status: status);
        }(),
    ];
    return changed ? snapshot.copyWith(windows: windows) : snapshot;
  }

  /// Liga/desliga o histórico conforme a configuração atual e faz a poda
  /// periódica (uma vez por [pruneInterval]) enquanto o serviço roda.
  void _syncHistory(AppConfig config) {
    if (!config.historyEnabled) {
      final store = historyStore;
      if (store != null) {
        historyStore = null;
        try {
          store.close();
        } catch (_) {}
      }
      return;
    }
    if (historyStore == null && openHistory != null) {
      try {
        historyStore = openHistory!();
        _lastPruneAt = null;
      } catch (e) {
        log('Histórico indisponível (${e.runtimeType}): $e');
        return;
      }
    }
    final store = historyStore;
    if (store == null) return;
    final clock = now();
    final last = _lastPruneAt;
    if (last != null && clock.difference(last) < pruneInterval) return;
    _lastPruneAt = clock;
    try {
      store.prune(retentionDays: config.retentionDays);
    } catch (e) {
      log('Poda do histórico falhou (${e.runtimeType}).');
    }
  }

  Future<ProviderSnapshot> _readOne(
    ProviderAdapter adapter,
    AppConfig config, {
    required bool noCache,
    required ProviderContext ctx,
    DetectionResult? detection,
  }) async {
    if (detection != null && !detection.detected) {
      return _notInstalled(
        adapter.id,
        detection.reason ?? 'Não encontrado nesta máquina.',
      );
    }
    final blockedUntil = cache.backoffUntil(adapter.id, now: now());
    if (blockedUntil != null) {
      return _backedOff(adapter.id, blockedUntil);
    }
    if (!noCache) {
      final cached = cache.get(
        adapter.id,
        maxAge: Duration(seconds: config.cacheTtlSeconds),
      );
      if (cached != null) {
        return cached;
      }
    }

    final ProviderSnapshot snapshot;
    // Orçamento compartilhado pelas etapas do provedor: cada uma usa
    // min(teto próprio, restante), e o fallback ainda cabe no total.
    final budget = ReadBudget(providerBudget);
    // Cancelamento real: com o cliente compartilhado sendo um IOClient, esta
    // leitura ganha um cliente descartável que o token fecha no timeout —
    // senão só o Future externo expira e o HTTP segue até a resposta chegar.
    // Clientes injetados de outro tipo (MockClient em teste) são mantidos e
    // valem só os checkpoints do adapter.
    final token = CancellationToken();
    http.Client readClient = httpClient;
    final disposableClient = httpClient is http_io.IOClient;
    if (disposableClient) {
      readClient = http_io.IOClient();
      token.onCancel(readClient.close);
    }
    try {
      snapshot = await adapter
          .read(ctx.withBudget(budget, http: readClient, cancellation: token))
          .timeout(providerBudget + const Duration(seconds: 2));
    } on QdeckException catch (e) {
      if (e.code == QdeckErrorCode.rateLimited) {
        final until = _applyBackoff(adapter.id, e.details);
        if (until != null) {
          return _fallbackOrError(
            adapter.id,
            QdeckException(
              code: e.code,
              provider: e.provider,
              message: e.message,
              details: {
                ...?e.details,
                'retryAt': formatDate(until),
                'retryAfterSeconds': until.difference(now()).inSeconds,
              },
            ),
          );
        }
      }
      return _fallbackOrError(adapter.id, e);
    } on TimeoutException {
      // O Future externo expirou; derruba o que o adapter abriu (HTTP
      // descartável, sessão do app-server) para a leitura abandonada não
      // continuar consumindo até o timeout interno.
      token.cancel();
      return _fallbackOrError(
        adapter.id,
        QdeckException(
          code: QdeckErrorCode.network,
          provider: adapter.id,
          message: 'Tempo esgotado ao consultar ${adapter.id.displayName}.',
        ),
      );
    } on SocketException {
      return _fallbackOrError(
        adapter.id,
        QdeckException(
          code: QdeckErrorCode.network,
          provider: adapter.id,
          message:
              'Sem conexão ao consultar ${adapter.id.displayName}. '
              'Verifique a rede ou o proxy.',
        ),
      );
    } on http.ClientException {
      return _fallbackOrError(
        adapter.id,
        QdeckException(
          code: QdeckErrorCode.network,
          provider: adapter.id,
          message:
              'Sem conexão ao consultar ${adapter.id.displayName}. '
              'Verifique a rede ou o proxy.',
        ),
      );
    } on HandshakeException {
      return _fallbackOrError(
        adapter.id,
        QdeckException(
          code: QdeckErrorCode.network,
          provider: adapter.id,
          message:
              'Falha de TLS ao consultar ${adapter.id.displayName}. '
              'Verifique proxy, certificado ou relógio do sistema.',
        ),
      );
    } on TlsException {
      return _fallbackOrError(
        adapter.id,
        QdeckException(
          code: QdeckErrorCode.network,
          provider: adapter.id,
          message:
              'Falha de TLS ao consultar ${adapter.id.displayName}. '
              'Verifique proxy, certificado ou relógio do sistema.',
        ),
      );
    } on FormatException {
      return _fallbackOrError(
        adapter.id,
        QdeckException(
          code: QdeckErrorCode.schemaChanged,
          provider: adapter.id,
          message:
              'Resposta inesperada de ${adapter.id.displayName} '
              '(formato mudou?).',
        ),
      );
    } on FileSystemException catch (e) {
      return _fallbackOrError(
        adapter.id,
        QdeckException(
          code: QdeckErrorCode.credentialUnreadable,
          provider: adapter.id,
          message:
              'Não foi possível ler os dados locais de '
              '${adapter.id.displayName}. Verifique a permissão dos '
              'arquivos da ferramenta e tente novamente.',
          details: {'runtimeType': e.runtimeType.toString()},
        ),
      );
    } catch (e) {
      // Mensagem amigável na tela; o tipo da exceção fica em details
      // (diagnóstico via doctor/log), nunca como texto ao usuário.
      return _fallbackOrError(
        adapter.id,
        QdeckException(
          code: QdeckErrorCode.unknown,
          provider: adapter.id,
          message:
              'Falha ao consultar ${adapter.id.displayName}. '
              'Tente atualizar de novo; se persistir, rode qdeck doctor.',
          details: {'runtimeType': e.runtimeType.toString()},
        ),
      );
    } finally {
      if (disposableClient) readClient.close();
    }

    // Fallback estimado que carrega uma falha não toma o lugar de uma leitura
    // mais recente já em cache.
    final cached = snapshot.errors.isEmpty ? null : cache.getStale(adapter.id);
    final keepCached =
        cached != null && cached.fetchedAt.isAfter(snapshot.fetchedAt);
    if (!keepCached) cache.put(snapshot);
    // Leitura "boa" que ainda carrega um 429 (ex.: Claude caiu para o
    // histórico local porque a API limitou): mantém o backoff em vez de
    // limpá-lo, senão cada polling volta a bater na API.
    final limited = snapshot.errors
        .where((error) => error.code == QdeckErrorCode.rateLimited.wireName)
        .firstOrNull;
    if (limited != null) {
      _applyBackoff(adapter.id, limited.details);
    } else {
      cache.clearBackoff(adapter.id);
    }
    if (keepCached) {
      return cached.copyWith(
        stale: true,
        errors: snapshot.errors.fold<List<QdeckErrorInfo>>(
          cached.errors,
          _mergeError,
        ),
      );
    }
    try {
      historyStore?.appendSnapshot(snapshot);
    } catch (e) {
      // Histórico é complementar: falha no SQLite não pode derrubar a leitura.
      log('Histórico indisponível (${e.runtimeType}): $e; leitura preservada.');
    }
    return snapshot;
  }

  ProviderSnapshot _notInstalled(ProviderId id, String reason) =>
      ProviderSnapshot(
        provider: id,
        account: AccountInfo(label: id.displayName),
        windows: const [],
        source: 'detection',
        fetchedAt: now(),
        confidence: Confidence.none,
        errors: [
          QdeckException(
            code: QdeckErrorCode.notInstalled,
            provider: id,
            message: reason,
          ).toInfo(),
        ],
      );

  ProviderSnapshot _fallbackOrError(ProviderId id, QdeckException error) {
    final stale = cache.getStale(id);
    if (stale != null) {
      return stale.copyWith(
        stale: true,
        errors: _mergeError(stale.errors, error.toInfo()),
      );
    }
    return ProviderSnapshot(
      provider: id,
      account: AccountInfo(label: id.displayName),
      windows: const [],
      source: 'error',
      fetchedAt: now(),
      confidence: Confidence.none,
      errors: [error.toInfo()],
    );
  }

  /// Devolve o último snapshot bom sem chamar a rede enquanto o backoff durar.
  ProviderSnapshot _backedOff(ProviderId id, DateTime until) {
    final remaining = until.difference(now());
    final seconds = remaining.isNegative ? 0 : remaining.inSeconds;
    final info = QdeckException(
      code: QdeckErrorCode.rateLimited,
      provider: id,
      message: 'Rate limit: nova tentativa em ${_humanEta(remaining)}.',
      details: {'retryAt': formatDate(until), 'retrySeconds': seconds},
    ).toInfo();
    final stale = cache.getStale(id);
    if (stale != null) {
      return stale.copyWith(
        stale: true,
        errors: _mergeError(stale.errors, info),
      );
    }
    return ProviderSnapshot(
      provider: id,
      account: AccountInfo(label: id.displayName),
      windows: const [],
      source: 'backoff',
      fetchedAt: now(),
      confidence: Confidence.none,
      errors: [info],
    );
  }

  /// Mantém no máximo um erro por código, para não crescer a cada polling.
  static List<QdeckErrorInfo> _mergeError(
    List<QdeckErrorInfo> errors,
    QdeckErrorInfo info,
  ) => [...errors.where((error) => error.code != info.code), info];

  /// Teto de qualquer backoff: um `Retry-After` absurdo (servidor pedindo
  /// dias) não pode silenciar o provedor por esse tempo todo.
  static const maxBackoffSeconds = 3600;

  /// Registra o backoff a partir dos detalhes de um 429 (padrão 5 min),
  /// limitado ao teto e com jitter de ±20% para não sincronizar as
  /// tentativas de vários provedores/instâncias no mesmo segundo.
  DateTime? _applyBackoff(ProviderId id, Map<String, dynamic>? details) {
    final raw = _retryAfterSeconds(details, now: now()) ?? 300;
    if (raw <= 0) return null;
    final capped = raw > maxBackoffSeconds ? maxBackoffSeconds : raw;
    final seconds = _jittered(capped);
    final until = now().add(Duration(seconds: seconds));
    cache.setBackoff(id, until);
    return until;
  }

  int _jittered(int seconds) {
    final spread = (seconds * 0.2).floor();
    if (spread <= 0) return seconds;
    return seconds - spread + random.nextInt(spread * 2 + 1);
  }

  static int? _retryAfterSeconds(
    Map<String, dynamic>? details, {
    DateTime? now,
  }) {
    if (details == null) return null;
    for (final key in const [
      'retryAfterSeconds',
      'retry_after_seconds',
      'retryAfter',
      'retry_after',
    ]) {
      final value = details[key];
      if (value is num) return value.toInt();
      final parsed = int.tryParse(value?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    final retryAt = parseDate(details['retryAt']);
    if (retryAt != null) {
      final clock = (now ?? DateTime.now()).toUtc();
      return retryAt.difference(clock).inSeconds;
    }
    return null;
  }

  static String _humanEta(Duration remaining) {
    final seconds = remaining.isNegative ? 0 : remaining.inSeconds;
    if (seconds < 60) return '${seconds}s';
    final minutes = (seconds / 60).ceil();
    if (minutes < 60) return '$minutes min';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return rest == 0 ? '$hours h' : '$hours h $rest min';
  }

  @override
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  }) async {
    if (forceDetect) await _detectAll(force: true);
    return snapshot(
      providers: provider == null ? null : {provider},
      noCache: true,
    );
  }

  @override
  Future<List<DetectionResult>> detect() => _detectAll(force: true);

  @override
  Future<List<DoctorCheck>> doctor() async {
    var writable = false;
    try {
      final probe = File(
        '${paths.dataDir.path}${Platform.pathSeparator}.doctor-write-probe',
      );
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      writable = true;
    } catch (_) {
      writable = false;
    }
    final checks = <DoctorCheck>[
      DoctorCheck(
        provider: ProviderId.opencode,
        id: 'data-dir',
        label: 'Diretório de dados',
        status: writable ? DoctorStatus.ok : DoctorStatus.fail,
        message: writable
            ? 'Dados locais em ${paths.maskedDataDir} (gravável)'
            : 'Sem permissão de escrita em ${paths.maskedDataDir}',
      ),
    ];
    for (final adapter in adapters) {
      try {
        checks.addAll(await adapter.doctor(_ctx));
      } catch (e) {
        checks.add(
          DoctorCheck(
            provider: adapter.id,
            id: 'doctor-error',
            label: 'Diagnóstico',
            status: DoctorStatus.fail,
            message: 'Falha ao diagnosticar: ${e.runtimeType}',
          ),
        );
      }
    }
    return checks;
  }

  @override
  Future<AppConfig> getConfig() => configStore.load();

  @override
  Future<AppConfig> updateConfig(AppConfig config) async {
    // Fronteira de gravação: mesmo um AppConfig montado à mão (sem copyWith)
    // nunca persiste valor que apague histórico ou inverta limites.
    final sanitized = config.normalized();
    final previous = configStore.current;
    await configStore.save(sanitized);
    if (sanitized.retentionDays != previous.retentionDays) {
      _lastPruneAt = null;
    }
    _syncHistory(sanitized);
    return sanitized;
  }

  @override
  Future<HistorySummary> history({
    required ProviderId provider,
    required String windowId,
    Duration window = const Duration(hours: 24),
  }) async {
    final store = historyStore;
    if (store == null) {
      return HistorySummary(
        provider: provider,
        windowId: windowId,
        samples: const [],
        burnRatePerHour: 0,
      );
    }
    // Reset da janela (do último snapshot conhecido) limita o ETA.
    DateTime? resetsAt;
    final cached = cache.getStale(provider, maxAge: const Duration(days: 8));
    if (cached != null) {
      for (final candidate in cached.windows) {
        if (candidate.id == windowId) resetsAt = candidate.resetsAt;
      }
    }
    return store.summary(
      provider,
      windowId,
      window: window,
      resetsAt: resetsAt,
      now: now(),
    );
  }

  @override
  Future<void> dispose() async {
    httpClient.close();
    historyStore?.close();
  }
}
