import 'dart:async';

import 'package:quota_deck/src/api/quota_api.dart';
import 'package:quota_deck/src/desktop/notification_service.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

import 'fake_api.dart';

/// Fake que conta refreshes, falha o summary N vezes e pode segurar saves.
class ScriptedApi extends FakeQuotaApi {
  ScriptedApi({
    super.config,
    super.installedProviders,
    this.summaryFailures = 0,
  });

  int summaryFailures;
  int summaryCalls = 0;
  int refreshCalls = 0;
  final List<ProviderId?> refreshedProviders = [];

  /// Enquanto não nulo, cada `saveSettings` espera este gate.
  Completer<void>? saveGate;
  int _concurrentSaves = 0;
  int maxConcurrentSaves = 0;
  final List<AppConfig> savedConfigs = [];

  @override
  Future<SummaryPayload> fetchSummary() async {
    summaryCalls++;
    if (summaryFailures > 0) {
      summaryFailures--;
      throw const ApiException('Falha simulada no summary.');
    }
    return super.fetchSummary();
  }

  @override
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  }) {
    refreshCalls++;
    refreshedProviders.add(provider);
    return super.refresh(provider: provider, forceDetect: forceDetect);
  }

  @override
  Future<AppConfig> saveSettings(AppConfig config) async {
    _concurrentSaves++;
    if (_concurrentSaves > maxConcurrentSaves) {
      maxConcurrentSaves = _concurrentSaves;
    }
    try {
      final gate = saveGate;
      if (gate != null) await gate.future;
      savedConfigs.add(config);
      return await super.saveSettings(config);
    } finally {
      _concurrentSaves--;
    }
  }
}

/// Uma janela só, com uso ajustável, para testar notificações.
class SingleWindowApi implements QuotaApi {
  SingleWindowApi({required this.used});

  double used;
  AppConfig config = AppConfig.defaults().copyWith(
    onboardingCompleted: true,
    notificationsEnabled: true,
    refreshSeconds: 0,
    warningThreshold: 80,
    criticalThreshold: 95,
  );

  SnapshotEnvelope _envelope() => SnapshotEnvelope(
    generatedAt: DateTime.now().toUtc(),
    results: [
      ProviderSnapshot(
        provider: ProviderId.claude,
        account: const AccountInfo(label: 'Claude'),
        windows: [
          QuotaWindow(
            id: 'five_hour',
            label: '5 horas',
            kind: WindowKind.session,
            usedPercent: used,
            remainingPercent: 100 - used,
            resetsAt: DateTime.utc(2030, 1, 1),
            status: statusForUsed(used),
            source: SourceKind.api,
          ),
        ],
        source: 'test',
        fetchedAt: DateTime.now().toUtc(),
      ),
    ],
  );

  @override
  Future<SummaryPayload> fetchSummary() async => SummaryPayload(
    envelope: _envelope(),
    config: config,
    meta: const ApiMeta(version: 'test'),
  );

  @override
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  }) async => _envelope();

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
  Future<AppConfig> fetchSettings() async => config;

  @override
  Future<AppConfig> saveSettings(AppConfig next) async => config = next;

  @override
  Future<void> close() async {}
}

class RecordingNotifier implements Notifier {
  final List<NotificationMessage> shown = [];

  @override
  Future<bool> show(NotificationMessage message) async {
    shown.add(message);
    return true;
  }
}

/// Notifier que sempre falha na entrega (para o teste honesto).
class FailingNotifier implements Notifier {
  @override
  Future<bool> show(NotificationMessage message) async => false;
}

/// Store em memória que conta quantas vezes o estado foi carregado/salvo.
class CountingNotificationStore extends NotificationStateStore {
  CountingNotificationStore() : super(null);

  int loads = 0;
  int saves = 0;

  @override
  Future<NotificationPolicy> load() async {
    loads++;
    return NotificationPolicy();
  }

  @override
  Future<void> save(NotificationPolicy policy) async {
    saves++;
  }
}
