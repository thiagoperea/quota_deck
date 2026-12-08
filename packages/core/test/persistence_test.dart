import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';
import 'support/sample.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_persist_');
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  test('config: grava, cria backup e recupera de arquivo corrompido', () async {
    final file = File('${temp.path}/config.json');
    final store = ConfigStore(file);
    final config = AppConfig.defaults().copyWith(theme: 'light');
    await store.save(config);
    expect(await file.exists(), isTrue);

    await store.save(config.copyWith(refreshSeconds: 120));
    expect(await File('${file.path}.bak').exists(), isTrue);

    await file.writeAsString('{ isso nao e json');
    final reloaded = await ConfigStore(file).load();
    expect(reloaded.theme, 'light');
  });

  test('config: arquivo corrompido não destrói o backup bom', () async {
    final file = File('${temp.path}/config.json');
    final store = ConfigStore(file);
    await store.save(AppConfig.defaults().copyWith(theme: 'light'));
    await store.save(AppConfig.defaults().copyWith(theme: 'dark'));

    final backup = File('${file.path}.bak');
    final goodBackup = await backup.readAsString();
    expect(goodBackup, contains('"light"'));

    // Principal corrompido (queda de energia) e recuperação pelo backup.
    await file.writeAsString('{"schemaVersion": 1, "providers":');
    final recovered = await ConfigStore(file).load();
    expect(recovered.theme, 'light');

    // Próximo save não pode sobrescrever o backup bom com o lixo.
    await ConfigStore(file).save(recovered.copyWith(refreshSeconds: 30));
    expect(await backup.readAsString(), goodBackup);
  });

  test('cache: arquivo corrompido não destrói o backup bom', () async {
    final file = File('${temp.path}/cache.json');
    final cache = SnapshotCache(file: file);
    cache.put(sampleSnapshot(used: 10));
    await cache.save();
    cache.put(sampleSnapshot(used: 20));
    await cache.save();

    final backup = File('${file.path}.bak');
    final goodBackup = await backup.readAsString();
    await file.writeAsString('{ corrompido');

    final reloaded = SnapshotCache(file: file);
    await reloaded.load();
    expect(
      reloaded.get(ProviderId.opencode, maxAge: Duration(days: 1)),
      isNotNull,
    );

    reloaded.put(sampleSnapshot(used: 30));
    await reloaded.save();
    expect(await backup.readAsString(), goodBackup);
  });

  test('config: falha de escrita propaga e não altera memória', () async {
    final path = '${temp.path}/config.json';
    await Directory(path).create();
    final store = ConfigStore(File(path));
    expect(() => store.save(AppConfig.defaults()), throwsA(anything));
    expect(store.current.theme, AppConfig.defaults().theme);
  });

  test(
    'cache: preserva stale e indexa por provider/superfície/fonte',
    () async {
      final file = File('${temp.path}/cache.json');
      final cache = SnapshotCache(file: file);
      final desktop = sampleSnapshot(provider: ProviderId.claude, stale: true)
          .copyWith(
            surface: ProviderSurface.desktop,
            sourceId: 'claude-desktop-history',
          );
      final cli = sampleSnapshot(
        provider: ProviderId.claude,
      ).copyWith(surface: ProviderSurface.cli, sourceId: 'claude-oauth-usage');
      cache.put(desktop);
      cache.put(cli);

      expect(
        cache
            .get(
              ProviderId.claude,
              surface: ProviderSurface.desktop,
              sourceId: 'claude-desktop-history',
            )
            ?.stale,
        isTrue,
        reason: 'stale não pode ser apagado pelo cache',
      );
      await cache.save();
      cache.put(cli);
      await cache.save();
      expect(await File('${file.path}.bak').exists(), isTrue);

      final reloaded = SnapshotCache(file: file);
      await reloaded.load();
      expect(
        reloaded
            .get(
              ProviderId.claude,
              surface: ProviderSurface.desktop,
              sourceId: 'claude-desktop-history',
            )
            ?.surface,
        ProviderSurface.desktop,
      );
      expect(reloaded.getStale(ProviderId.claude)?.stale, isTrue);
    },
  );

  test('cache: carrega formato antigo keyado só por provider', () async {
    final file = File('${temp.path}/cache.json');
    await file.writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'entries': {
          'opencode': {
            'cachedAt': formatDate(DateTime.utc(2026, 11, 9, 12)),
            'snapshot': sampleSnapshot(fetchedAt: DateTime.utc(2026, 11, 9, 11))
                .toJson(),
          },
        },
      }),
    );
    final cache = SnapshotCache(file: file);
    await cache.load();
    expect(
      cache.get(ProviderId.opencode, maxAge: const Duration(days: 3650)),
      isNotNull,
    );
  });

  test('cache: backoff de 429 persiste e expira com o relógio', () async {
    final file = File('${temp.path}/cache.json');
    final cache = SnapshotCache(file: file);
    final until = DateTime.utc(2026, 11, 8, 12, 5);
    cache.setBackoff(ProviderId.codex, until);
    await cache.save();

    final reloaded = SnapshotCache(file: file);
    await reloaded.load();
    expect(
      reloaded.backoffUntil(
        ProviderId.codex,
        now: DateTime.utc(2026, 11, 8, 12, 1),
      ),
      until,
    );
    expect(
      reloaded.backoffUntil(
        ProviderId.codex,
        now: DateTime.utc(2026, 11, 8, 12, 6),
      ),
      isNull,
    );
  });

  test('config: load enxerga mudança de outra instância sem force', () async {
    final file = File('${temp.path}/config.json');
    final a = ConfigStore(file);
    final b = ConfigStore(file);
    await a.save(AppConfig.defaults().copyWith(theme: 'light'));
    expect((await b.load()).theme, 'light');

    await a.save(a.current.copyWith(theme: 'dark', refreshSeconds: 90));
    final reloaded = await b.load();
    expect(reloaded.theme, 'dark');
    expect(reloaded.refreshSeconds, 90);
  });

  test('config: saves concorrentes são serializados, sem sobras', () async {
    final file = File('${temp.path}/config.json');
    final a = ConfigStore(file);
    final b = ConfigStore(file);
    await Future.wait([
      a.save(AppConfig.defaults().copyWith(theme: 'light')),
      b.save(AppConfig.defaults().copyWith(theme: 'dark')),
    ]);
    final reloaded = await ConfigStore(file).load();
    expect(['light', 'dark'], contains(reloaded.theme));
    final leftovers = temp
        .listSync()
        .where((e) => e.path.endsWith('.lock') || e.path.endsWith('.tmp'))
        .toList();
    expect(leftovers, isEmpty);
  });

  test('cache: duas instâncias mesclam entradas e backoffs no save', () async {
    final file = File('${temp.path}/cache.json');
    final a = SnapshotCache(file: file);
    final b = SnapshotCache(file: file);
    a.put(sampleSnapshot(used: 10));
    await a.save();
    await b.load();

    b.put(sampleSnapshot(provider: ProviderId.codex, used: 33));
    b.setBackoff(
      ProviderId.codex,
      DateTime.now().toUtc().add(const Duration(minutes: 30)),
    );
    await b.save();

    // `a` nunca releu: sem o merge, este save apagaria o codex e o backoff.
    a.put(sampleSnapshot(used: 11));
    a.setBackoff(
      ProviderId.opencode,
      DateTime.now().toUtc().add(const Duration(minutes: 20)),
    );
    await a.save();

    final reloaded = SnapshotCache(file: file);
    await reloaded.load();
    expect(
      reloaded
          .get(ProviderId.opencode, maxAge: const Duration(days: 1))
          ?.windows
          .first
          .usedPercent,
      11,
    );
    expect(
      reloaded
          .get(ProviderId.codex, maxAge: const Duration(days: 1))
          ?.windows
          .first
          .usedPercent,
      33,
    );
    expect(reloaded.backoffUntil(ProviderId.codex), isNotNull);
    expect(reloaded.backoffUntil(ProviderId.opencode), isNotNull);
    expect(await File('${file.path}.lock').exists(), isFalse);
  });

  test('lock: órfão velho é roubado; lock vivo estoura o prazo', () async {
    final target = File('${temp.path}/cache.json');
    final lockFile = File('${target.path}.lock');
    await lockFile.writeAsString('orfa');
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final stolen = await acquireExclusiveLock(
      target,
      stealAfter: const Duration(milliseconds: 1),
      waitTimeout: const Duration(seconds: 5),
    );
    await stolen.release();
    expect(await lockFile.exists(), isFalse);

    final held = await acquireExclusiveLock(target);
    await expectLater(
      acquireExclusiveLock(
        target,
        waitTimeout: const Duration(milliseconds: 150),
      ),
      throwsA(isA<TimeoutException>()),
    );
    await held.release();
    expect(await lockFile.exists(), isFalse);
  });

  test('doctor expõe checagem de escrita do data dir', () async {
    final paths = AppPaths(temp);
    final service = DefaultQuotaService(
      paths: paths,
      cache: SnapshotCache(),
      configStore: ConfigStore(paths.configFile),
      historyStore: null,
      httpClient: MockClient((_) async => http.Response('{}', 500)),
      processRunner: FakeProcessRunner(),
      env: const {},
      now: () => DateTime.utc(2026, 11, 9, 12),
      log: (_) {},
      adapters: const [],
    );
    addTearDown(service.dispose);
    final checks = await service.doctor();
    final dataDir = checks.firstWhere((c) => c.id == 'data-dir');
    expect(dataDir.status, DoctorStatus.ok);
    expect(dataDir.message, contains('gravável'));
  });
}
