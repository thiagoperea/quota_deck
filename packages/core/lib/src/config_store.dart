import 'dart:convert';
import 'dart:io';

import 'package:quota_deck_models/quota_deck_models.dart';

import 'cache.dart' show acquireExclusiveLock, chmodFile, uniqueTempFile;

class ConfigStore {
  final File file;
  AppConfig? _config;

  /// Conteúdo exato do arquivo na última leitura/escrita nossa. Se o disco
  /// divergir (outro processo salvou, edição à mão), o próximo [load] relê —
  /// a cópia em memória não vira verdade eterna.
  String? _loadedRaw;

  ConfigStore(this.file);

  AppConfig get current => _config ?? AppConfig.defaults();

  File get _backup => File('${file.path}.bak');

  Future<AppConfig> load({bool force = false}) async {
    if (_config != null && !force) {
      await _reloadIfChangedExternally();
      return _config!;
    }
    if (!await file.exists()) {
      // Principal ausente (ex.: queda entre o delete e o rename do save):
      // o .bak ainda tem a última configuração boa.
      _config = await _loadBackup() ?? AppConfig.defaults();
      _loadedRaw = null;
      return _config!;
    }
    try {
      final raw = await file.readAsString();
      _config = _decode(raw);
      _loadedRaw = raw;
    } catch (_) {
      // Arquivo principal corrompido: tenta o backup antes de cair no default.
      _config = await _loadBackup() ?? AppConfig.defaults();
      _loadedRaw = null;
    }
    return _config!;
  }

  /// Relê o arquivo se outro processo o alterou desde o nosso load/save.
  /// Falha de leitura transitória (rename alheio em andamento, arquivo
  /// sumindo entre exists e read) mantém a cópia em memória.
  Future<void> _reloadIfChangedExternally() async {
    try {
      if (!await file.exists()) return;
      final raw = await file.readAsString();
      if (raw == _loadedRaw) return;
      _config = _decode(raw);
      _loadedRaw = raw;
    } catch (_) {
      try {
        final backup = await _loadBackup();
        if (backup != null) _config = backup;
      } catch (_) {}
    }
  }

  Future<AppConfig?> _loadBackup() async {
    try {
      if (await _backup.exists()) {
        return _decode(await _backup.readAsString());
      }
    } catch (_) {}
    return null;
  }

  Future<bool> _isReadable(File target) async {
    try {
      _decode(await target.readAsString());
      return true;
    } catch (_) {
      return false;
    }
  }

  AppConfig _decode(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      return AppConfig.fromJson(decoded);
    }
    if (decoded is Map) {
      return AppConfig.fromJson(decoded.cast<String, dynamic>());
    }
    throw const FormatException('config.json sem objeto');
  }

  /// Escrita atômica (tmp -> fsync -> rename) com backup `.bak`, sob lock
  /// entre processos para app e CLI não se sobrescreverem no meio.
  /// Só atualiza o estado em memória depois do rename dar certo; falhas
  /// propagam para a UI em vez de serem engolidas (e o `.tmp` é removido).
  Future<AppConfig> save(AppConfig config) async {
    await file.parent.create(recursive: true);
    final lock = await acquireExclusiveLock(file);
    File? tmp;
    try {
      // Nome único por processo: app e CLI salvando juntos não colidem.
      tmp = uniqueTempFile(file);
      final raw = const JsonEncoder.withIndent('  ').convert(config.toJson());
      await tmp.writeAsString(raw, flush: true);
      await chmodFile(tmp);
      if (await file.exists()) {
        try {
          // Só rotaciona se o atual for legível: se ele veio corrompido e o
          // estado foi recuperado do .bak, não podemos destruir o único backup.
          if (await _isReadable(file)) {
            if (await _backup.exists()) await _backup.delete();
            await file.copy(_backup.path);
          }
        } catch (_) {
          // Backup é best-effort; não impede salvar o principal.
        }
        await file.delete();
      }
      await tmp.rename(file.path);
      _config = config;
      _loadedRaw = raw;
      return config;
    } catch (e) {
      try {
        if (tmp != null && await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    } finally {
      await lock.release();
    }
  }
}
