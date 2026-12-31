import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:quota_deck_models/quota_deck_models.dart';

final Random _tmpRandom = Random();

/// Arquivo temporário exclusivo deste processo (`<alvo>.<pid>.<aleatório>.tmp`)
/// para escrita atômica por rename.
File uniqueTempFile(File target) => File(
  '${target.path}.$pid.${_tmpRandom.nextInt(1 << 32).toRadixString(36)}.tmp',
);

/// `chmod` best-effort fora do Windows (arquivos com tokens/config locais).
/// O histórico usa a variante síncrona porque abre o banco na inicialização.
Future<void> chmodFile(FileSystemEntity entity, {String mode = '600'}) async {
  if (Platform.isWindows) return;
  try {
    await Process.run('chmod', [mode, entity.path]);
  } catch (_) {}
}

/// Lock exclusivo entre processos sobre `<alvo>.lock`, para serializar a
/// sequência tmp→delete→rename de duas instâncias (app + CLI) salvando o
/// mesmo arquivo ao mesmo tempo. Best-effort com prazo: lock órfão (processo
/// que caiu no meio) é roubado depois de [stealAfter]; quem espera além de
/// [waitTimeout] recebe [TimeoutException] em vez de sobrescrever às cegas.
class ExclusiveFileLock {
  ExclusiveFileLock._(this._file, this._token);

  final File _file;
  final String _token;

  /// Remove o lock somente se ele ainda é o nosso (outro processo pode tê-lo
  /// roubado depois do prazo — nesse caso não apagamos o lock dele).
  Future<void> release() async {
    try {
      if (await _file.exists() &&
          (await _file.readAsString()).trim() == _token) {
        await _file.delete();
      }
    } catch (_) {}
  }
}

Future<ExclusiveFileLock> acquireExclusiveLock(
  File target, {
  Duration stealAfter = const Duration(seconds: 10),
  Duration waitTimeout = const Duration(seconds: 10),
}) async {
  await target.parent.create(recursive: true);
  final lockFile = File('${target.path}.lock');
  final token =
      '$pid.${DateTime.now().microsecondsSinceEpoch}'
      '.${_tmpRandom.nextInt(1 << 32).toRadixString(36)}';
  final deadline = DateTime.now().add(waitTimeout);
  while (true) {
    try {
      await lockFile.create(exclusive: true);
      await lockFile.writeAsString(token, flush: true);
      return ExclusiveFileLock._(lockFile, token);
    } on FileSystemException {
      // Já existe: roubável se ficou velho demais (dono morreu no meio).
      try {
        final stat = await lockFile.stat();
        if (DateTime.now().difference(stat.modified) > stealAfter) {
          await lockFile.delete();
        }
      } catch (_) {
        // Sumiu ou não dá para apagar: cai no prazo abaixo.
      }
      // Toda falha respeita o prazo: se o `create` falha de forma persistente
      // (permissão, antivírus), pular a checagem gira para sempre.
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException(
          'Tempo esgotado esperando o lock de ${target.path}.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }
}

class CacheEntry {
  final ProviderSnapshot snapshot;
  final DateTime cachedAt;

  const CacheEntry({required this.snapshot, required this.cachedAt});
}

/// Cache em disco com uma entrada por (provider, superfície, fonte).
///
/// Preserva `stale`/`fetchedAt` do snapshot original: dado de histórico não
/// pode ser promovido a "fresco" só por ter passado pelo cache.
class SnapshotCache {
  final File? file;
  final Duration ttl;
  final Map<String, CacheEntry> _entries = {};
  final Map<String, DateTime> _backoff = {};
  bool _dirty = false;

  SnapshotCache({this.file, this.ttl = const Duration(seconds: 60)});

  File get _backup => File('${file!.path}.bak');

  static String keyOf(ProviderSnapshot snapshot) =>
      '${snapshot.provider.wireName}|'
      '${snapshot.surface?.wireName ?? ''}|'
      '${snapshot.sourceId ?? ''}';

  Future<void> load() async {
    final f = file;
    if (f == null) return;
    for (final candidate in [f, _backup]) {
      if (!await candidate.exists()) continue;
      if (_loadFile(candidate)) return;
    }
  }

  bool _loadFile(File f) {
    final parsed = _parseFile(f);
    if (parsed == null) return false;
    _entries
      ..clear()
      ..addAll(parsed.entries);
    _backoff
      ..clear()
      ..addAll(parsed.backoff);
    _dirty = false;
    return true;
  }

  /// Lê um arquivo de cache sem tocar no estado (usado no merge do save).
  ({Map<String, CacheEntry> entries, Map<String, DateTime> backoff})?
  _parseFile(File f) {
    try {
      final raw = jsonDecode(f.readAsStringSync());
      if (raw is! Map<String, dynamic>) return null;
      final entries = raw['entries'];
      if (entries is! Map) return null;
      final parsedEntries = <String, CacheEntry>{};
      for (final entry in entries.entries) {
        final item = entry.value;
        if (item is! Map) continue;
        final snapshot = item['snapshot'];
        final cachedAt = parseDate(item['cachedAt']);
        if (snapshot is! Map<String, dynamic> || cachedAt == null) continue;
        final decoded = ProviderSnapshot.fromJson(snapshot);
        // Compatibilidade com cache antigo, chaveado só por provider.
        final key = entry.key.toString().contains('|')
            ? entry.key.toString()
            : keyOf(decoded);
        parsedEntries[key] = CacheEntry(snapshot: decoded, cachedAt: cachedAt);
      }
      final parsedBackoff = <String, DateTime>{};
      final backoff = raw['backoff'];
      if (backoff is Map) {
        for (final entry in backoff.entries) {
          final until = parseDate(entry.value);
          if (until != null) {
            parsedBackoff[entry.key.toString()] = _capBackoff(until);
          }
        }
      }
      return (entries: parsedEntries, backoff: parsedBackoff);
    } catch (_) {
      return null;
    }
  }

  /// Funde o que está no disco no estado em memória: por chave vale o
  /// `cachedAt` mais novo; no backoff, o prazo mais distante. É o que impede
  /// app e CLI (cada um com sua cópia) de apagarem as entradas um do outro.
  void _mergeFromDisk(File f) {
    final parsed = _parseFile(f);
    if (parsed == null) return;
    final touchedProviders = <ProviderId>{};
    for (final entry in parsed.entries.entries) {
      final current = _entries[entry.key];
      if (current == null || entry.value.cachedAt.isAfter(current.cachedAt)) {
        _entries[entry.key] = entry.value;
        touchedProviders.add(entry.value.snapshot.provider);
      }
    }
    for (final entry in parsed.backoff.entries) {
      final current = _backoff[entry.key];
      if (current == null || entry.value.isAfter(current)) {
        _backoff[entry.key] = entry.value;
      }
    }
    for (final provider in touchedProviders) {
      _trim(provider);
    }
  }

  CacheEntry? _pick(
    ProviderId id, {
    ProviderSurface? surface,
    String? sourceId,
  }) {
    if (surface != null && sourceId != null) {
      final exact = _entries['${id.wireName}|${surface.wireName}|$sourceId'];
      if (exact != null) return exact;
    }
    if (surface != null) {
      final bySurface = _entries['${id.wireName}|${surface.wireName}|'];
      if (bySurface != null) return bySurface;
    }
    CacheEntry? newest;
    for (final entry in _entries.entries) {
      if (!entry.key.startsWith('${id.wireName}|')) continue;
      if (newest == null || entry.value.cachedAt.isAfter(newest.cachedAt)) {
        newest = entry.value;
      }
    }
    return newest;
  }

  ProviderSnapshot? get(
    ProviderId id, {
    Duration? maxAge,
    ProviderSurface? surface,
    String? sourceId,
  }) {
    final entry = _pick(id, surface: surface, sourceId: sourceId);
    if (entry == null) return null;
    final age = DateTime.now().toUtc().difference(entry.cachedAt);
    if (age > (maxAge ?? ttl)) return null;
    return entry.snapshot;
  }

  ProviderSnapshot? getStale(
    ProviderId id, {
    Duration maxAge = const Duration(hours: 24),
    ProviderSurface? surface,
    String? sourceId,
  }) {
    final entry = _pick(id, surface: surface, sourceId: sourceId);
    if (entry == null) return null;
    final age = DateTime.now().toUtc().difference(entry.cachedAt);
    if (age > maxAge) return null;
    return entry.snapshot.stale
        ? entry.snapshot
        : entry.snapshot.copyWith(stale: true);
  }

  void put(ProviderSnapshot snapshot) {
    _entries[keyOf(snapshot)] = CacheEntry(
      snapshot: snapshot,
      cachedAt: DateTime.now().toUtc(),
    );
    _trim(snapshot.provider);
    _dirty = true;
  }

  /// Bloqueio ativo de um provedor (ex.: HTTP 429), ou `null` se expirou.
  DateTime? backoffUntil(ProviderId id, {DateTime? now}) {
    final until = _backoff[id.wireName];
    if (until == null) return null;
    final clock = (now ?? DateTime.now()).toUtc();
    if (!clock.isBefore(until)) return null;
    return until;
  }

  /// Teto de backoff também aqui (barreira): nem valor vindo de arquivo
  /// antigo pode silenciar um provedor por mais que isto.
  static const maxBackoff = Duration(hours: 1);

  DateTime _capBackoff(DateTime until) {
    final ceiling = DateTime.now().toUtc().add(maxBackoff);
    return until.toUtc().isAfter(ceiling) ? ceiling : until.toUtc();
  }

  void setBackoff(ProviderId id, DateTime until) {
    _backoff[id.wireName] = _capBackoff(until);
    _dirty = true;
  }

  void clearBackoff(ProviderId id) {
    if (_backoff.remove(id.wireName) != null) _dirty = true;
  }

  /// Mantém no máximo 4 entradas por provedor (2 superfícies × fontes comuns).
  void _trim(ProviderId id) {
    final keys =
        _entries.entries
            .where((entry) => entry.key.startsWith('${id.wireName}|'))
            .toList(growable: false)
          ..sort((a, b) => b.value.cachedAt.compareTo(a.value.cachedAt));
    for (final stale in keys.skip(4)) {
      _entries.remove(stale.key);
    }
  }

  Future<bool> _isReadable(File target) async {
    try {
      jsonDecode(await target.readAsString());
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> save() async {
    final f = file;
    if (f == null || !_dirty) return;
    File? tmp;
    ExclusiveFileLock? lock;
    try {
      lock = await acquireExclusiveLock(f);
      // Outra instância pode ter gravado desde o nosso load/último save:
      // funde o disco antes de montar o payload (sob o lock, sem corrida).
      if (await f.exists()) _mergeFromDisk(f);
      final payload = {
        'schemaVersion': 2,
        'entries': {
          for (final entry in _entries.entries)
            entry.key: {
              'cachedAt': formatDate(entry.value.cachedAt),
              'snapshot': entry.value.snapshot.toJson(),
            },
        },
        'backoff': {
          for (final entry in _backoff.entries)
            entry.key: formatDate(entry.value),
        },
      };
      // Nome único: app e CLI (ou duas instâncias) salvando ao mesmo tempo
      // não podem gravar/renomear o mesmo `.tmp`.
      tmp = uniqueTempFile(f);
      await tmp.writeAsString(jsonEncode(payload), flush: true);
      await chmodFile(tmp);
      if (await f.exists()) {
        try {
          // Igual ao config: não sobrescrever um .bak bom com cache corrompido.
          if (await _isReadable(f)) {
            if (await _backup.exists()) await _backup.delete();
            await f.copy(_backup.path);
          }
        } catch (_) {}
        await f.delete();
      }
      await tmp.rename(f.path);
      _dirty = false;
    } catch (_) {
      try {
        if (tmp != null && tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
      // Cache é descartável: falha não deve derrubar o painel. Com o lock
      // estourado o _dirty continua ligado e o próximo save tenta de novo.
    } finally {
      await lock?.release();
    }
  }

  Future<void> clear() async {
    _entries.clear();
    _backoff.clear();
    _dirty = true;
    final f = file;
    if (f != null && await f.exists()) {
      try {
        await f.delete();
      } catch (_) {}
    }
    if (f != null && await _backup.exists()) {
      try {
        await _backup.delete();
      } catch (_) {}
    }
  }
}
