import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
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

      final open = store.summary(ProviderId.opencode, 'rolling');
      expect(open.etaHours, closeTo(44, 5));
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
  });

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
