import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:ffi/ffi.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_core/src/discovery.dart';
import 'package:quota_deck_core/src/safe_storage.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';
import 'support/sample.dart';

/// Primeira etapa trava; a segunda (fallback) responde.
class _SlowFirstStepAdapter implements ProviderAdapter {
  Duration? budgetTotal;

  @override
  ProviderId get id => ProviderId.opencode;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) async =>
      const DetectionResult(provider: ProviderId.opencode, detected: true);

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async {
    budgetTotal = ctx.budget.total;
    try {
      await Completer<void>().future.timeout(
        ctx.stepTimeout(const Duration(seconds: 20)),
      );
    } on TimeoutException {
      // fallback
    }
    return sampleSnapshot(used: 60);
  }

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async => const [];
}

class _HangingDetectAdapter implements ProviderAdapter {
  int reads = 0;

  @override
  ProviderId get id => ProviderId.opencode;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) =>
      Completer<DetectionResult>().future;

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async {
    reads++;
    return sampleSnapshot(used: 5);
  }

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async => const [];
}

final class _TestDataBlob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _CryptProtectDataNative = Int32 Function(
  Pointer<_TestDataBlob>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Uint32,
  Pointer<_TestDataBlob>,
);
typedef _CryptProtectDataDart = int Function(
  Pointer<_TestDataBlob>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  int,
  Pointer<_TestDataBlob>,
);
typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void>);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void>);

/// Protege bytes com o DPAPI do próprio Windows (só para o teste de
/// round-trip do safeStorage).
Uint8List _dpapiProtectForTest(Uint8List data) {
  final crypt32 = DynamicLibrary.open('crypt32.dll');
  final protect = crypt32
      .lookupFunction<_CryptProtectDataNative, _CryptProtectDataDart>(
        'CryptProtectData',
      );
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final localFree = kernel32.lookupFunction<_LocalFreeNative, _LocalFreeDart>(
    'LocalFree',
  );
  final getLastError = kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');

  final input = malloc.allocate<Uint8>(data.length);
  input.asTypedList(data.length).setAll(0, data);
  final blobIn = malloc<_TestDataBlob>();
  final blobOut = malloc<_TestDataBlob>();
  blobIn.ref
    ..cbData = data.length
    ..pbData = input;
  blobOut.ref
    ..cbData = 0
    ..pbData = nullptr;
  try {
    final ok = protect(blobIn, nullptr, nullptr, nullptr, nullptr, 0, blobOut);
    if (ok == 0 || blobOut.ref.pbData == nullptr) {
      throw StateError(
        'CryptProtectData falhou (ok=$ok cbData=${blobOut.ref.cbData} '
        'pbData=${blobOut.ref.pbData.address} GetLastError=${getLastError()})',
      );
    }
    return Uint8List.fromList(
      blobOut.ref.pbData.asTypedList(blobOut.ref.cbData),
    );
  } finally {
    if (blobOut.ref.pbData != nullptr) {
      localFree(blobOut.ref.pbData.cast<Void>());
    }
    malloc
      ..free(blobIn)
      ..free(blobOut)
      ..free(input);
  }
}

class _FixedAdapter implements ProviderAdapter {
  _FixedAdapter(this.used);

  final double used;

  @override
  ProviderId get id => ProviderId.opencode;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) async =>
      const DetectionResult(provider: ProviderId.opencode, detected: true);

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async =>
      sampleSnapshot(used: used);

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async => const [];
}

void main() {
  late Directory temp;
  var clock = DateTime.utc(2026, 11, 8, 12);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_infra_');
    clock = DateTime.utc(2026, 11, 8, 12);
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  DefaultQuotaService service(
    ProviderAdapter adapter, {
    HistoryStore? history,
    HistoryStore Function()? openHistory,
    Duration budget = const Duration(seconds: 20),
    Duration detectTimeout = const Duration(seconds: 8),
    ConfigStore? configStore,
  }) => DefaultQuotaService(
    paths: AppPaths(temp),
    cache: SnapshotCache(),
    configStore: configStore ?? ConfigStore(File('${temp.path}/config.json')),
    historyStore: history,
    httpClient: MockClient((_) async => http.Response('{}', 200)),
    processRunner: FakeProcessRunner(),
    env: const {},
    now: () => clock,
    log: (_) {},
    adapters: [adapter],
    openHistory: openHistory,
    providerBudget: budget,
    detectTimeout: detectTimeout,
  );

  group('orçamento de tempo', () {
    test('step = min(teto, restante), com piso', () async {
      final budget = ReadBudget(const Duration(seconds: 2));
      expect(
        budget.step(const Duration(seconds: 1)),
        const Duration(seconds: 1),
      );
      expect(
        budget.step(const Duration(seconds: 30)),
        lessThanOrEqualTo(const Duration(seconds: 2)),
      );
      final spent = ReadBudget(Duration.zero);
      expect(spent.step(const Duration(seconds: 5)), ReadBudget.minimumStep);
      expect(spent.exhausted, isTrue);
    });

    test(
      'step seguinte não ganha piso: restante vale cru, inclusive zero',
      () async {
        final budget = ReadBudget(const Duration(milliseconds: 50));
        // Primeiro step: piso de 250 ms mesmo com só ~50 ms restantes.
        expect(budget.step(const Duration(seconds: 5)), ReadBudget.minimumStep);
        // Segundo step: sem piso — devolve o restante real (~50 ms).
        expect(
          budget.step(const Duration(seconds: 5)),
          lessThan(ReadBudget.minimumStep),
        );

        final spent = ReadBudget(Duration.zero);
        spent.step(const Duration(seconds: 5));
        expect(spent.step(const Duration(seconds: 5)), Duration.zero);
      },
    );

    test(
      'CancellationToken: callbacks rodam uma vez; tardio roda na hora',
      () async {
        final token = CancellationToken();
        var calls = 0;
        token.onCancel(() => calls++);
        token.throwIfCancelled();
        expect(calls, 0);

        token.cancel();
        token.cancel();
        expect(calls, 1);
        expect(token.isCancelled, isTrue);
        expect(token.throwIfCancelled, throwsA(isA<TimeoutException>()));

        var late = 0;
        token.onCancel(() => late++);
        expect(late, 1);
      },
    );

    test('fallback roda dentro do orçamento do serviço', () async {
      final adapter = _SlowFirstStepAdapter();
      final svc = service(adapter, budget: const Duration(milliseconds: 400));
      addTearDown(svc.dispose);
      final result = await svc.refresh();
      expect(adapter.budgetTotal, const Duration(milliseconds: 400));
      expect(result.results.single.errors, isEmpty);
      expect(result.results.single.windows.single.usedPercent, 60);
    });

    test('detect travado não bloqueia nem vira "não instalado"', () async {
      final adapter = _HangingDetectAdapter();
      final svc = service(
        adapter,
        detectTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(svc.dispose);
      final detections = await svc.detect();
      expect(detections.single.detected, isFalse);
      final result = await svc.snapshot();
      expect(adapter.reads, 1);
      expect(result.results.single.errors, isEmpty);
    });
  });

  test('status recalculado com os limites da configuração', () async {
    final store = ConfigStore(File('${temp.path}/config.json'));
    await store.save(
      AppConfig.defaults().copyWith(
        warningThreshold: 50,
        criticalThreshold: 70,
      ),
    );
    final svc = service(_FixedAdapter(60), configStore: store);
    addTearDown(svc.dispose);
    final result = await svc.snapshot();
    expect(result.results.single.windows.single.status, QuotaStatus.warning);

    await svc.updateConfig(
      AppConfig.defaults().copyWith(
        warningThreshold: 80,
        criticalThreshold: 95,
      ),
    );
    final cached = await svc.snapshot();
    expect(cached.results.single.windows.single.status, QuotaStatus.ok);
  });

  group('histórico no serviço', () {
    test('poda periódica enquanto o serviço roda', () async {
      final history = HistoryStore.inMemory();
      history.appendSnapshot(
        sampleSnapshot(
          used: 1,
          fetchedAt: DateTime.now().toUtc().subtract(const Duration(days: 40)),
        ),
      );
      final svc = service(_FixedAdapter(10), history: history);
      addTearDown(svc.dispose);

      await svc.snapshot();
      int oldRows() =>
          history.db
                  .select(
                    'SELECT COUNT(*) AS n FROM snapshots WHERE used_percent = 1',
                  )
                  .first['n']
              as int;
      expect(oldRows(), 1, reason: 'poda recente; só repete após 24 h');

      clock = clock.add(const Duration(hours: 25));
      await svc.refresh();
      expect(oldRows(), 0);
    });

    test('historyEnabled desliga e religa em tempo de execução', () async {
      var opened = 0;
      final svc = service(
        _FixedAdapter(10),
        history: HistoryStore.inMemory(),
        openHistory: () {
          opened++;
          return HistoryStore.inMemory();
        },
      );
      addTearDown(svc.dispose);

      await svc.updateConfig(
        AppConfig.defaults().copyWith(historyEnabled: false),
      );
      expect(svc.historyStore, isNull);
      await svc.snapshot();
      expect(svc.historyStore, isNull);

      await svc.updateConfig(
        AppConfig.defaults().copyWith(historyEnabled: true),
      );
      expect(svc.historyStore, isNotNull);
      expect(opened, 1);
    });
  });

  group('HistoryStore', () {
    test('ETA não passa do reset da janela', () {
      final store = HistoryStore.inMemory();
      addTearDown(store.close);
      final now = DateTime.now().toUtc();
      for (final (used, minutes) in [(10.0, 60), (11.0, 30), (12.0, 0)]) {
        store.appendSnapshot(
          sampleSnapshot(
            used: used,
            fetchedAt: now.subtract(Duration(minutes: minutes)),
          ),
          minInterval: Duration.zero,
          minDelta: 0,
        );
      }
      // ~2%/h → ~44 h para acabar; reset em 3 h: ETA some.
      final capped = store.summary(
        ProviderId.opencode,
        'rolling',
        resetsAt: now.add(const Duration(hours: 3)),
        now: now,
      );
      expect(capped.burnRatePerHour, closeTo(2, 0.2));
      expect(capped.etaHours, isNull);
      // Ponto 13: a UI distingue "reset antes do limite" de "sem projeção".
      expect(capped.resetsBeforeLimit, isTrue);

      final open = store.summary(ProviderId.opencode, 'rolling');
      expect(open.etaHours, closeTo(44, 5));
      expect(open.resetsBeforeLimit, isFalse);
    });

    test('fetched_at com formato fixo ordena cronologicamente', () {
      final store = HistoryStore.inMemory();
      addTearDown(store.close);
      final base = DateTime.now().toUtc().subtract(const Duration(minutes: 1));
      final exact = DateTime.utc(
        base.year,
        base.month,
        base.day,
        base.hour,
        base.minute,
        base.second,
      );
      store.appendSnapshot(
        sampleSnapshot(used: 1, fetchedAt: exact),
        minInterval: Duration.zero,
        minDelta: 0,
      );
      store.appendSnapshot(
        sampleSnapshot(
          used: 2,
          fetchedAt: exact.add(const Duration(milliseconds: 500)),
        ),
        minInterval: Duration.zero,
        minDelta: 0,
      );
      final samples = store.samples(ProviderId.opencode, 'rolling');
      expect(samples.map((s) => s.usedPercent), [1, 2]);
      expect(HistoryStore.timestamp(exact), endsWith('.000Z'));
    });

    test('migração normaliza fetched_at antigos', () {
      final file = File('${temp.path}/history.db');
      final legacy = sqlite3.open(file.path);
      legacy.execute('''
        CREATE TABLE snapshots (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          provider TEXT NOT NULL,
          window_id TEXT NOT NULL,
          used_percent REAL NOT NULL,
          fetched_at TEXT NOT NULL,
          stale INTEGER NOT NULL DEFAULT 0
        );
      ''');
      legacy.execute(
        "INSERT INTO snapshots(provider, window_id, used_percent, fetched_at) "
        "VALUES ('opencode','rolling',5,'2026-11-08T12:00:00Z')",
      );
      legacy.close();

      final store = HistoryStore.open(file);
      addTearDown(store.close);
      final row = store.db.select('SELECT fetched_at FROM snapshots').first;
      expect(row['fetched_at'], '2026-11-08T12:00:00.000Z');
    });

    test('burn rate preciso com epoch real e passo pequeno', () {
      final t0 = DateTime.utc(2026, 11, 8, 12);
      final samples = [
        for (var i = 0; i < 4; i++)
          HistorySample(
            provider: ProviderId.opencode,
            windowId: 'rolling',
            usedPercent: 10 + i * 0.05,
            fetchedAt: t0.add(Duration(minutes: 3 * i)),
          ),
      ];
      expect(HistoryStore.burnRatePerHour(samples), closeTo(1.0, 0.01));
    });
  });

  group('persistência', () {
    test('cache e config não deixam .tmp fixo para trás', () async {
      final cacheFile = File('${temp.path}/cache.json');
      final cache = SnapshotCache(file: cacheFile)..put(sampleSnapshot());
      await cache.save();
      final store = ConfigStore(File('${temp.path}/config.json'));
      await store.save(AppConfig.defaults());
      await store.save(AppConfig.defaults().copyWith(theme: 'light'));
      final leftovers = temp
          .listSync()
          .where((entry) => entry.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('temporários são únicos por chamada', () {
      final target = File('${temp.path}/x.json');
      expect(uniqueTempFile(target).path, isNot(uniqueTempFile(target).path));
      expect(uniqueTempFile(target).path, contains('.$pid.'));
    });

    test('config.json ausente cai no .bak', () async {
      final file = File('${temp.path}/config.json');
      await ConfigStore(file)
          .save(AppConfig.defaults().copyWith(theme: 'light'));
      await ConfigStore(file)
          .save(AppConfig.defaults().copyWith(theme: 'light'));
      expect(await File('${file.path}.bak').exists(), isTrue);
      await file.delete();
      final loaded = await ConfigStore(file).load();
      expect(loaded.theme, 'light');
    });
  });

  test('Retry-After em HTTP-date', () {
    final future = DateTime.now().toUtc().add(const Duration(minutes: 10));
    final seconds = retryAfterSecondsFromHeaders({
      'Retry-After': HttpDate.format(future),
    });
    expect(seconds, inInclusiveRange(590, 600));
    expect(retryAfterSecondsFromHeaders({'retry-after': '30'}), 30);
    expect(retryAfterSecondsFromHeaders({'retry-after': 'lixo'}), isNull);
  });

  group('maskPath', () {
    test('Windows: ignora maiúsculas', () {
      expect(
        AppPaths.maskPath(
          r'c:\users\ana\.codex\auth.json',
          env: {'USERPROFILE': r'C:\Users\Ana'},
          windows: true,
        ),
        r'~\.codex\auth.json',
      );
    });

    test('exige fronteira de diretório', () {
      expect(
        AppPaths.maskPath(
          '/home/anabela/x',
          env: {'HOME': '/home/ana'},
          windows: false,
        ),
        '/home/anabela/x',
      );
      expect(
        AppPaths.maskPath(
          '/home/ana/x',
          env: {'HOME': '/home/ana'},
          windows: false,
        ),
        '~/x',
      );
      expect(
        AppPaths.maskPath(
          '/home/ana',
          env: {'HOME': '/home/ana/'},
          windows: false,
        ),
        '~',
      );
    });
  });

  group('descoberta', () {
    test('parse de tasklist e ps', () {
      final win = SystemDiscovery.parseTasklistCsv(
        '"Codex.exe","100","Console","1","1 K"\r\n'
        '"language_server_windows_x64.exe","200","Console","1","1 K"\r\n',
      );
      expect(win.map((p) => (p.pid, p.name)), [
        (100, 'codex'),
        (200, 'language_server_windows_x64'),
      ]);
      final mac = SystemDiscovery.parsePs(
        '  300 /Applications/Claude.app/Contents/MacOS/Claude\n'
        '  301 claude\n',
      );
      expect(mac.first.path, '/Applications/Claude.app/Contents/MacOS/Claude');
      expect(mac.first.name, 'claude');
      expect(mac.last.path, isNull);
    });

    test('where no Windows prefere executável ao script sem extensão', () {
      expect(
        SystemDiscovery.pickExecutable([
          r'C:\npm\codex',
          r'C:\npm\codex.cmd',
        ], windows: true),
        r'C:\npm\codex.cmd',
      );
      expect(
        SystemDiscovery.pickExecutable(['/usr/bin/codex'], windows: false),
        '/usr/bin/codex',
      );
    });

    test('caminho de app vs. CLI', () {
      expect(
        SystemDiscovery.looksLikeDesktopPath(
          '/Applications/Codex.app/Contents/MacOS/Codex',
          macOS: true,
        ),
        isTrue,
      );
      expect(
        SystemDiscovery.looksLikeDesktopPath(
          '/opt/homebrew/bin/codex',
          macOS: true,
        ),
        isFalse,
      );
      expect(
        SystemDiscovery.looksLikeDesktopPath(
          r'C:\Users\me\AppData\Roaming\npm\node_modules\@openai\codex\codex.exe',
          macOS: false,
        ),
        isFalse,
      );
      expect(
        SystemDiscovery.looksLikeDesktopPath(
          r'C:\Users\me\AppData\Local\Claude-Data\claude-code\1.0\x\claude.exe',
          macOS: false,
        ),
        isFalse,
      );
      expect(
        SystemDiscovery.looksLikeDesktopPath(
          r'C:\Users\me\AppData\Local\AnthropicClaude\app-1.0\claude.exe',
          macOS: false,
        ),
        isTrue,
      );
    });

    test('processos filhos do próprio QuotaDeck são ignorados', () async {
      final runner = ScriptedProcessRunner(
        (exe, args) => switch (exe) {
          'tasklist' => const ProcessResultData(
            exitCode: 0,
            stdout: '"codex.exe","777","Console","1","1 K"\r\n',
            stderr: '',
          ),
          'ps' => const ProcessResultData(
            exitCode: 0,
            stdout: '777 codex\n',
            stderr: '',
          ),
          _ => null,
        },
      );
      ownChildPids.add(777);
      addTearDown(() => ownChildPids.remove(777));
      final discovery = SystemDiscovery(runner);
      expect(await discovery.isRunning(['codex']), isFalse);
      ownChildPids.remove(777);
      discovery.invalidate();
      expect(await discovery.isRunning(['codex']), isTrue);
    });

    test(
      'listagem que falha expira em failureTtl, não nos 5 min cheios',
      () async {
        var clock = DateTime.utc(2026, 11, 8, 12);
        var fail = true;
        final runner = ScriptedProcessRunner((exe, args) {
          if (exe != 'tasklist' && exe != 'ps') return null;
          if (fail) {
            return const ProcessResultData(
              exitCode: 1,
              stdout: '',
              stderr: 'boom',
            );
          }
          return ProcessResultData(
            exitCode: 0,
            stdout: Platform.isWindows
                ? '"codex.exe","1234","Console","1","1 K"\r\n'
                : ' 1234 codex\n',
            stderr: '',
          );
        });
        final discovery = SystemDiscovery(runner, now: () => clock);

        expect(await discovery.processTable(), isNull);
        final callsAfterFail = runner.calls.length;

        // Binário "instalado" logo depois: dentro do failureTtl continua o
        // null em cache, sem nova sondagem.
        fail = false;
        expect(await discovery.processTable(), isNull);
        expect(runner.calls.length, callsAfterFail);

        clock = clock.add(
          SystemDiscovery.failureTtl + const Duration(seconds: 1),
        );
        final table = await discovery.processTable();
        expect(table, isNotNull);
        expect(table!.single.name, 'codex');
        expect(runner.calls.length, greaterThan(callsAfterFail));
      },
    );

    test('which sem resultado expira em whichMissTtl', () async {
      var clock = DateTime.utc(2026, 11, 8, 12);
      var found = false;
      final path = Platform.isWindows
          ? r'C:\tools\codex.cmd'
          : '/usr/local/bin/codex';
      final runner = ScriptedProcessRunner((exe, args) {
        if (exe != 'where' && exe != 'which') return null;
        return found
            ? ProcessResultData(exitCode: 0, stdout: '$path\n', stderr: '')
            : const ProcessResultData(exitCode: 1, stdout: '', stderr: '');
      });
      final discovery = SystemDiscovery(runner, now: () => clock);

      expect(await discovery.which('codex'), isNull);
      found = true;
      // Cache negativo ainda vale: sem nova sondagem, continua null.
      expect(await discovery.which('codex'), isNull);

      clock = clock.add(
        SystemDiscovery.whichMissTtl + const Duration(seconds: 1),
      );
      expect(await discovery.which('codex'), contains('codex'));
    });
  });

  group('httpStatusException', () {
    QdeckException? call(
      int status, {
      Map<String, String> headers = const {},
    }) => httpStatusException(
      statusCode: status,
      provider: ProviderId.claude,
      authExpiredMessage: 'auth',
      rateLimitMessage: 'rl',
      networkMessage: (s) => 'net $s',
      headers: headers,
    );

    test('200 é null', () => expect(call(200), isNull));

    test('401 vira authExpired com a mensagem do provedor', () {
      final e = call(401)!;
      expect(e.code, QdeckErrorCode.authExpired);
      expect(e.message, 'auth');
      expect(e.provider, ProviderId.claude);
    });

    test('429 vira rateLimited com Retry-After dos headers', () {
      final e = call(429, headers: {'retry-after': '120'})!;
      expect(e.code, QdeckErrorCode.rateLimited);
      expect(e.details?['retryAfterSeconds'], 120);
    });

    test('500 vira network com a mensagem do provedor', () {
      final e = call(500)!;
      expect(e.code, QdeckErrorCode.network);
      expect(e.message, 'net 500');
    });
  });

  group('safeStorage (Windows DPAPI)', () {
    test('round-trip: chave protegida por DPAPI decifra o blob v10', () async {
      final key = List<int>.generate(32, (i) => (i * 7) % 256);
      final protectedKey = _dpapiProtectForTest(Uint8List.fromList(key));
      final localState = File('${temp.path}/Local State');
      await localState.writeAsString(
        jsonEncode({
          'os_crypt': {
            'encrypted_key': base64Encode([
              0x44,
              0x50,
              0x41,
              0x50,
              0x49, // "DPAPI"
              ...protectedKey,
            ]),
          },
        }),
      );
      final nonce = List<int>.generate(12, (i) => i + 1);
      final box = await AesGcm.with256bits().encrypt(
        utf8.encode('token-de-teste'),
        secretKey: SecretKey(key),
        nonce: nonce,
      );
      final blob = Uint8List.fromList([
        0x76,
        0x31,
        0x30, // "v10"
        ...nonce,
        ...box.cipherText,
        ...box.mac.bytes,
      ]);

      final clear = await decryptElectronSafeStorage(
        base64Encode(blob),
        localStatePath: localState.path,
      );
      expect(utf8.decode(clear!), 'token-de-teste');
    }, skip: Platform.isWindows ? false : 'DPAPI só existe no Windows');

    test(
      'blob inválido ou Local State ausente devolvem null sem lançar',
      () async {
        expect(
          await decryptElectronSafeStorage(
            base64Encode([1, 2, 3]),
            localStatePath: '${temp.path}/nao-existe',
          ),
          isNull,
        );
        expect(
          await decryptElectronSafeStorage(
            base64Encode([0x76, 0x31, 0x30, ...List.filled(40, 7)]),
            localStatePath: '${temp.path}/nao-existe',
          ),
          isNull,
        );
      },
      skip: Platform.isWindows ? false : 'DPAPI só existe no Windows',
    );
  });

  test('safeStorage no Linux retorna null (sem suporte)', () async {
    final clear = await decryptElectronSafeStorage(
      base64Encode([0x76, 0x31, 0x30, ...List.filled(32, 1)]),
      localStatePath: '${temp.path}/Local State',
    );
    expect(clear, isNull);
  }, skip: Platform.isLinux ? false : 'só Linux pelo caminho sem suporte');

  group('safeStorage (macOS) via ProcessRunner', () {
    setUp(resetMacSafeStorageCacheForTesting);
    tearDown(resetMacSafeStorageCacheForTesting);

    test('usa o runner com timeout e guarda a chave em cache', () async {
      final runner = ScriptedProcessRunner(
        (exe, args) => exe == 'security'
            ? const ProcessResultData(
                exitCode: 0,
                stdout: 'peanuts\n',
                stderr: '',
              )
            : null,
      );
      // Cifra como o Electron: PBKDF2-SHA1(saltysalt, 1003) + AES-128-CBC.
      final key =
          await Pbkdf2(
            macAlgorithm: Hmac.sha1(),
            iterations: 1003,
            bits: 128,
          ).deriveKey(
            secretKey: SecretKey(utf8.encode('peanuts')),
            nonce: utf8.encode('saltysalt'),
          );
      final box = await AesCbc.with128bits(macAlgorithm: MacAlgorithm.empty)
          .encrypt(
            utf8.encode('{"ok":true}'),
            secretKey: key,
            nonce: List<int>.filled(16, 0x20),
          );
      final raw = Uint8List.fromList([0x76, 0x31, 0x30, ...box.cipherText]);

      final clear = await decryptMacSafeStorageBlob(raw, runner);
      expect(utf8.decode(clear!), '{"ok":true}');
      await decryptMacSafeStorageBlob(raw, runner);

      expect(runner.calls, hasLength(1), reason: 'chave em cache');
      expect(runner.timeouts.single, macKeychainTimeout);
      expect(
        runner.timeouts.single,
        lessThanOrEqualTo(const Duration(seconds: 5)),
      );
    });

    test('falha também fica em cache (sem prompt a cada polling)', () async {
      final runner = ScriptedProcessRunner(
        (exe, args) =>
            const ProcessResultData(exitCode: 51, stdout: '', stderr: 'denied'),
      );
      final raw = Uint8List.fromList([0x76, 0x31, 0x30, ...List.filled(32, 1)]);
      expect(await decryptMacSafeStorageBlob(raw, runner), isNull);
      expect(await decryptMacSafeStorageBlob(raw, runner), isNull);
      expect(runner.calls, hasLength(2), reason: 'dois serviços, uma vez só');
    });
  });

  test('DartProcessRunner.run não trava se um neto segura stdout', () async {
    final script = File('${temp.path}/spawn.dart');
    final sleeper = Platform.isWindows
        ? "Process.start('ping', ['-n', '9', '127.0.0.1'], mode: ProcessStartMode.inheritStdio)"
        : "Process.start('sleep', ['8'], mode: ProcessStartMode.inheritStdio)";
    await script.writeAsString('''
import 'dart:io';
Future<void> main() async {
  await $sleeper;
  stdout.writeln('pai saiu');
  exit(0);
}
''');
    final watch = Stopwatch()..start();
    final result = await const DartProcessRunner().run(
      Platform.resolvedExecutable,
      [script.path],
      timeout: const Duration(seconds: 30),
    );
    watch.stop();
    expect(result.exitCode, 0);
    expect(watch.elapsed, lessThan(const Duration(seconds: 7)));
  }, timeout: const Timeout(Duration(seconds: 60)));
}
