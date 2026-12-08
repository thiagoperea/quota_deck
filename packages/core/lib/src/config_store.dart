import 'dart:convert';
import 'dart:io';

import 'package:quota_deck_models/quota_deck_models.dart';

import 'cache.dart' show uniqueTempFile;

class ConfigStore {
  final File file;
  AppConfig? _config;

  ConfigStore(this.file);

  AppConfig get current => _config ?? AppConfig.defaults();

  File get _backup => File('${file.path}.bak');

  Future<AppConfig> load({bool force = false}) async {
    if (_config != null && !force) return _config!;
    if (!await file.exists()) {
      // Principal ausente (ex.: queda entre o delete e o rename do save):
      // o .bak ainda tem a última configuração boa.
      _config = await _loadBackup() ?? AppConfig.defaults();
      return _config!;
    }
    try {
      _config = _decode(await file.readAsString());
    } catch (_) {
      // Arquivo principal corrompido: tenta o backup antes de cair no default.
      _config = await _loadBackup() ?? AppConfig.defaults();
    }
    return _config!;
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

  /// Escrita atômica (tmp -> fsync -> rename) com backup `.bak`.
  /// Só atualiza o estado em memória depois do rename dar certo; falhas
  /// propagam para a UI em vez de serem engolidas.
  Future<AppConfig> save(AppConfig config) async {
    await file.parent.create(recursive: true);
    // Nome único por processo: app e CLI salvando juntos não colidem.
    final tmp = uniqueTempFile(file);
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config.toJson()),
      flush: true,
    );
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', tmp.path]);
      } catch (_) {}
    }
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
    return config;
  }
}
