import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:quota_deck_cli/quota_deck_cli.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

class FakeQuotaService implements QuotaService {
  AppConfig config = AppConfig.defaults();
  SnapshotEnvelope envelope = sampleEnvelope();
  List<DoctorCheck> doctorChecks = const [
    DoctorCheck(
      provider: ProviderId.opencode,
      id: 'db',
      label: 'Banco do OpenCode',
      status: DoctorStatus.ok,
      message: 'Encontrado',
    ),
  ];

  int snapshotCalls = 0;
  bool lastIncludeDisabled = false;

  /// Simula provedores desligados na config: somem do envelope e respeitam
  /// `includeDisabled`.
  Set<ProviderId> disabledProviders = {};

  /// Faz o snapshot lançar da N-ésima chamada em diante;
  /// `throwOnlyOnSnapshotCall` lança só naquela chamada (transitória de
  /// `watch`); `throwEverySnapshot` lança em todas.
  int throwOnSnapshotCall = 0;
  int throwOnlyOnSnapshotCall = 0;
  bool throwEverySnapshot = false;
  int refreshCalls = 0;
  int doctorCalls = 0;
  int historyCalls = 0;
  bool disposed = false;
  bool emptyHistory = false;

  Set<ProviderId>? lastProviders;
  bool? lastNoCache;
  ProviderId? lastHistoryProvider;
  String? lastHistoryWindow;
  Duration? lastHistoryDuration;

  @override
  Future<SnapshotEnvelope> snapshot({
    Set<ProviderId>? providers,
    bool noCache = false,
    bool includeDisabled = false,
  }) async {
    snapshotCalls++;
    if (throwEverySnapshot ||
        (throwOnSnapshotCall > 0 && snapshotCalls >= throwOnSnapshotCall) ||
        (throwOnlyOnSnapshotCall > 0 &&
            snapshotCalls == throwOnlyOnSnapshotCall)) {
      throw const QdeckException(
        code: QdeckErrorCode.network,
        provider: ProviderId.opencode,
        message: 'offline',
      );
    }
    lastProviders = providers;
    lastNoCache = noCache;
    lastIncludeDisabled = includeDisabled;
    if (includeDisabled || disabledProviders.isEmpty) return envelope;
    final selected = (providers ?? ProviderId.values.toSet()).difference(
      disabledProviders,
    );
    return SnapshotEnvelope(
      results: [
        for (final result in envelope.results)
          if (selected.contains(result.provider)) result,
      ],
      errors: envelope.errors,
      generatedAt: envelope.generatedAt,
    );
  }

  @override
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  }) async {
    refreshCalls++;
    return envelope;
  }

  @override
  Future<List<DetectionResult>> detect() async => const [];

  @override
  Future<List<DoctorCheck>> doctor() async {
    doctorCalls++;
    return doctorChecks;
  }

  @override
  Future<AppConfig> getConfig() async => config;

  @override
  Future<AppConfig> updateConfig(AppConfig value) async {
    config = value;
    return config;
  }

  @override
  Future<HistorySummary> history({
    required ProviderId provider,
    required String windowId,
    Duration window = const Duration(hours: 24),
  }) async {
    historyCalls++;
    lastHistoryProvider = provider;
    lastHistoryWindow = windowId;
    lastHistoryDuration = window;
    return HistorySummary(
      provider: provider,
      windowId: windowId,
      samples: emptyHistory
          ? const []
          : [
              HistorySample(
                provider: provider,
                windowId: windowId,
                usedPercent: 10,
                fetchedAt: DateTime.utc(2026, 11, 8, 13),
              ),
              HistorySample(
                provider: provider,
                windowId: windowId,
                usedPercent: 20,
                fetchedAt: DateTime.utc(2026, 11, 8, 14),
              ),
            ],
      burnRatePerHour: 10,
      etaHours: 8,
    );
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class RecordingFactory {
  final FakeQuotaService service;
  int calls = 0;
  AppPaths? lastPaths;
  bool? lastVerbose;
  int? lastTtl;

  RecordingFactory(this.service);

  Future<QuotaService> call({
    required AppPaths paths,
    required bool verbose,
    int? ttlSeconds,
  }) async {
    calls++;
    lastPaths = paths;
    lastVerbose = verbose;
    lastTtl = ttlSeconds;
    return service;
  }
}

SnapshotEnvelope sampleEnvelope({List<QdeckErrorInfo> errors = const []}) {
  return SnapshotEnvelope(
    generatedAt: DateTime.utc(2026, 11, 8, 15),
    results: [
      ProviderSnapshot(
        provider: ProviderId.opencode,
        account: const AccountInfo(label: 'OpenCode Go', plan: 'Go'),
        windows: [
          QuotaWindow(
            id: 'rolling-5h',
            label: 'Rolling 5h',
            kind: WindowKind.rolling,
            usedPercent: 12,
            remainingPercent: 88,
            resetsAt: DateTime.utc(2026, 11, 8, 18),
            status: QuotaStatus.ok,
            source: SourceKind.api,
          ),
        ],
        source: 'opencode-usage-api',
        fetchedAt: DateTime.utc(2026, 11, 8, 15),
        confidence: Confidence.high,
      ),
    ],
    errors: errors,
  );
}

SnapshotEnvelope errorEnvelope(String code, {bool withSuccess = false}) {
  return SnapshotEnvelope(
    generatedAt: DateTime.utc(2026, 11, 8, 15),
    results: [
      if (withSuccess) ...sampleEnvelope().results,
      ProviderSnapshot(
        provider: ProviderId.codex,
        account: const AccountInfo(label: 'Codex'),
        windows: const [],
        source: 'error',
        fetchedAt: DateTime.utc(2026, 11, 8, 15),
        errors: [QdeckErrorInfo(code: code, message: 'falha')],
      ),
    ],
  );
}

void main() {
  late Directory temp;
  late FakeQuotaService service;
  late RecordingFactory factory;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_cli_test_');
    service = FakeQuotaService();
    factory = RecordingFactory(service);
    out = StringBuffer();
    err = StringBuffer();
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  QdeckCli cli({bool terminal = false, Map<String, String>? env}) {
    return QdeckCli(
      out: out,
      err: err,
      env: env ?? const {},
      stdoutHasTerminal: terminal,
      serviceFactory: factory.call,
    );
  }

  /// Roda o `watch` até [done] e encerra pelo sinal de stop (Ctrl+C).
  Future<int> runWatchStopped({
    required QdeckCli watcher,
    required StreamController<void> stop,
    required bool Function() done,
    List<String> args = const ['watch', '--interval', '5'],
  }) async {
    final future = watcher.run(args);
    while (!done()) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    stop.add(null);
    return future.timeout(const Duration(seconds: 10));
  }

  QdeckCli watchCli(
    StreamController<void> stop, {
    bool terminal = false,
    Map<String, String>? env,
  }) => QdeckCli(
    out: out,
    err: err,
    env: env ?? const {},
    stdoutHasTerminal: terminal,
    serviceFactory: factory.call,
    stopSignal: stop.stream,
  );

  test('version imprime a versão', () async {
    final code = await cli().run(['version']);
    expect(code, QdeckExitCode.ok);
    expect(out.toString(), contains('qdeck $cliVersion'));
    expect(err.toString(), isEmpty);
  });

  test('help global e help de comando', () async {
    expect(await cli().run(['--help']), QdeckExitCode.ok);
    expect(out.toString(), contains('show'));
    expect(out.toString(), contains('watch'));
    expect(out.toString(), contains('statusline'));

    out.clear();
    expect(await cli().run(['show', '--help']), QdeckExitCode.ok);
    expect(out.toString(), contains('--provider'));
    expect(out.toString(), contains('--no-cache'));
  });

  test(
    'statusline sai 0 mesmo com falha total/parcial; --strict mantém códigos',
    () async {
      service.envelope = errorEnvelope('AUTH_MISSING');
      expect(await cli().run(['statusline']), QdeckExitCode.ok);
      expect(out.toString(), contains('CX !'));

      expect(await cli().run(['statusline', '--strict']), QdeckExitCode.auth);

      service.envelope = errorEnvelope('NETWORK', withSuccess: true);
      expect(await cli().run(['statusline']), QdeckExitCode.ok);
      expect(
        await cli().run(['statusline', '--strict']),
        QdeckExitCode.partial,
      );
    },
  );

  test('statusline sai 0 quando o serviço lança, e --strict propaga', () async {
    service.throwOnSnapshotCall = 1;
    expect(await cli().run(['statusline']), QdeckExitCode.ok);
    expect(out.toString(), contains('qdeck !'));
    expect(service.disposed, isTrue);

    out.clear();
    expect(await cli().run(['statusline', '--strict']), QdeckExitCode.network);
  });

  test('statusline honra --provider, --no-cache e --ttl', () async {
    final code = await cli().run([
      'statusline',
      '--provider',
      'opencode,codex',
      '--no-cache',
      '--ttl',
      '30',
    ]);
    expect(code, QdeckExitCode.ok);
    expect(service.lastProviders, {ProviderId.opencode, ProviderId.codex});
    expect(service.lastNoCache, isTrue);
    expect(factory.lastTtl, 30);

    await cli().run(['statusline']);
    expect(service.lastNoCache, isFalse);
    expect(factory.lastTtl, isNull);

    err.clear();
    out.clear();
    // Uso inválido no statusline: imprime `!` e sai 0 sem --strict (a
    // promessa é nunca quebrar a linha do prompt); com --strict, 64.
    expect(await cli().run(['statusline', '--ttl', 'x']), QdeckExitCode.ok);
    expect(out.toString().trim(), '!');
    out.clear();
    expect(
      await cli().run(['statusline', '--provider', 'nope', '--strict']),
      QdeckExitCode.usage,
    );
    expect(out.toString().trim(), '!');
  });

  test('statusline imprime linha compacta', () async {
    final code = await cli().run(['statusline']);
    expect(code, isNot(QdeckExitCode.usage));
    expect(out.toString(), contains('OC'));
  });

  test('sem comando mostra a ajuda', () async {
    final code = await cli().run([]);
    expect(code, QdeckExitCode.ok);
    expect(out.toString(), contains('Uso: qdeck'));
  });

  test('comando desconhecido retorna 64', () async {
    final code = await cli().run(['nope']);
    expect(code, QdeckExitCode.usage);
    expect(err.toString(), contains('Comando desconhecido'));
  });

  test('provider inválido retorna 64 sem criar serviço', () async {
    final code = await cli().run(['show', '--provider', 'nope']);
    expect(code, QdeckExitCode.usage);
    expect(err.toString(), contains('Provedor inválido'));
    expect(factory.calls, 0);
  });

  test('ttl inválido retorna 64 sem criar serviço', () async {
    final code = await cli().run(['show', '--ttl', 'abc']);
    expect(code, QdeckExitCode.usage);
    expect(err.toString(), contains('--ttl'));
    expect(factory.calls, 0);
  });

  test('show --json imprime JSON e usa --data-dir', () async {
    final code = await cli().run(['show', '--json', '--data-dir', temp.path]);
    expect(code, QdeckExitCode.ok);

    final decoded = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect(decoded['results'], hasLength(1));
    expect(decoded['results'][0]['provider'], 'opencode');
    expect(factory.calls, 1);
    expect(factory.lastPaths!.dataDir.path, temp.path);
  });

  test('json é alias de show --json', () async {
    final code = await cli().run(['json']);
    expect(code, QdeckExitCode.ok);
    final decoded = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect(decoded['schemaVersion'], 1);
  });

  test('show humano usa tabela e respeita --no-color', () async {
    final code = await cli(terminal: true).run(['show', '--no-color']);
    expect(code, QdeckExitCode.ok);
    final text = out.toString();
    expect(text, contains('OpenCode Go'));
    expect(text, contains('Rolling 5h'));
    expect(text, contains('12%'));
    expect(text, isNot(contains('\x1b[')));
  });

  test('show colorido em TTY usa ANSI e NO_COLOR desabilita', () async {
    await cli(terminal: true).run(['show']);
    expect(out.toString(), contains('\x1b['));

    out.clear();
    await cli(terminal: true, env: const {'NO_COLOR': '1'}).run(['show']);
    expect(out.toString(), isNot(contains('\x1b[')));
  });

  test('NO_COLOR vazio é ignorado (no-color.org)', () async {
    await cli(terminal: true, env: const {'NO_COLOR': ''}).run(['show']);
    expect(out.toString(), contains('\x1b['));
  });

  test('history respeita NO_COLOR e --no-color', () async {
    const args = ['history', '--provider', 'opencode', '--window', 'w'];
    await cli(terminal: true).run(args);
    expect(out.toString(), contains('\x1b['));

    out.clear();
    await cli(terminal: true, env: const {'NO_COLOR': '1'}).run(args);
    expect(out.toString(), isNot(contains('\x1b[')));

    out.clear();
    expect(await cli(terminal: true).run([...args, '--no-color']), 0);
    expect(out.toString(), isNot(contains('\x1b[')));
  });

  test(
    'history sem amostras no período sai com noData e avisa em stderr',
    () async {
      service.emptyHistory = true;
      final code = await cli().run([
        'history',
        '--provider',
        'opencode',
        '--window',
        'inexistente',
      ]);
      expect(code, QdeckExitCode.noData);
      expect(err.toString(), contains('inexistente'));
      expect(out.toString(), contains('Sem amostras'));
    },
  );

  test('watch encerra em SIGINT/SIGTERM e descarta o serviço', () async {
    final stop = StreamController<void>();
    final watcher = QdeckCli(
      out: out,
      err: err,
      env: const {},
      stdoutHasTerminal: false,
      serviceFactory: factory.call,
      stopSignal: stop.stream,
    );
    final future = watcher.run(['watch', '--interval', '60']);
    while (service.snapshotCalls < 1) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    stop.add(null);
    expect(await future.timeout(const Duration(seconds: 5)), QdeckExitCode.ok);
    expect(service.disposed, isTrue);
    await stop.close();
  });

  test(
    'provider desabilitado avisa e sai noData; include-disabled força',
    () async {
      service.disabledProviders.add(ProviderId.codex);
      service.config = service.config.copyWith(
        providers: {...service.config.providers, 'codex': false},
      );

      // Só o desabilitado foi pedido: o envelope volta vazio (noData) — o
      // aviso no stderr diz o porquê e como forçar.
      expect(
        await cli().run(['show', '--provider', 'codex', '--no-color']),
        QdeckExitCode.noData,
      );
      expect(err.toString(), contains('desabilitado'));
      expect(err.toString(), contains('--include-disabled'));
      expect(service.lastIncludeDisabled, isFalse);

      err.clear();
      out.clear();
      expect(
        await cli().run([
          'show',
          '--provider',
          'codex',
          '--include-disabled',
          '--no-color',
        ]),
        QdeckExitCode.ok,
      );
      expect(service.lastIncludeDisabled, isTrue);
      expect(err.toString(), isNot(contains('desabilitado')));
    },
  );

  test('statusline com envelope vazio imprime ! (strict sai noData)', () async {
    service.envelope = SnapshotEnvelope(
      generatedAt: DateTime.utc(2026, 11, 8, 15),
      results: const [],
      errors: const [],
    );

    expect(await cli().run(['statusline']), QdeckExitCode.ok);
    expect(out.toString().trim(), '!');

    out.clear();
    expect(await cli().run(['statusline', '--strict']), QdeckExitCode.noData);
    expect(out.toString().trim(), '!');
  });

  test('statusline com opção inválida imprime ! e só strict sai 64', () async {
    expect(
      await cli().run(['statusline', '--provider', 'banana']),
      QdeckExitCode.ok,
    );
    expect(out.toString().trim(), '!');
    expect(err.toString(), contains('banana'));

    out.clear();
    expect(
      await cli().run(['statusline', '--provider', 'banana', '--strict']),
      QdeckExitCode.usage,
    );
    expect(out.toString().trim(), '!');
  });

  test('show com envelope vazio sai noData (humano e json)', () async {
    service.envelope = SnapshotEnvelope(
      generatedAt: DateTime.utc(2026, 11, 8, 15),
      results: const [],
      errors: const [],
    );

    expect(await cli().run(['show']), QdeckExitCode.noData);
    expect(out.toString(), contains('Nenhum provedor'));

    out.clear();
    expect(await cli().run(['show', '--json']), QdeckExitCode.noData);
    final decoded = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect(decoded['results'], isEmpty);
  });

  test('erro específico prevalece sobre provedor desabilitado', () async {
    service.disabledProviders.add(ProviderId.codex);
    service.config = service.config.copyWith(
      providers: {...service.config.providers, 'codex': false},
    );
    service.envelope = SnapshotEnvelope(
      generatedAt: DateTime.utc(2026, 11, 8, 15),
      results: [
        ProviderSnapshot(
          provider: ProviderId.opencode,
          account: const AccountInfo(label: 'OpenCode'),
          windows: const [],
          source: 'error',
          fetchedAt: DateTime.utc(2026, 11, 8, 15),
          errors: const [
            QdeckErrorInfo(code: 'AUTH_EXPIRED', message: 'expirou'),
          ],
        ),
      ],
      errors: const [],
    );

    final code = await cli().run([
      'show',
      '--provider',
      'codex,opencode',
      '--no-color',
    ]);
    expect(code, QdeckExitCode.auth);
    expect(err.toString(), contains('desabilitado'));
  });

  test('doctor sem nenhum check sai partial (json ok=false)', () async {
    service.config = service.config.copyWith(
      providers: const {
        'opencode': false,
        'antigravity': false,
        'codex': false,
        'claude': false,
      },
    );

    final code = await cli().run(['doctor', '--json']);
    expect(code, QdeckExitCode.partial);
    final decoded = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect(decoded['ok'], isFalse);
    expect(decoded['checks'], isEmpty);
  });

  test(
    'show sanitiza rótulos e mostra erros globais junto dos locais',
    () async {
      final envelope = SnapshotEnvelope(
        generatedAt: DateTime.utc(2026, 11, 8, 15),
        results: [
          ProviderSnapshot(
            provider: ProviderId.opencode,
            account: AccountInfo(label: 'user@example.com\n\x1b[2J'),
            windows: [
              QuotaWindow(
                id: 'w',
                label: '5h\nINJECTED',
                kind: WindowKind.rolling,
                usedPercent: 10,
                remainingPercent: 90,
                status: QuotaStatus.ok,
                source: SourceKind.api,
              ),
            ],
            source: 'test',
            fetchedAt: DateTime.utc(2026, 11, 8, 15),
            errors: [
              QdeckErrorInfo(
                code: 'NETWORK',
                message: 'falhou Bearer abcdefghijklmnop',
              ),
            ],
          ),
        ],
        errors: const [
          QdeckErrorInfo(code: 'GLOBAL_ONLY', message: 'falha global'),
        ],
      );

      final text = formatSnapshot(envelope);
      // Nenhuma quebra de linha injetada vira linha própria da tabela.
      expect(
        text.split('\n').any((line) => line.trim() == 'INJECTED'),
        isFalse,
      );
      expect(text, isNot(contains('\x1b[2J')));
      expect(text, isNot(contains('user@example.com')));
      expect(text, isNot(contains('abcdefghijklmnop')));
      // Erro global aparece mesmo havendo erro por resultado.
      expect(text, contains('GLOBAL_ONLY'));
      expect(text, contains('NETWORK'));
    },
  );

  test('history usa vírgula decimal como os percentuais', () async {
    await cli().run([
      'history',
      '--provider',
      'opencode',
      '--window',
      'rolling-5h',
    ]);
    expect(out.toString(), contains('10,0%/h'));
    expect(out.toString(), contains('8,0 h'));
  });

  test('watch em pipe não escreve sequência de limpeza ANSI', () async {
    final stop = StreamController<void>();
    addTearDown(stop.close);
    final code = await runWatchStopped(
      watcher: watchCli(stop),
      stop: stop,
      done: () =>
          service.snapshotCalls >= 1 && out.toString().contains('Atualiza'),
    );

    expect(code, QdeckExitCode.ok);
    expect(service.snapshotCalls, 1);
    expect(out.toString(), isNot(contains('\x1b[2J')));
    expect(out.toString(), contains('Atualiza a cada 5s'));
  });

  test('watch --no-clear não limpa a tela nem em terminal', () async {
    final stop = StreamController<void>();
    addTearDown(stop.close);
    final code = await runWatchStopped(
      watcher: watchCli(stop, terminal: true),
      stop: stop,
      done: () => out.toString().contains('Atualiza'),
      args: const ['watch', '--interval', '5', '--no-clear'],
    );

    expect(code, QdeckExitCode.ok);
    expect(out.toString(), isNot(contains('\x1b[2J')));
  });

  test('watch em terminal limpa a tela entre ciclos', () async {
    final stop = StreamController<void>();
    addTearDown(stop.close);
    await runWatchStopped(
      watcher: watchCli(stop, terminal: true),
      stop: stop,
      done: () => out.toString().contains('\x1b[2J'),
    );
    expect(out.toString(), contains('\x1b[2J'));
  });

  test('watch com NO_COLOR não limpa a tela nem em terminal', () async {
    final stop = StreamController<void>();
    addTearDown(stop.close);
    await runWatchStopped(
      watcher: watchCli(stop, terminal: true, env: const {'NO_COLOR': '1'}),
      stop: stop,
      done: () => out.toString().contains('Atualiza'),
    );
    expect(out.toString(), isNot(contains('\x1b[2J')));
    expect(out.toString(), isNot(contains('\x1b[')));
  });

  test('watch sobrevive a falha transitória e sai ok', () async {
    service.throwOnlyOnSnapshotCall = 2;
    final stop = StreamController<void>();
    addTearDown(stop.close);
    final code = await runWatchStopped(
      watcher: watchCli(stop),
      stop: stop,
      done: () =>
          service.snapshotCalls >= 3 &&
          err.toString().contains('Falha ao atualizar'),
    );

    expect(code, QdeckExitCode.ok);
    expect(err.toString(), contains('Falha ao atualizar'));
    expect(out.toString(), contains('Atualiza a cada 5s'));
  });

  test('watch só com falhas sai partial', () async {
    service.throwEverySnapshot = true;
    final stop = StreamController<void>();
    addTearDown(stop.close);
    final code = await runWatchStopped(
      watcher: watchCli(stop),
      stop: stop,
      done: () => err.toString().contains('Falha ao atualizar'),
    );

    expect(code, QdeckExitCode.partial);
  });

  test(
    'provider aceita vírgula e repetição; no-cache e ttl são repassados',
    () async {
      var code = await cli().run([
        'show',
        '--provider',
        'opencode,codex',
        '--no-cache',
        '--ttl',
        '0',
      ]);
      expect(code, QdeckExitCode.ok);
      expect(service.lastProviders, {ProviderId.opencode, ProviderId.codex});
      expect(service.lastNoCache, isTrue);
      expect(factory.lastTtl, 0);

      code = await cli().run([
        'show',
        '--provider',
        'opencode',
        '--provider',
        'claude',
      ]);
      expect(code, QdeckExitCode.ok);
      expect(service.lastProviders, {ProviderId.opencode, ProviderId.claude});
    },
  );

  test('opções globais funcionam antes e depois do comando', () async {
    await cli().run(['--data-dir', temp.path, '--verbose', 'show']);
    expect(factory.lastPaths!.dataDir.path, temp.path);
    expect(factory.lastVerbose, isTrue);

    factory.calls = 0;
    await cli().run(['show', '--data-dir', temp.path, '--verbose']);
    expect(factory.calls, 1);
    expect(factory.lastPaths!.dataDir.path, temp.path);
    expect(factory.lastVerbose, isTrue);
  });

  test('settings --json e humano', () async {
    var code = await cli().run(['settings', '--json']);
    expect(code, QdeckExitCode.ok);
    final decoded = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect(decoded['providers']['opencode'], isTrue);

    out.clear();
    code = await cli().run(['settings']);
    expect(code, QdeckExitCode.ok);
    expect(out.toString(), contains('Provedores:'));
    expect(out.toString(), contains('Atualização: 60s'));
  });

  test('doctor retorna 0 com checks ok e 6 com fail', () async {
    var code = await cli().run(['doctor']);
    expect(code, QdeckExitCode.ok);
    expect(out.toString(), contains('Banco do OpenCode'));

    service.doctorChecks = const [
      DoctorCheck(
        provider: ProviderId.codex,
        id: 'auth',
        label: 'Credencial',
        status: DoctorStatus.fail,
        message: 'Ausente',
      ),
    ];
    out.clear();
    code = await cli().run(['doctor']);
    expect(code, QdeckExitCode.doctorFailed);
    expect(QdeckExitCode.doctorFailed, isNot(QdeckExitCode.partial));
  });

  test('doctor --json serializa checks e respeita desabilitados', () async {
    service.config = service.config.copyWith(
      providers: {...service.config.providers, 'codex': false},
    );
    service.doctorChecks = [
      const DoctorCheck(
        provider: ProviderId.opencode,
        id: 'db',
        label: 'Banco',
        status: DoctorStatus.ok,
        message: 'ok',
      ),
      const DoctorCheck(
        provider: ProviderId.codex,
        id: 'auth',
        label: 'auth.json',
        status: DoctorStatus.fail,
        message: 'quebrado',
      ),
    ];

    final code = await cli().run(['doctor', '--json']);
    expect(code, QdeckExitCode.ok);
    final decoded = jsonDecode(out.toString()) as Map<String, dynamic>;
    final checks = decoded['checks'] as List<dynamic>;
    expect(checks, hasLength(1));
    expect((checks.single as Map)['provider'], 'opencode');
    expect(decoded['ok'], isTrue);
  });

  test('doctor aceita --no-color e --data-dir', () async {
    service.doctorChecks = const [
      DoctorCheck(
        provider: ProviderId.opencode,
        id: 'db',
        label: 'Banco',
        status: DoctorStatus.ok,
        message: 'ok',
      ),
    ];
    final code = await cli(terminal: true)
        .run(['doctor', '--no-color', '--data-dir', temp.path]);
    expect(code, QdeckExitCode.ok);
    expect(out.toString(), isNot(contains('\x1b[')));
  });

  test('history valida opções e imprime resumo', () async {
    var code = await cli().run(['history', '--provider', 'opencode']);
    expect(code, QdeckExitCode.usage);
    expect(err.toString(), contains('--window'));

    err.clear();
    code = await cli().run([
      'history',
      '--provider',
      'opencode',
      '--window',
      'rolling',
      '--hours',
      '6',
    ]);
    expect(code, QdeckExitCode.ok);
    expect(out.toString(), contains('Histórico'));
    expect(out.toString(), contains('Burn rate'));
    expect(service.lastHistoryProvider, ProviderId.opencode);
    expect(service.lastHistoryWindow, 'rolling');
    expect(service.lastHistoryDuration, const Duration(hours: 6));
  });

  test('exit codes mapeiam auth, rede, rate limit e parcial', () {
    expect(exitCodeForEnvelope(errorEnvelope('AUTH_MISSING')), 2);
    expect(exitCodeForEnvelope(errorEnvelope('AUTH_EXPIRED')), 2);
    expect(exitCodeForEnvelope(errorEnvelope('NETWORK')), 3);
    expect(exitCodeForEnvelope(errorEnvelope('RATE_LIMITED')), 4);
    expect(exitCodeForEnvelope(errorEnvelope('UNKNOWN')), 5);
    expect(exitCodeForEnvelope(errorEnvelope('NETWORK', withSuccess: true)), 5);
    expect(exitCodeForEnvelope(sampleEnvelope()), 0);
  });

  test('formatação redige segredos e nunca mostra ANSI com no-color', () {
    final envelope = sampleEnvelope(
      errors: const [
        QdeckErrorInfo(
          code: 'AUTH_MISSING',
          message: 'token=super-secreto-nao-pode-vazar',
        ),
      ],
    );
    final text = formatSnapshot(envelope, color: false);
    expect(text, contains('AUTH_MISSING'));
    expect(text, isNot(contains('super-secreto-nao-pode-vazar')));
    expect(text, contains('<redacted>'));
    expect(text, isNot(contains('\x1b[')));
  });

  test('formatação colorida aplica ANSI', () {
    final text = formatSnapshot(sampleEnvelope(), color: true);
    expect(text, contains('\x1b['));
    expect(text, contains('Rolling 5h'));
  });

  QuotaWindow win(
    String id,
    WindowKind kind,
    double used, {
    QuotaStatus status = QuotaStatus.ok,
    DateTime? resetsAt,
    SourceKind source = SourceKind.api,
    String? group,
  }) => QuotaWindow(
    id: id,
    label: id,
    kind: kind,
    group: group,
    usedPercent: used,
    remainingPercent: 100 - used,
    resetsAt: resetsAt,
    status: status,
    source: source,
  );

  ProviderSnapshot snap(
    ProviderId provider,
    List<QuotaWindow> windows, {
    bool stale = false,
  }) => ProviderSnapshot(
    provider: provider,
    account: AccountInfo(label: provider.displayName),
    windows: windows,
    source: 'test',
    fetchedAt: DateTime.utc(2026, 11, 8, 15),
    stale: stale,
  );

  test(
    'show: ordem da GUI, oculta fora, status/fonte/reset em pt (Ponto 19)',
    () {
      final envelope = SnapshotEnvelope(
        generatedAt: DateTime.utc(2026, 11, 8, 15),
        results: [
          // Ordem crua invertida de propósito: claude antes de opencode,
          // weekly antes de rolling dentro do opencode.
          snap(ProviderId.claude, [
            win('weekly', WindowKind.weekly, 10),
            win('rolling-5h', WindowKind.rolling, 5),
          ]),
          snap(ProviderId.opencode, [
            win('weekly', WindowKind.weekly, 85, status: QuotaStatus.warning),
            win('rolling-5h', WindowKind.rolling, 10),
          ]),
        ],
        errors: const [],
      );
      final config = AppConfig.defaults().copyWith(
        providerOrder: ['opencode', 'claude'],
        windowVisibility: {'claude|weekly': WindowVisibility.hidden},
      );

      final text = formatSnapshot(envelope, config: config);
      expect(text.indexOf('OpenCode'), lessThan(text.indexOf('Claude')));
      // A weekly do Claude (oculta) não aparece: só a do OpenCode.
      expect('weekly'.allMatches(text).length, 1);
      // Ordem de leitura: rolling (5h) antes de weekly (7d).
      expect(text.indexOf('rolling-5h'), lessThan(text.indexOf('weekly')));
      expect(text, contains('atenção'));
      expect(text, isNot(contains('warning')));
      expect(text, contains('não informada'));
      expect(text, contains('Fontes: API = API do provedor'));
    },
  );

  test('statusline: janela curta, stale e oculta fora (Ponto 19)', () {
    final envelope = SnapshotEnvelope(
      generatedAt: DateTime.utc(2026, 11, 8, 15),
      results: [
        snap(ProviderId.opencode, [
          win('weekly', WindowKind.weekly, 42, status: QuotaStatus.warning),
        ], stale: true),
        snap(ProviderId.claude, [
          win('weekly', WindowKind.weekly, 99, status: QuotaStatus.limited),
          win('rolling-5h', WindowKind.rolling, 10),
        ]),
      ],
      errors: const [],
    );
    final config = AppConfig.defaults().copyWith(
      windowVisibility: {'claude|weekly': WindowVisibility.hidden},
    );

    final line = formatStatusline(envelope, config: config);
    expect(line, contains('OC 42%·7d~'));
    expect(line, contains('CL 10%·5h'));
    expect(line, isNot(contains('99')));
  });

  test('show agrupa janelas por grupo como o card (Ponto 19)', () {
    final envelope = SnapshotEnvelope(
      generatedAt: DateTime.utc(2026, 11, 8, 15),
      results: [
        snap(ProviderId.antigravity, [
          // Ordem crua do servidor: grupos seguidos, weekly antes de 5h.
          win('gemini-weekly', WindowKind.weekly, 30, group: 'Gemini Models'),
          win('gemini-5h', WindowKind.rolling, 13, group: 'Gemini Models'),
          win('claude-weekly', WindowKind.weekly, 27, group: 'Claude Models'),
          win('claude-5h', WindowKind.rolling, 0, group: 'Claude Models'),
        ]),
      ],
      errors: const [],
    );
    final text = formatSnapshot(envelope);
    final gem5 = text.indexOf('gemini-5h');
    final gem7 = text.indexOf('gemini-weekly');
    final cl5 = text.indexOf('claude-5h');
    final cl7 = text.indexOf('claude-weekly');
    expect(gem5, lessThan(gem7));
    expect(gem7, lessThan(cl5));
    expect(cl5, lessThan(cl7));
  });

  test('doctor rotula status em pt (Ponto 19)', () {
    final text = formatDoctor([
      DoctorCheck(
        provider: ProviderId.opencode,
        id: 'db',
        label: 'Banco',
        status: DoctorStatus.warn,
        message: 'atenção',
      ),
      DoctorCheck(
        provider: ProviderId.opencode,
        id: 'cred',
        label: 'Credencial',
        status: DoctorStatus.fail,
        message: 'falhou',
      ),
    ]);
    expect(text, contains('aviso'));
    expect(text, contains('falha'));
    expect(text, isNot(contains('warn')));
    expect(text, isNot(contains('fail')));
  });
}
