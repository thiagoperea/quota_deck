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
    try {
      final raw = jsonDecode(f.readAsStringSync());
      if (raw is! Map<String, dynamic>) return false;
      final entries = raw['entries'];
      if (entries is! Map) return false;
      _entries.clear();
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
        _entries[key] = CacheEntry(snapshot: decoded, cachedAt: cachedAt);
      }
      _backoff.clear();
      final backoff = raw['backoff'];
      if (backoff is Map) {
        for (final entry in backoff.entries) {
          final until = parseDate(entry.value);
          if (until != null) _backoff[entry.key.toString()] = until;
        }
      }
      _dirty = false;
      return true;
    } catch (_) {
      return false;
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

  void setBackoff(ProviderId id, DateTime until) {
    _backoff[id.wireName] = until.toUtc();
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
    try {
      await f.parent.create(recursive: true);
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
      if (!Platform.isWindows) {
        try {
          await Process.run('chmod', ['600', tmp.path]);
        } catch (_) {}
      }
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
      // Cache é descartável: falha não deve derrubar o painel.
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
