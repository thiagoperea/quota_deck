import 'dart:io';
import 'dart:math' as math;

import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:sqlite3/sqlite3.dart';

class HistoryStore {
  final Database db;

  /// Espera máxima por lock. As chamadas são síncronas (no isolate da UI no
  /// app), então é curta: perder uma amostra é melhor que congelar a tela.
  static const busyTimeoutMs = 1000;

  HistoryStore._(this.db) {
    _init();
  }

  factory HistoryStore.open(File file) {
    file.parent.createSync(recursive: true);
    final db = sqlite3.open(file.path);
    final store = HistoryStore._(db);
    _restrictPermissions(file);
    return store;
  }

  factory HistoryStore.inMemory() {
    final db = sqlite3.openInMemory();
    return HistoryStore._(db);
  }

  /// 0600 no banco e nos arquivos do WAL (`-wal`/`-shm`), que só existem
  /// depois do `journal_mode = WAL`.
  static void _restrictPermissions(File file) {
    if (Platform.isWindows) return;
    final targets = [
      file.path,
      for (final suffix in const ['-wal', '-shm'])
        if (File('${file.path}$suffix').existsSync()) '${file.path}$suffix',
    ];
    try {
      Process.runSync('chmod', ['600', ...targets]);
    } catch (_) {}
  }

  /// Formato fixo (sempre com milissegundos) para que a ordenação textual de
  /// `fetched_at` seja cronológica: `...:00Z` > `...:00.123Z` em texto.
  static String timestamp(DateTime value) {
    final utc = value.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final ms = utc.millisecond.toString().padLeft(3, '0');
    return '${utc.year.toString().padLeft(4, '0')}-${two(utc.month)}-'
        '${two(utc.day)}T${two(utc.hour)}:${two(utc.minute)}:'
        '${two(utc.second)}.${ms}Z';
  }

  void _init() {
    // busy_timeout antes do WAL: trocar o journal_mode precisa de lock e,
    // sem timeout, falha na hora se outro processo (CLI/app) estiver usando.
    db.execute('PRAGMA busy_timeout = $busyTimeoutMs;');
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS snapshots (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        provider TEXT NOT NULL,
        window_id TEXT NOT NULL,
        used_percent REAL NOT NULL,
        fetched_at TEXT NOT NULL,
        stale INTEGER NOT NULL DEFAULT 0
      );
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_snapshots_provider_time
      ON snapshots(provider, fetched_at);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_snapshots_window_time
      ON snapshots(provider, window_id, fetched_at);
    ''');
    _migrate();
  }

  void _migrate() {
    final version = db.select('PRAGMA user_version;').first.values.first;
    if (version is int && version >= 1) return;
    // v1: normaliza `fetched_at` antigos ("...:00Z" / microssegundos) para o
    // formato fixo com milissegundos.
    try {
      db.execute('''
        UPDATE snapshots
        SET fetched_at = strftime('%Y-%m-%dT%H:%M:%fZ', fetched_at)
        WHERE fetched_at NOT GLOB
          '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z'
          AND strftime('%Y-%m-%dT%H:%M:%fZ', fetched_at) IS NOT NULL;
      ''');
      db.execute('PRAGMA user_version = 1;');
    } catch (_) {
      // Sem migração (banco travado): as leituras continuam funcionando.
    }
  }

  void appendSnapshot(
    ProviderSnapshot snapshot, {
    Duration minInterval = const Duration(minutes: 5),
    double minDelta = 1.0,
  }) {
    if (snapshot.stale) return;
    // IMMEDIATE pega o lock de escrita já no BEGIN: com BEGIN (deferred), o
    // SELECT seguido de INSERT podia falhar com SQLITE_BUSY sem esperar.
    db.execute('BEGIN IMMEDIATE;');
    try {
      for (final window in snapshot.windows) {
        final last = db.select(
          '''
          SELECT used_percent, fetched_at FROM snapshots
          WHERE provider = ? AND window_id = ?
          ORDER BY fetched_at DESC LIMIT 1
          ''',
          [snapshot.provider.wireName, window.id],
        );
        if (last.isNotEmpty) {
          final lastUsed = (last.first['used_percent'] as num).toDouble();
          final lastAt = DateTime.tryParse(last.first['fetched_at'].toString());
          if (lastAt != null) {
            final age = snapshot.fetchedAt.difference(lastAt).abs();
            if (age < minInterval &&
                (window.usedPercent - lastUsed).abs() < minDelta) {
              continue;
            }
          }
        }
        db.execute(
          '''
          INSERT INTO snapshots(provider, window_id, used_percent, fetched_at, stale)
          VALUES (?, ?, ?, ?, ?)
          ''',
          [
            snapshot.provider.wireName,
            window.id,
            window.usedPercent,
            timestamp(snapshot.fetchedAt),
            snapshot.stale ? 1 : 0,
          ],
        );
      }
      db.execute('COMMIT;');
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  List<HistorySample> samples(
    ProviderId provider,
    String windowId, {
    Duration window = const Duration(hours: 24),
  }) {
    final since = DateTime.now().toUtc().subtract(window);
    final rows = db.select(
      '''
      SELECT provider, window_id, used_percent, fetched_at, stale
      FROM snapshots
      WHERE provider = ? AND window_id = ? AND fetched_at >= ?
      ORDER BY fetched_at ASC
      ''',
      [provider.wireName, windowId, timestamp(since)],
    );
    return rows
        .map(
          (row) => HistorySample(
            provider: provider,
            windowId: row['window_id'].toString(),
            usedPercent: (row['used_percent'] as num).toDouble(),
            fetchedAt: DateTime.parse(row['fetched_at'].toString()).toUtc(),
            stale: (row['stale'] as int) == 1,
          ),
        )
        .toList(growable: false);
  }

  /// [resetsAt]: quando a janela zera. ETA além do reset não é "vai acabar":
  /// a quota renova antes, então o ETA é omitido.
  HistorySummary summary(
    ProviderId provider,
    String windowId, {
    Duration window = const Duration(hours: 6),
    DateTime? resetsAt,
    DateTime? now,
  }) {
    final samples = this.samples(provider, windowId, window: window);
    final burn = burnRatePerHour(samples);
    final lastUsed = samples.isEmpty ? 0.0 : samples.last.usedPercent;
    var eta = burn <= 0.01 ? null : (100.0 - lastUsed) / burn;
    if (eta != null && (!eta.isFinite || eta < 0)) eta = null;
    var resetsBeforeLimit = false;
    if (eta != null && resetsAt != null) {
      final clock = (now ?? DateTime.now()).toUtc();
      final hoursToReset =
          resetsAt.toUtc().difference(clock).inSeconds / 3600.0;
      if (hoursToReset >= 0 && eta > hoursToReset) {
        // Não é "sem projeção": é o reset chegando antes — a UI diz isso
        // em texto em vez de omitir o ETA em silêncio (Ponto 13).
        eta = null;
        resetsBeforeLimit = true;
      }
    }
    return HistorySummary(
      provider: provider,
      windowId: windowId,
      samples: samples,
      burnRatePerHour: burn,
      etaHours: eta,
      resetsBeforeLimit: resetsBeforeLimit,
    );
  }

  void prune({int retentionDays = 30}) {
    final cutoff = DateTime.now().toUtc().subtract(
      Duration(days: retentionDays),
    );
    db.execute('DELETE FROM snapshots WHERE fetched_at < ?', [
      timestamp(cutoff),
    ]);
  }

  void close() {
    db.close();
  }

  /// Descarta amostras anteriores ao último reset (queda de uso): somar as duas
  /// janelas fazia o ETA sumir ou subestimar o consumo.
  static List<HistorySample> currentWindow(List<HistorySample> samples) {
    for (var index = samples.length - 1; index > 0; index--) {
      final previous = samples[index - 1].usedPercent;
      final current = samples[index].usedPercent;
      if (current + 1 < previous) {
        return samples.sublist(index);
      }
    }
    return samples;
  }

  static double burnRatePerHour(List<HistorySample> samples) {
    final windowed = currentWindow(samples);
    if (windowed.length < 3) return 0;
    final fresh = windowed.where((s) => !s.stale).toList(growable: false);
    if (fresh.length < 3) return 0;
    // x centrado na primeira amostra: epoch em horas (~4.9e5) ao quadrado
    // perdia precisão no `n*sxx - sx*sx` e zerava a inclinação.
    final origin = fresh.first.fetchedAt.millisecondsSinceEpoch;
    final pts = fresh
        .map(
          (s) => (
            x: (s.fetchedAt.millisecondsSinceEpoch - origin) / 3600000.0,
            y: s.usedPercent,
          ),
        )
        .toList(growable: false);

    final n = pts.length.toDouble();
    final sx = pts.fold<double>(0, (a, p) => a + p.x);
    final sy = pts.fold<double>(0, (a, p) => a + p.y);
    final sxx = pts.fold<double>(0, (a, p) => a + p.x * p.x);
    final sxy = pts.fold<double>(0, (a, p) => a + p.x * p.y);
    final denom = n * sxx - sx * sx;
    if (denom.abs() < 1e-12) return 0;
    final slope = (n * sxy - sx * sy) / denom;
    if (slope.isNaN || slope.isInfinite) return 0;
    return math.max(0.0, slope).toDouble();
  }
}
