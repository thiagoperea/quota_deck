import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:quota_deck_core/quota_deck_core.dart' show RemotePublisher;
import 'package:quota_deck_models/quota_deck_models.dart';

import '../api/quota_api.dart';
import '../desktop/notification_service.dart';
import '../desktop/update_service.dart';
import '../desktop/window_bounds.dart';
import '../version.dart';
import 'envelope_merge.dart';
import 'error_codes.dart';

class TightestQuota {
  const TightestQuota({required this.snapshot, required this.window});

  final ProviderSnapshot snapshot;
  final QuotaWindow window;
}

class UpcomingReset {
  const UpcomingReset({required this.snapshot, required this.window});

  final ProviderSnapshot snapshot;
  final QuotaWindow window;
}

class AppState extends ChangeNotifier {
  AppState(
    this._api, {
    this.onLaunchAtLoginChanged,
    this.isLaunchAtLoginEnabled,
    Notifier? notifier,
    NotificationStateStore notificationStore = const NotificationStateStore(
      null,
    ),
    UpdateService? updateService,
    UpdateDismissalStore updateDismissalStore = const UpdateDismissalStore(
      null,
    ),
    this.windowBoundsStore,
    this.remote,
    this.onRequestNotificationPermission,
    DateTime Function()? clock,
    this.initRetryBaseDelay = const Duration(seconds: 5),
  }) : _notifier = notifier, // ignore: prefer_initializing_formals
       // ignore: prefer_initializing_formals
       _notificationStore = notificationStore,
       // ignore: prefer_initializing_formals
       _updateService = updateService,
       // ignore: prefer_initializing_formals
       _updateDismissalStore = updateDismissalStore,
       _now = clock ?? DateTime.now;

  final UpdateDismissalStore _updateDismissalStore;

  final QuotaApi _api;

  /// Relógio injetável (testes de polling em segundo plano).
  final DateTime Function() _now;

  /// Primeiro intervalo de nova tentativa quando o carregamento inicial falha.
  /// Dobra a cada falha, até [_maxInitRetryDelay].
  final Duration initRetryBaseDelay;
  static const _maxInitRetryDelay = Duration(minutes: 5);

  /// Com a janela oculta e notificações ligadas: frequência das leituras.
  static const hiddenRefreshWithNotifications = Duration(minutes: 5);

  /// Com a janela oculta e notificações desligadas: leitura lenta só para a
  /// bandeja (tooltip/ícone) não ficar parada no tempo.
  static const hiddenRefreshWithoutNotifications = Duration(minutes: 15);

  /// Ao reabrir a janela, não força leitura sem cache se a última foi agora.
  static const showRefreshDebounce = Duration(seconds: 30);

  /// Aplica a preferência no sistema operacional. `null` em testes/CLI.
  final Future<bool> Function(bool enabled)? onLaunchAtLoginChanged;

  /// Lê o estado real do autostart para refletir no toggle.
  final Future<bool> Function()? isLaunchAtLoginEnabled;

  /// Pede permissão de notificação no macOS (ligado no `main`).
  final Future<void> Function()? onRequestNotificationPermission;

  final Notifier? _notifier;
  final NotificationStateStore _notificationStore;
  final UpdateService? _updateService;

  /// Envio para o celular; `null` em testes que não o exercitam.
  final RemotePublisher? remote;

  /// Geometria persistida da janela por modo (Ponto 20); null em testes.
  final WindowBoundsStore? windowBoundsStore;

  /// Modo de layout corrente (dashboard/compacto) — chave do save de
  /// geometria. Começa em compacto (tamanho inicial do main).
  WindowLayoutMode windowLayoutMode = WindowLayoutMode.compact;

  WindowBounds? savedWindowBounds(WindowLayoutMode mode) =>
      windowBoundsStore?.boundsFor(mode);

  Future<void> persistWindowBounds(WindowLayoutMode mode, Rect bounds) async {
    await windowBoundsStore?.save(mode, WindowBounds.fromRect(bounds));
  }

  NotificationPolicy _notificationPolicy = NotificationPolicy();
  UpdateInfo? _update;
  DateTime? _lastUpdateCheck;
  Timer? _updateTimer;
  Timer? _initRetryTimer;
  int _initFailures = 0;
  bool _summaryLoaded = false;
  bool _notificationStateLoaded = false;

  /// Último JSON do estado de dedupe que consideramos persistido. A
  /// avaliação roda a cada leitura; regrava só quando ele muda de fato
  /// (antes era escrita + chmod a cada poll).
  String? _lastSavedNotificationJson;

  /// Aviso único quando a bandeja não pôde ser criada (definido no main).
  String? _trayWarning;

  /// Momento da última leitura concluída com sucesso (refresh ou summary).
  DateTime? _lastRefreshCompletedAt;

  SnapshotEnvelope? _envelope;
  AppConfig _config = AppConfig.defaults().copyWith(theme: 'dark');

  /// Tema em pré-visualização no sheet de configurações. Fica separado do
  /// [_config] persistido para que nenhuma gravação concorrente (detecção,
  /// assistente) leve o tema não salvo para o disco.
  String? _themePreview;
  ApiMeta? _meta;
  bool _loading = true;
  bool _refreshing = false;

  /// Provedores cujo último refresh falhou. Fonte única do "desatualizado"
  /// por provedor (card, mini, bandeja): limpa no próximo sucesso dele.
  final Set<ProviderId> _refreshFailedProviders = {};

  /// Provedores com refresh em andamento (spinner por card, Ponto 10).
  final Set<ProviderId> _refreshingProviders = {};
  bool _saving = false;
  bool _initializing = false;
  bool _initialized = false;
  bool _disposed = false;
  String? _error;
  Timer? _timer;
  final Map<String, HistorySummary> _history = {};
  bool _wizardVisible = false;
  bool _detecting = false;
  bool _windowActive = true;
  bool _miniMode = false;
  Future<void>? _detectionFuture;
  List<DetectionResult> _detections = const [];
  String? _detectionError;
  bool _historyFailed = false;

  SnapshotEnvelope? get envelope => _envelope;
  AppConfig get config => _config;
  ApiMeta? get meta => _meta;
  bool get loading => _loading;
  bool get refreshing => _refreshing;

  /// O último refresh deste provedor falhou (dado na tela é cache dele).
  bool refreshFailedFor(ProviderId provider) =>
      _refreshFailedProviders.contains(provider);

  bool get anyRefreshFailed => _refreshFailedProviders.isNotEmpty;

  /// Refresh deste provedor em andamento (botão do card mostra spinner).
  bool isRefreshingProvider(ProviderId provider) =>
      _refreshingProviders.contains(provider);
  bool get saving => _saving;
  bool get hasData => _envelope != null;
  String? get error => _error;
  List<DetectionResult> get detections => _detections;

  /// A última detecção falhou (distinto de "nada instalado").
  String? get detectionError => _detectionError;

  /// A última leitura de histórico falhou (distinto de "sem amostras").
  bool get historyFailed => _historyFailed;
  bool get detecting => _detecting;

  /// Release mais nova encontrada, se houver.
  UpdateInfo? get update => _update;

  /// Motivo para avisar que a bandeja não existe (fechar encerra o app).
  String? get trayWarning => _trayWarning;

  void setTrayWarning(String? message) {
    if (_trayWarning == message) return;
    _trayWarning = message;
    _safeNotify();
  }

  /// Janela mini (popover da bandeja) em vez do painel completo.
  bool get miniMode => _miniMode;

  void setMiniMode(bool value) {
    if (_miniMode == value) return;
    _miniMode = value;
    _safeNotify();
  }

  DetectionResult? detectionFor(ProviderId provider) {
    for (final detection in _detections) {
      if (detection.provider == provider) return detection;
    }
    return null;
  }

  List<ProviderId> get installedProviders => [
    for (final detection in _detections)
      if (detection.detected) detection.provider,
  ];

  bool get hasProvidersEnabled =>
      ProviderId.values.any((provider) => _config.isEnabled(provider));

  int get enabledProviderCount =>
      ProviderId.values.where(_config.isEnabled).length;

  bool get needsOnboarding => !_config.onboardingCompleted;

  /// Evita dois assistentes abertos quando há mais de uma rota montada.
  bool tryClaimWizard() {
    if (_wizardVisible) return false;
    _wizardVisible = true;
    return true;
  }

  void releaseWizard() {
    _wizardVisible = false;
  }

  /// Maior folga: 100% menos a janela MENOS consumida (decisão do usuário
  /// no teste do Ponto 15 — substitui a menor folga, que lia invertida).
  double? get estimatedAvailablePercent {
    final quota = loosest;
    if (quota == null) return null;
    final value = 100 - quota.window.usedPercent;
    return value < 0 ? 0 : value;
  }

  List<ProviderSnapshot> get visibleSnapshots {
    final results = _envelope?.results ?? const <ProviderSnapshot>[];
    final enabled = results
        .where((snapshot) {
          if (!_config.isEnabled(snapshot.provider)) return false;
          final surface = snapshot.surface;
          if (surface != null &&
              !_config.isSurfaceEnabled(snapshot.provider, surface)) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
    enabled.sort((a, b) {
      final byRank = _config
          .providerRank(a.provider)
          .compareTo(_config.providerRank(b.provider));
      if (byRank != 0) return byRank;
      return a.provider.displayName.toLowerCase().compareTo(
        b.provider.displayName.toLowerCase(),
      );
    });
    return enabled;
  }

  /// Há snapshot detectado, mesmo invisível (desativado/oculto): distingue
  /// "nada detectado" de "tudo desativado" no mini vazio (Ponto 11).
  bool get hasAnySnapshot => _envelope?.results.isNotEmpty ?? false;

  /// Janelas que devem aparecer, respeitando a visibilidade configurada.
  List<QuotaWindow> windowsFor(
    ProviderSnapshot snapshot, {
    bool includeOnDemand = true,
  }) {
    return [
      for (final window in snapshot.windows)
        if (_config.visibilityFor(snapshot.provider, window.id) ==
            WindowVisibility.always)
          window
        else if (includeOnDemand &&
            _config.visibilityFor(snapshot.provider, window.id) ==
                WindowVisibility.onDemand)
          window,
    ];
  }

  /// Conjunto único de risco (regra do Ponto 2): janelas sempre visíveis
  /// + sob demanda. Ocultas ficam fora de badge, folga, atenção, bandeja,
  /// resets e notificações — continuam sendo consultadas, só não contam.
  List<QuotaWindow> riskWindowsFor(ProviderSnapshot snapshot) =>
      windowsFor(snapshot, includeOnDemand: true);

  /// Pior janela do conjunto de risco, por severidade (ver
  /// `worstWindowAmong` no models).
  QuotaWindow? worstRiskWindow(ProviderSnapshot snapshot) =>
      worstWindowAmong(riskWindowsFor(snapshot));

  List<QuotaWindow> onDemandWindowsFor(ProviderSnapshot snapshot) => [
    for (final window in snapshot.windows)
      if (_config.visibilityFor(snapshot.provider, window.id) ==
          WindowVisibility.onDemand)
        window,
  ];

  int onDemandCount(ProviderSnapshot snapshot) =>
      onDemandWindowsFor(snapshot).length;

  bool get isEmpty =>
      _initialized &&
      !_loading &&
      _envelope != null &&
      visibleSnapshots.isEmpty;

  List<QdeckErrorInfo> get globalErrors {
    final envelope = _envelope;
    if (envelope == null) return const <QdeckErrorInfo>[];
    final perProvider = <String>{
      for (final snapshot in envelope.results)
        for (final error in snapshot.errors) '${error.code}|${error.message}',
    };
    return envelope.errors
        .where(
          (error) => !perProvider.contains('${error.code}|${error.message}'),
        )
        .toList(growable: false);
  }

  /// Janela de maior uso dentro do conjunto de risco: a folga é
  /// `100 − uso` dela (menor restante), mesmo conjunto do badge.
  TightestQuota? get tightest {
    TightestQuota? result;
    for (final snapshot in visibleSnapshots) {
      if (hasAuthError(snapshot)) continue;
      for (final window in riskWindowsFor(snapshot)) {
        if (result == null || window.usedPercent > result.window.usedPercent) {
          result = TightestQuota(snapshot: snapshot, window: window);
        }
      }
    }
    return result;
  }

  /// Janela de MENOR uso dentro do conjunto de risco (mesma exclusão de
  /// auth do [tightest]): a maior folga é `100 − uso` dela. Alimenta o KPI
  /// "Maior folga" do header (decisão do usuário no Ponto 15).
  TightestQuota? get loosest {
    TightestQuota? result;
    for (final snapshot in visibleSnapshots) {
      if (hasAuthError(snapshot)) continue;
      for (final window in riskWindowsFor(snapshot)) {
        if (result == null || window.usedPercent < result.window.usedPercent) {
          result = TightestQuota(snapshot: snapshot, window: window);
        }
      }
    }
    return result;
  }

  /// Provedores que pedem ação: erro de autenticação, dado velho ou janela
  /// em aviso/crítico. Usado pela faixa "Precisa de atenção".
  ///
  /// Ordenado por severidade (Ponto 12) — auth > limited > critical >
  /// warning > stale — para o corte nos 3 primeiros da faixa mostrar os
  /// piores, não os primeiros da ordem dos cards. Desempate: maior % usado
  /// da pior janela, depois a ordem dos cards.
  List<ProviderSnapshot> get attentionProviders {
    final flagged = <({ProviderSnapshot snapshot, int index})>[];
    final visible = visibleSnapshots;
    for (var i = 0; i < visible.length; i++) {
      final snapshot = visible[i];
      if (hasAuthError(snapshot) ||
          snapshot.stale ||
          switch (worstRiskWindow(snapshot)?.status) {
            QuotaStatus.warning ||
            QuotaStatus.critical ||
            QuotaStatus.limited => true,
            _ => false,
          }) {
        flagged.add((snapshot: snapshot, index: i));
      }
    }
    flagged.sort((a, b) {
      final byRank = _attentionRank(b.snapshot)
          .compareTo(_attentionRank(a.snapshot));
      if (byRank != 0) return byRank;
      final byUsed = (worstRiskWindow(b.snapshot)?.usedPercent ?? 0).compareTo(
        worstRiskWindow(a.snapshot)?.usedPercent ?? 0,
      );
      if (byUsed != 0) return byUsed;
      return a.index.compareTo(b.index);
    });
    return [for (final entry in flagged) entry.snapshot];
  }

  /// auth (5) acima da severidade de status (limited 4 … ok 0); stale sozinho
  /// vale 1 — acima de ok, abaixo de qualquer aviso de uso.
  int _attentionRank(ProviderSnapshot snapshot) {
    if (hasAuthError(snapshot)) return 5;
    final severity = quotaStatusSeverity(
      worstRiskWindow(snapshot)?.status ?? QuotaStatus.ok,
    );
    return snapshot.stale && severity < 1 ? 1 : severity;
  }

  /// Momento da última coleta (envelope). É o que o header mostra: o dado mais
  /// antigo pode ser um histórico de 40 dias de um provider, o que não significa
  /// que o app não atualizou.
  DateTime? get lastRefreshAt => _envelope?.generatedAt;

  /// Momento do dado mais antigo exibido. Evita dizer "atualizado agora"
  /// quando parte dos provedores veio do cache.
  DateTime? get lastUpdatedAt {
    DateTime? oldest;
    for (final snapshot in visibleSnapshots) {
      final fetched = snapshot.fetchedAt;
      if (oldest == null || fetched.isBefore(oldest)) oldest = fetched;
    }
    return oldest ?? _envelope?.generatedAt;
  }

  bool get hasStaleData =>
      _error != null || visibleSnapshots.any((snapshot) => snapshot.stale);

  List<UpcomingReset> upcomingResets({
    int limit = 4,
    Duration horizon = const Duration(hours: 48),
  }) {
    final now = DateTime.now().toUtc();
    final cutoff = now.add(horizon);
    final resets = <UpcomingReset>[];
    for (final snapshot in visibleSnapshots) {
      if (hasAuthError(snapshot)) continue;
      for (final window in riskWindowsFor(snapshot)) {
        final reset = window.resetsAt;
        if (reset == null || !reset.isAfter(now) || reset.isAfter(cutoff)) {
          continue;
        }
        resets.add(UpcomingReset(snapshot: snapshot, window: window));
      }
    }
    resets.sort((a, b) => a.window.resetsAt!.compareTo(b.window.resetsAt!));
    // O mesmo reset pode aparecer em grupos diferentes do Antigravity com
    // o mesmo rótulo ("5 horas") no mesmo instante: são grupos distintos,
    // então o grupo entra na chave (Ponto 4).
    final seen = <String>{};
    final unique = <UpcomingReset>[];
    for (final reset in resets) {
      final key =
          '${reset.snapshot.provider.wireName}:${reset.window.group ?? ''}:'
          '${reset.window.label}:'
          '${reset.window.resetsAt!.toIso8601String()}';
      if (!seen.add(key)) continue;
      unique.add(reset);
      if (unique.length >= limit) break;
    }
    return unique;
  }

  UpcomingReset? get nextReset {
    final resets = upcomingResets(limit: 1);
    return resets.isEmpty ? null : resets.first;
  }

  HistorySummary? historyFor(ProviderId provider, String windowId) =>
      _history['${provider.wireName}:$windowId'];

  ThemeMode get themeMode =>
      switch ((_themePreview ?? _config.theme).trim().toLowerCase()) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  Future<void> initialize({bool force = false}) async {
    if (_initializing) return;
    if (_initialized && !force) return;
    _initializing = true;
    _initRetryTimer?.cancel();
    _initRetryTimer = null;
    if (_envelope == null) {
      _loading = true;
      _safeNotify();
    }

    // O dedupe das notificações não depende do core: carrega mesmo que o
    // summary falhe, para que leituras posteriores não repitam avisos.
    await _loadNotificationState();

    var succeeded = false;
    try {
      final summary = await _api.fetchSummary();
      if (_disposed) return;
      _envelope = summary.envelope;
      _reconcileSurfacesWithRead();
      _config = summary.config;
      _meta = summary.meta;
      _refreshFailedProviders.clear();
      _error = null;
      _summaryLoaded = true;
      _initFailures = 0;
      _lastRefreshCompletedAt = _now();
      succeeded = true;
      final actualLaunchAtLogin = await isLaunchAtLoginEnabled?.call();
      if (actualLaunchAtLogin != null &&
          actualLaunchAtLogin != _config.launchAtLogin) {
        _config = _config.copyWith(launchAtLogin: actualLaunchAtLogin);
      }
      if (_config.launchAtLogin) {
        unawaited(_applyLaunchAtLogin(true));
      }
      _scheduleTimer();
      _scheduleUpdateTimer();
      _loading = false;
      _initialized = true;
      _safeNotify();
      if (_config.notificationsEnabled) {
        unawaited(requestNotificationPermission());
      }
      unawaited(_evaluateNotifications(summary.envelope));
      unawaited(_publishRemote());
      if (_config.checkUpdates) unawaited(checkForUpdates());
      // Na primeira execução a detecção define o que aparece no painel; nas
      // seguintes ela é complementar e não deve atrasar a abertura.
      if (_config.onboardingCompleted) {
        unawaited(detectProviders());
      } else {
        await detectProviders();
      }
    } on ApiException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Não foi possível carregar os dados locais. Verifique as credenciais e tente novamente.';
    } finally {
      _loading = false;
      _initialized = true;
      _initializing = false;
      if (!_disposed) {
        // O polling começa mesmo após falha: sem isso o app ficava parado
        // até o usuário clicar em "Tentar de novo".
        if (_timer == null) _scheduleTimer();
        if (_updateTimer == null) _scheduleUpdateTimer();
        if (!succeeded && !_summaryLoaded) _scheduleInitRetry();
      }
      _safeNotify();
    }
  }

  Future<void> retry() => initialize(force: true);

  Future<void> _loadNotificationState() async {
    if (_notificationStateLoaded) return;
    try {
      _notificationPolicy = await _notificationStore.load();
      _notificationStateLoaded = true;
      _lastSavedNotificationJson = jsonEncode(_notificationPolicy.toJson());
    } catch (_) {
      // Sem estado salvo: começa do zero.
    }
  }

  /// Nova tentativa do carregamento inicial com backoff exponencial.
  void _scheduleInitRetry() {
    _initRetryTimer?.cancel();
    final factor = 1 << (_initFailures.clamp(0, 10));
    _initFailures++;
    var delay = initRetryBaseDelay * factor;
    if (delay > _maxInitRetryDelay) delay = _maxInitRetryDelay;
    _initRetryTimer = Timer(delay, () {
      _initRetryTimer = null;
      if (_disposed || _summaryLoaded) return;
      unawaited(initialize(force: true));
    });
  }

  /// Próxima nova tentativa agendada após falha no carregamento inicial.
  @visibleForTesting
  bool get hasPendingInitRetry => _initRetryTimer?.isActive ?? false;

  /// Timer de polling ativo.
  @visibleForTesting
  bool get isPolling => _timer?.isActive ?? false;

  /// A detecção diz "instalado e autenticado" mesmo quando a leitura falhou por
  /// login. Aqui a leitura manda: a superfície que falhou aparece sem login em
  /// todas as telas (Configurações, assistente, chips).
  void _reconcileSurfacesWithRead() {
    final envelope = _envelope;
    if (envelope == null || _detections.isEmpty) return;
    final failed = <ProviderId, ProviderSurface?>{};
    for (final result in envelope.results) {
      if (hasAuthError(result)) {
        failed[result.provider] = result.surface;
      }
    }
    if (failed.isEmpty) return;

    var changed = false;
    final updated = <DetectionResult>[];
    for (final detection in _detections) {
      if (!failed.containsKey(detection.provider)) {
        updated.add(detection);
        continue;
      }
      final failedSurface = failed[detection.provider];
      var detectionChanged = false;
      final surfaces = <SurfaceState>[];
      for (final surface in detection.surfaces) {
        final matchesSurface =
            failedSurface == null || failedSurface == surface.surface;
        if (surface.authenticated && matchesSurface) {
          detectionChanged = true;
          surfaces.add(
            surface.copyWith(
              authenticated: false,
              reason: 'Login necessário (a última leitura falhou).',
            ),
          );
        } else {
          surfaces.add(surface);
        }
      }
      changed = changed || detectionChanged;
      updated.add(
        detectionChanged ? detection.copyWith(surfaces: surfaces) : detection,
      );
    }
    if (changed) _detections = updated;
  }

  Future<void>? _refreshFuture;
  bool _refreshDirty = false;

  /// Pedidos que chegaram durante uma rodada. Um refresh completo pendente
  /// nunca é rebaixado por um pedido de um provedor só que chegue depois.
  bool _queuedFull = false;
  final Set<ProviderId> _queuedProviders = <ProviderId>{};
  bool _nextSilent = true;
  bool _nextForceDetect = false;

  /// Atualiza as quotas. Chamadas concorrentes não são descartadas: quem
  /// chega durante uma execução aguarda e pede uma nova rodada no final,
  /// devolvendo dados realmente frescos para botão e wizard. Os pedidos
  /// pendentes são somados (completo vence; provedores distintos são todos
  /// lidos).
  ///
  /// [forceDetect] revalida a detecção de instalados antes de ler. Por padrão
  /// vale `!silent`: botão manual força (binário instalado depois do start
  /// aparece), o polling silencioso não (sondar a cada ciclo custa caro).
  Future<void> refresh({
    ProviderId? provider,
    bool silent = false,
    bool? forceDetect,
  }) {
    final resolvedForceDetect = forceDetect ?? !silent;
    final running = _refreshFuture;
    if (running != null) {
      _refreshDirty = true;
      if (provider == null) {
        _queuedFull = true;
      } else {
        _queuedProviders.add(provider);
      }
      _nextSilent = _nextSilent && silent;
      _nextForceDetect = _nextForceDetect || resolvedForceDetect;
      return running;
    }
    final future = _drainRefresh(
      provider: provider,
      silent: silent,
      forceDetect: resolvedForceDetect,
    );
    _refreshFuture = future;
    return future;
  }

  Future<void> _drainRefresh({
    ProviderId? provider,
    bool silent = false,
    bool forceDetect = false,
  }) async {
    // `null` na lista = refresh completo.
    var targets = <ProviderId?>[provider];
    var nextSilent = silent;
    var nextForceDetect = forceDetect;
    _refreshing = true;
    _setRefreshingProviders(targets);
    _nextSilent = true;
    _nextForceDetect = false;
    if (!nextSilent) _safeNotify();
    try {
      while (true) {
        _refreshDirty = false;
        _setRefreshingProviders(targets);
        for (final target in targets) {
          await _refreshOnce(provider: target, forceDetect: nextForceDetect);
          if (_disposed) return;
        }
        if (!_refreshDirty) break;
        targets = _queuedFull
            ? <ProviderId?>[null]
            : <ProviderId?>[..._queuedProviders];
        _queuedFull = false;
        _queuedProviders.clear();
        nextSilent = _nextSilent;
        _nextSilent = true;
        nextForceDetect = _nextForceDetect;
        _nextForceDetect = false;
        if (!nextSilent) _safeNotify();
      }
    } finally {
      _refreshing = false;
      _refreshingProviders.clear();
      _refreshFuture = null;
      _queuedFull = false;
      _queuedProviders.clear();
      _safeNotify();
    }
  }

  Future<void> _refreshOnce({
    ProviderId? provider,
    bool forceDetect = false,
  }) async {
    try {
      final fresh = await _api.refresh(
        provider: provider,
        forceDetect: forceDetect,
      );
      if (_disposed) return;
      // O core devolve só o provedor pedido: junta ao envelope atual em vez
      // de sumir com os outros cards.
      final envelope = mergeRefreshedEnvelope(
        previous: _envelope,
        fresh: fresh,
        provider: provider,
      );
      _envelope = envelope;
      _reconcileSurfacesWithRead();
      _clearRefreshFailed(provider);
      _error = null;
      _lastRefreshCompletedAt = _now();
      _safeNotify();
      unawaited(_evaluateNotifications(envelope));
      unawaited(_publishRemote());
    } on ApiException catch (error) {
      _markRefreshFailed(provider);
      _error = error.message;
    } catch (_) {
      _markRefreshFailed(provider);
      _error = 'Não foi possível atualizar as quotas. Os dados anteriores continuam na tela.';
    }
  }

  void _setRefreshingProviders(List<ProviderId?> targets) {
    _refreshingProviders.clear();
    if (targets.contains(null)) {
      _refreshingProviders.addAll(ProviderId.values);
    } else {
      _refreshingProviders.addAll(targets.whereType<ProviderId>());
    }
  }

  void _markRefreshFailed(ProviderId? provider) {
    if (provider == null) {
      _refreshFailedProviders.addAll(ProviderId.values);
    } else {
      _refreshFailedProviders.add(provider);
    }
  }

  void _clearRefreshFailed(ProviderId? provider) {
    if (provider == null) {
      _refreshFailedProviders.clear();
    } else {
      _refreshFailedProviders.remove(provider);
    }
  }

  /// Aplica o tema só em memória, para preview imediato no sheet. Não toca
  /// no [config] persistido.
  void applyThemePreview(String theme) {
    if (_themePreview == theme) return;
    _themePreview = theme;
    _safeNotify();
  }

  /// Descarta a pré-visualização e volta ao tema salvo.
  void clearThemePreview() {
    if (_themePreview == null) return;
    _themePreview = null;
    _safeNotify();
  }

  /// Gravação pendente: uma função aplicada sobre a configuração mais recente
  /// no momento em que a gravação de fato acontece.
  AppConfig Function(AppConfig latest)? _pendingSave;

  /// Todas as gravações pendentes são de segundo plano (detecção): falha não
  /// vira erro na tela.
  bool _pendingSaveBackground = true;
  Future<bool>? _saveFuture;
  bool _lastSaveResult = true;

  /// Grava as configurações em série. Chamadas durante uma gravação são
  /// coalescidas: o snapshot mais recente é o que fica no disco.
  Future<bool> saveSettings(AppConfig next) {
    // Escolha explícita do usuário substitui o que estiver na fila.
    _pendingSave = (_) => next;
    _pendingSaveBackground = false;
    return _runSaveQueue();
  }

  /// Enfileira uma alteração que deve ser aplicada sobre a configuração mais
  /// recente (ex.: resultado da detecção), sem sobrescrever escolhas feitas
  /// pelo usuário no assistente ou nas configurações.
  Future<bool> _savePatch(AppConfig Function(AppConfig latest) patch) {
    final previous = _pendingSave;
    _pendingSave = previous == null
        ? patch
        : (latest) => patch(previous(latest));
    return _runSaveQueue();
  }

  Future<bool> _runSaveQueue() {
    final running = _saveFuture;
    if (running != null) {
      return running.then((_) => _lastSaveResult);
    }
    final future = _drainSaves();
    _saveFuture = future;
    return future;
  }

  Future<bool> _drainSaves() async {
    _saving = true;
    _safeNotify();
    var ok = true;
    try {
      while (_pendingSave != null) {
        final apply = _pendingSave!;
        final background = _pendingSaveBackground;
        _pendingSave = null;
        _pendingSaveBackground = true;
        ok = await _saveConfig(apply(_config), background: background);
      }
    } finally {
      _lastSaveResult = ok;
      _saving = false;
      _saveFuture = null;
      _safeNotify();
    }
    return ok;
  }

  Future<bool> _saveConfig(AppConfig next, {bool background = false}) async {
    try {
      final previous = _config;
      final saved = await _api.saveSettings(next);
      _config = saved;
      if (!background) {
        _error = null;
        // O tema salvo passa a valer; a pré-visualização acabou.
        _themePreview = null;
      }
      if (previous.launchAtLogin != saved.launchAtLogin) {
        final applied = await _applyLaunchAtLogin(saved.launchAtLogin);
        if (!applied) {
          _error =
              'Configurações salvas, mas não foi possível alterar a '
              'inicialização automática do sistema.';
          // Não salvar sucesso que o SO recusou (Ponto 17): o toggle volta
          // ao estado real em memória (reconciliação no próximo launch já
          // existia, mas só em memória e sem persistir a correção).
          _config = _config.copyWith(launchAtLogin: previous.launchAtLogin);
        }
      }
      _scheduleTimer();
      _scheduleUpdateTimer();
      // Ordem e janelas ocultas valem também no celular.
      unawaited(_publishRemote());
      if (!previous.notificationsEnabled && saved.notificationsEnabled) {
        await requestNotificationPermission();
        final envelope = _envelope;
        if (envelope != null) unawaited(_evaluateNotifications(envelope));
      }
      if (!previous.checkUpdates && saved.checkUpdates) {
        unawaited(checkForUpdates(force: true));
      }
      return true;
    } on ApiException catch (error) {
      if (background) {
        // Detecção é complementar: mantém a mudança em memória.
        _config = next;
      } else {
        _error = error.message;
      }
      return false;
    } catch (_) {
      if (background) {
        _config = next;
      } else {
        _error = 'Não foi possível salvar as configurações. Tente novamente.';
      }
      return false;
    }
  }

  Future<bool> _applyLaunchAtLogin(bool enabled) async {
    final callback = onLaunchAtLoginChanged;
    if (callback == null) return true;
    try {
      return await callback(enabled);
    } catch (_) {
      return false;
    }
  }

  Future<HistorySummary?> loadHistory(
    ProviderId provider,
    String windowId, {
    int hours = 24,
  }) async {
    try {
      final history = await _api.fetchHistory(
        provider: provider,
        windowId: windowId,
        hours: hours,
      );
      _history['${provider.wireName}:$windowId'] = history;
      _historyFailed = false;
      _safeNotify();
      return history;
    } catch (_) {
      // Histórico é complementar: não derruba o painel, mas a falha
      // fica visível na Tendência em vez de virar "sem amostras".
      _historyFailed = true;
      _safeNotify();
      return null;
    }
  }

  Future<void> detectProviders({bool force = false}) {
    if (force) {
      _detectionFuture = null;
    }
    return _detectionFuture ??= _runDetection(explicit: force);
  }

  /// Nova varredura pedida pelo usuário (bandeja/assistente).
  Future<void> redetect() async {
    final pending = _detectionFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
    _detectionFuture = null;
    await detectProviders(force: true);
  }

  Future<void> _runDetection({bool explicit = false}) async {
    _detecting = true;
    _detectionError = null;
    _safeNotify();
    try {
      _detections = await _api.detect();
      _reconcileSurfacesWithRead();
      final installed = <ProviderId>{
        for (final detection in _detections)
          if (detection.detected) detection.provider,
      };
      if (_detections.isEmpty) return;

      // A gravação passa pela fila de configurações e é aplicada sobre a
      // configuração mais recente: o que o usuário escolheu no assistente ou
      // nas configurações enquanto a detecção rodava não é sobrescrito.
      final firstRun = !_config.onboardingCompleted;
      if (firstRun) {
        // Primeira execução: o painel mostra só o que existe e o resultado
        // é persistido para não depender do wizard.
        await _savePatch((latest) {
          if (latest.onboardingCompleted) return latest;
          return latest.copyWith(
            providers: {
              for (final provider in ProviderId.values)
                provider.wireName: installed.contains(provider),
            },
          );
        });
      } else if (explicit) {
        // Detecção pedida pelo usuário só liga o que achou; nunca desliga.
        if (installed.any((provider) => !_config.isEnabled(provider))) {
          await _savePatch((latest) {
            if (installed.every(latest.isEnabled)) return latest;
            return latest.copyWith(
              providers: {
                ...latest.providers,
                for (final provider in installed) provider.wireName: true,
              },
            );
          });
        }
      }
    } catch (_) {
      // Detecção é complementar: mantém o que já havia, mas a falha
      // fica visível (senão o painel finge estar "Detectando…" sempre).
      _detectionError =
          'Não foi possível detectar os provedores. '
          'Tente verificar de novo.';
    } finally {
      _detecting = false;
      _detectionFuture = null;
      _safeNotify();
    }
  }

  void _scheduleTimer() {
    _timer?.cancel();
    final seconds = _config.refreshSeconds;
    if (seconds <= 0) return;
    _timer = Timer.periodic(Duration(seconds: seconds), (_) => pollTick());
  }

  DateTime? _lastHiddenPollAt;

  /// Um tique do polling. Com a janela visível segue o intervalo configurado;
  /// oculta na bandeja, lê a cada [hiddenRefreshWithNotifications] (para
  /// poder notificar) ou, sem notificações, a cada
  /// [hiddenRefreshWithoutNotifications] para o tooltip/ícone da bandeja não
  /// ficarem parados no tempo.
  @visibleForTesting
  void pollTick() {
    if (_disposed) return;
    // Antes do primeiro summary quem tenta de novo é o backoff do initialize.
    if (!_summaryLoaded) return;
    if (!_windowActive) {
      final interval =
          _config.notificationsEnabled || (remote?.enabled ?? false)
          ? hiddenRefreshWithNotifications
          : hiddenRefreshWithoutNotifications;
      final now = _now();
      final last = _latest(_lastRefreshCompletedAt, _lastHiddenPollAt);
      if (last != null && now.difference(last) < interval) return;
      _lastHiddenPollAt = now;
    }
    unawaited(refresh(silent: true));
  }

  static DateTime? _latest(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }

  /// Gera o código (liga o envio ou troca o anterior) e já envia.
  Future<void> pairRemote() async {
    await remote?.pair();
    _safeNotify();
    unawaited(_publishRemote());
  }

  Future<void> disableRemote() async {
    await remote?.disable();
    _safeNotify();
  }

  Future<void> _publishRemote() async {
    final publisher = remote;
    final envelope = _envelope;
    if (publisher == null || !publisher.enabled || envelope == null) return;
    await publisher.publish(RemoteSnapshot.fromEnvelope(envelope, _config));
    _safeNotify();
  }

  /// Pede permissão de notificação (macOS) quando o usuário ativa o recurso.
  Future<void> requestNotificationPermission() async {
    try {
      await onRequestNotificationPermission?.call();
    } catch (_) {}
  }

  /// Envia uma notificação de teste para validar a entrega no sistema.
  /// Devolve o resultado real do serviço — "enviado" quando ele não estava
  /// pronto era mentira silenciosa.
  Future<bool> sendTestNotification() async {
    final notifier = _notifier;
    if (notifier == null) return false;
    return notifier.show(
      const NotificationMessage(
        title: 'QuotaDeck',
        body: 'Notificações ativas. Você será avisado ao cruzar os limites.',
      ),
    );
  }

  Future<void> _evaluateNotifications(SnapshotEnvelope envelope) async {
    if (!_config.notificationsEnabled) return;
    // A travessia é sempre registrada (dedupe), mesmo com o painel à frente;
    // só o toast é suprimido nesse caso, porque o usuário já vê o estado. Sem
    // isso, esconder a janela logo depois disparava um aviso "atrasado".
    final messages = _notificationPolicy.evaluate(
      envelope: envelope,
      config: _config,
    );
    final notifier = _notifier;
    if (!_windowActive && notifier != null) {
      for (final message in messages) {
        await notifier.show(message);
      }
    }
    // Persiste só quando o estado muda de fato: `evaluate` roda a cada
    // leitura e, sem mudança, regravar era escrita + chmod por poll.
    final serialized = jsonEncode(_notificationPolicy.toJson());
    if (serialized != _lastSavedNotificationJson) {
      _lastSavedNotificationJson = serialized;
      await _notificationStore.save(_notificationPolicy);
    }
  }

  void _scheduleUpdateTimer() {
    _updateTimer?.cancel();
    if (_updateService == null || !_config.checkUpdates) return;
    _updateTimer = Timer.periodic(
      const Duration(hours: 24),
      (_) => unawaited(checkForUpdates(force: true)),
    );
  }

  /// Consulta a última release; silencioso em qualquer falha.
  Future<void> checkForUpdates({bool force = false}) async {
    final service = _updateService;
    if (service == null) return;
    if (!_config.checkUpdates && !force) return;
    final now = DateTime.now();
    final last = _lastUpdateCheck;
    if (!force &&
        last != null &&
        now.difference(last) < const Duration(hours: 24)) {
      return;
    }
    _lastUpdateCheck = now;
    final info = await service.check(currentVersion: appVersion);
    if (info == null || _disposed) return;
    _dismissedUpdateVersion ??= await _updateDismissalStore.load();
    // O usuário já dispensou esta versão: só volta a avisar na próxima.
    if (_dismissedUpdateVersion != null &&
        service.compareVersions(info.version, _dismissedUpdateVersion!) <= 0) {
      return;
    }
    if (_disposed) return;
    _update = info;
    _safeNotify();
  }

  String? _dismissedUpdateVersion;

  /// Esconde o banner e lembra a versão dispensada (persistido em disco).
  void dismissUpdate() {
    final info = _update;
    _update = null;
    if (info != null) {
      _dismissedUpdateVersion = info.version;
      unawaited(_updateDismissalStore.save(info.version));
    }
    _safeNotify();
  }

  Future<bool> openUpdate() async {
    final info = _update;
    final service = _updateService;
    if (info == null || service == null) return false;
    return service.openExternal(info.url);
  }

  /// Janela visível (true) ou oculta/minimizada na bandeja (false).
  bool get windowActive => _windowActive;

  /// Desacelera o polling quando a janela está oculta na bandeja. Ao voltar,
  /// lê sem cache — a menos que a última leitura tenha acabado de acontecer.
  void setWindowActive(bool active) {
    if (_windowActive == active) return;
    _windowActive = active;
    if (!active || !_summaryLoaded) return;
    final last = _lastRefreshCompletedAt;
    if (last != null && _now().difference(last) < showRefreshDebounce) {
      return;
    }
    unawaited(refresh(silent: true));
  }

  /// Fecha recursos pendentes antes de encerrar o processo.
  Future<void> shutdown() async {
    _timer?.cancel();
    _updateTimer?.cancel();
    _initRetryTimer?.cancel();
    _disposed = true;
    await _api.close();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _updateTimer?.cancel();
    _initRetryTimer?.cancel();
    unawaited(_api.close());
    super.dispose();
  }
}
