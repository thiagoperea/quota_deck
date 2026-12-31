import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'process_runner.dart';

/// Um processo visto na última listagem do sistema.
class RunningProcess {
  const RunningProcess({required this.pid, required this.name, this.path});

  final int pid;

  /// Nome em minúsculas, sem `.exe`.
  final String name;

  /// Caminho completo do executável, quando a listagem já traz (macOS).
  final String? path;
}

class _WhichEntry {
  String? value;
  DateTime? settledAt;
  Future<String?>? inFlight;
}

/// Sondas locais baratas (sem rede) para descobrir o que está instalado.
class SystemDiscovery {
  SystemDiscovery(this.process, {this.env, this.now});

  final ProcessRunner process;
  final Map<String, String>? env;
  final DateTime Function()? now;

  Future<List<RunningProcess>?>? _table;
  DateTime? _tableAt;

  /// A última listagem falhou (`null`): ela expira rápido (ver [failureTtl])
  /// em vez de valer o `ttl` cheio — `tasklist`/`ps` falho não pode fazer o
  /// app nascer/fechar invisível por 5 minutos.
  bool _tableIsFailure = false;

  /// Quanto tempo uma falha de sondagem fica em cache.
  static const failureTtl = Duration(seconds: 10);

  /// Quanto tempo um `which` sem resultado fica em cache (quem instalou o
  /// binário depois do start o vê assim que este prazo passa, sem precisar
  /// de "Verificar agora").
  static const whichMissTtl = Duration(seconds: 15);

  /// Quanto tempo um `which` com resultado fica em cache.
  static const whichHitTtl = Duration(minutes: 5);

  final Map<String, _WhichEntry> _which = {};
  final Map<int, String?> _paths = {};

  /// Esquece tudo que foi descoberto: usado pelo "Verificar agora", que
  /// precisa ver binários instalados depois da abertura do app.
  void invalidate() {
    _table = null;
    _tableAt = null;
    _tableIsFailure = false;
    _which.clear();
    _paths.clear();
  }

  /// Uma única listagem de processos, compartilhada por todos os provedores
  /// dentro do [ttl]. `null` quando a listagem falhou (desconhecido).
  Future<List<RunningProcess>?> processTable({
    Duration ttl = const Duration(minutes: 5),
  }) {
    final clock = now?.call() ?? DateTime.now();
    final current = _table;
    if (current != null &&
        _tableAt != null &&
        clock.difference(_tableAt!) <= (_tableIsFailure ? failureTtl : ttl)) {
      return current;
    }
    _tableAt = clock;
    _tableIsFailure = false;
    _paths.clear();
    return _table = _listTable()
        .then((result) {
          _tableIsFailure = result == null;
          return result;
        })
        .catchError((_) {
          _tableIsFailure = true;
          return null;
        });
  }

  Future<List<RunningProcess>?> _listTable() async {
    try {
      if (Platform.isWindows) {
        final result = await process.run('tasklist', [
          '/FO',
          'CSV',
          '/NH',
        ], timeout: const Duration(seconds: 5));
        if (!result.ok) return null;
        return parseTasklistCsv(result.stdout);
      }
      final result = await process.run('ps', [
        '-A',
        '-o',
        'pid=,comm=',
      ], timeout: const Duration(seconds: 5));
      if (!result.ok) return null;
      return parsePs(result.stdout);
    } catch (_) {
      return null;
    }
  }

  /// `tasklist /FO CSV /NH`: `"nome.exe","1234",...`.
  static List<RunningProcess> parseTasklistCsv(String stdout) {
    final out = <RunningProcess>[];
    final row = RegExp(r'^"([^"]+)","(\d+)"');
    for (final line in stdout.split(RegExp(r'\r?\n'))) {
      final match = row.firstMatch(line.trim());
      if (match == null) continue;
      out.add(
        RunningProcess(
          pid: int.parse(match.group(2)!),
          name: _normalizeName(match.group(1)!),
        ),
      );
    }
    return out;
  }

  /// `ps -A -o pid=,comm=`: no macOS `comm` é o caminho completo.
  static List<RunningProcess> parsePs(String stdout) {
    final out = <RunningProcess>[];
    final row = RegExp(r'^\s*(\d+)\s+(.+)$');
    for (final line in stdout.split(RegExp(r'\r?\n'))) {
      final match = row.firstMatch(line);
      if (match == null) continue;
      final comm = match.group(2)!.trim();
      if (comm.isEmpty) continue;
      out.add(
        RunningProcess(
          pid: int.parse(match.group(1)!),
          name: _normalizeName(p.basename(comm)),
          path: comm.startsWith('/') ? comm : null,
        ),
      );
    }
    return out;
  }

  static String _normalizeName(String raw) {
    var name = raw.trim().toLowerCase();
    if (name.endsWith('.exe')) name = name.substring(0, name.length - 4);
    return name;
  }

  static bool _isOwn(int processId) =>
      processId == pid || ownChildPids.contains(processId);

  static bool _nameMatches(String proc, Iterable<String> names) {
    for (final name in names) {
      final needle = name.toLowerCase();
      if (proc == needle || proc.startsWith('$needle.')) return true;
    }
    return false;
  }

  /// Algum processo com esses nomes, ignorando os que o QuotaDeck iniciou.
  Future<bool> isRunning(Iterable<String> names) async {
    final table = await processTable() ?? const <RunningProcess>[];
    return table.any(
      (proc) => !_isOwn(proc.pid) && _nameMatches(proc.name, names),
    );
  }

  /// `true`/`false` se a listagem respondeu; `null` se não deu para saber.
  ///
  /// Com [expectedNames], um PID reaproveitado por outro programa conta como
  /// morto.
  Future<bool?> isPidAlive(
    int processId, {
    Iterable<String>? expectedNames,
    Duration ttl = const Duration(seconds: 10),
  }) async {
    if (processId <= 0) return false;
    final table = await processTable(ttl: ttl);
    if (table == null) return null;
    for (final proc in table) {
      if (proc.pid != processId) continue;
      if (expectedNames == null) return true;
      return expectedNames.any(
        (name) => proc.name.contains(name.toLowerCase()),
      );
    }
    return false;
  }

  /// Versão do app desktop (GUI) em execução, não a CLI de mesmo nome.
  ///
  /// `codex`/`claude` são também os nomes das CLIs (e do app-server que nós
  /// mesmos iniciamos); só o caminho do executável distingue um do outro.
  /// Sem caminho conhecido, a resposta é conservadora (`false`).
  Future<bool> isDesktopRunning(Iterable<String> names) async {
    final table = await processTable() ?? const <RunningProcess>[];
    final candidates = table
        .where((proc) => !_isOwn(proc.pid) && _nameMatches(proc.name, names))
        .toList(growable: false);
    if (candidates.isEmpty) return false;
    final paths = await _resolvePaths(candidates);
    for (final proc in candidates) {
      final path = proc.path ?? paths[proc.pid];
      if (path != null && looksLikeDesktopPath(path)) return true;
    }
    return false;
  }

  Future<Map<int, String?>> _resolvePaths(List<RunningProcess> procs) async {
    final missing = [
      for (final proc in procs)
        if (proc.path == null && !_paths.containsKey(proc.pid)) proc.pid,
    ];
    if (missing.isNotEmpty) {
      if (Platform.isWindows) {
        final found = await _windowsPaths(missing);
        for (final id in missing) {
          _paths[id] = found[id];
        }
      } else {
        for (final id in missing) {
          try {
            _paths[id] = Link('/proc/$id/exe').resolveSymbolicLinksSync();
          } catch (_) {
            _paths[id] = null;
          }
        }
      }
    }
    return _paths;
  }

  Future<Map<int, String>> _windowsPaths(List<int> pids) async {
    try {
      final result = await process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Get-Process -Id ${pids.join(',')} -ErrorAction SilentlyContinue | '
            "ForEach-Object { '{0}|{1}' -f \$_.Id, \$_.Path }",
      ], timeout: const Duration(seconds: 5));
      final out = <int, String>{};
      for (final line in result.stdout.split(RegExp(r'\r?\n'))) {
        final bar = line.indexOf('|');
        if (bar <= 0) continue;
        final id = int.tryParse(line.substring(0, bar).trim());
        final path = line.substring(bar + 1).trim();
        if (id != null && path.isNotEmpty) out[id] = path;
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  /// Caminho de app instalado (GUI), não de CLI instalada por npm/brew/etc.
  static bool looksLikeDesktopPath(String path, {bool? macOS}) {
    final lower = path.toLowerCase().replaceAll('\\', '/');
    const cliMarkers = [
      '/node_modules/',
      '/.local/bin/',
      '/.npm',
      '/npm/',
      '/homebrew/',
      '/usr/local/bin/',
      '/usr/bin/',
      '/.cargo/',
      '/.bun/',
      '/.volta/',
      '/.nvm/',
      '/scoop/',
      '/claude-code/',
      '/.codex/',
    ];
    if (cliMarkers.any(lower.contains)) return false;
    if (macOS ?? Platform.isMacOS) return lower.contains('.app/contents/');
    return true;
  }

  /// Procura `Nome.app` em /Applications e ~/Applications.
  ///
  /// Diretório de configuração do app **não** conta como instalação: sobra de
  /// uma instalação antiga fazia o app aparecer como "instalado".
  Future<bool> hasAppBundle(Iterable<String> names) async {
    final home = env?['HOME'] ?? Platform.environment['HOME'] ?? '';
    final roots = <Directory>[
      Directory('/Applications'),
      if (home.isNotEmpty) Directory(p.join(home, 'Applications')),
    ];
    for (final root in roots) {
      for (final name in names) {
        final bundle = Directory(p.join(root.path, '$name.app'));
        if (bundle.existsSync()) return true;
      }
    }
    return false;
  }

  Future<String?> which(String name) {
    final entry = _which[name];
    if (entry != null) {
      final inFlight = entry.inFlight;
      if (inFlight != null) return inFlight;
      final clock = now?.call() ?? DateTime.now();
      final ttl = entry.value == null ? whichMissTtl : whichHitTtl;
      if (clock.difference(entry.settledAt!) <= ttl) {
        return Future<String?>.value(entry.value);
      }
    }
    final fresh = _WhichEntry();
    _which[name] = fresh;
    fresh.inFlight = _whichImpl(name)
        .then((value) {
          fresh.value = value;
          fresh.settledAt = now?.call() ?? DateTime.now();
          fresh.inFlight = null;
          return value;
        })
        .catchError((_) {
          fresh.value = null;
          fresh.settledAt = now?.call() ?? DateTime.now();
          fresh.inFlight = null;
          return null;
        });
    return fresh.inFlight!;
  }

  Future<String?> _whichImpl(String name) async {
    try {
      final cmd = Platform.isWindows ? 'where' : 'which';
      // No Windows, `where nome` procura antes no diretório atual: um
      // `codex.cmd` dentro de um repositório clonado seria executado.
      // `$PATH:nome` restringe a busca ao PATH.
      final result = await process.run(cmd, [
        Platform.isWindows ? '\$PATH:$name' : name,
      ], timeout: const Duration(seconds: 5));
      if (!result.ok) return null;
      final lines = result.stdout
          .split(RegExp(r'\r?\n'))
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList(growable: false);
      return pickExecutable(lines, windows: Platform.isWindows);
    } catch (_) {
      return null;
    }
  }

  /// No Windows, `where codex` lista também o script sh sem extensão que o npm
  /// cria; ele não é executável lá. Prefere `.exe`/`.cmd`/`.bat`/`.com`.
  static String? pickExecutable(List<String> lines, {required bool windows}) {
    if (lines.isEmpty) return null;
    if (!windows) return lines.first;
    // Mantém a ordem do PATH: o primeiro executável de verdade vence.
    for (final line in lines) {
      final lower = line.toLowerCase();
      if (const [
        '.exe',
        '.cmd',
        '.bat',
        '.com',
      ].any((ext) => lower.endsWith(ext))) {
        return line;
      }
    }
    return lines.first;
  }

  Future<String?> firstBinary(Iterable<String> names) async {
    for (final name in names) {
      final path = await which(name);
      if (path != null) return path;
    }
    return null;
  }

  static String? readJsonVersion(File file) {
    try {
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map && decoded['version'] is String) {
        return decoded['version'] as String;
      }
    } catch (_) {}
    return null;
  }

  static String? versionInAppDir(Directory dir) {
    if (!dir.existsSync()) return null;
    for (final candidate in [
      p.join(dir.path, 'package.json'),
      p.join(dir.path, 'resources', 'app', 'package.json'),
      p.join(dir.path, 'app', 'package.json'),
    ]) {
      final version = readJsonVersion(File(candidate));
      if (version != null) return version;
    }
    return null;
  }
}
