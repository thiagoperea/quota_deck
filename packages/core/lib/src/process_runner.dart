import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ProcessResultData {
  final int exitCode;
  final String stdout;
  final String stderr;

  const ProcessResultData({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  bool get ok => exitCode == 0;
}

/// Ferramentas do Windows chamadas pelo nome. O Windows procura o executável
/// no diretório atual antes do System32, então um `where.exe` dentro de um
/// repositório clonado seria executado.
const _windowsTools = {
  'where': r'System32\where.exe',
  'tasklist': r'System32\tasklist.exe',
  'taskkill': r'System32\taskkill.exe',
  'cmd': r'System32\cmd.exe',
  'reg': r'System32\reg.exe',
  'rundll32': r'System32\rundll32.exe',
  'powershell': r'System32\WindowsPowerShell\v1.0\powershell.exe',
};

String get _windowsRoot => Platform.environment['SystemRoot'] ?? r'C:\Windows';

/// Caminho completo de uma ferramenta do sistema no Windows. Outros nomes e
/// outras plataformas voltam como vieram.
String systemExecutable(String name) {
  final relative = Platform.isWindows ? _windowsTools[name] : null;
  return relative == null ? name : '$_windowsRoot\\$relative';
}

/// Impede que o `cmd` de um shim (`codex.cmd` chamando `node`) procure no
/// diretório atual.
Map<String, String>? _childEnvironment(Map<String, String>? environment) =>
    Platform.isWindows
    ? {...?environment, 'NoDefaultCurrentDirectoryInExePath': '1'}
    : environment;

/// Os filhos não herdam o diretório de onde o `qdeck` foi chamado.
String? _childDirectory(String? workingDirectory) =>
    workingDirectory ?? (Platform.isWindows ? '$_windowsRoot\\System32' : null);

abstract class ProcessRunner {
  Future<ProcessResultData> run(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    Duration timeout = const Duration(seconds: 10),
    String? workingDirectory,
  });

  Future<ProcessSession> start(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
  });
}

abstract class ProcessSession {
  Stream<String> get stdoutLines;
  Stream<String> get stderrLines;
  void writeLine(String line);
  Future<int> get exitCode;
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);
  Future<void> close();
}

/// PIDs dos processos filhos que o próprio QuotaDeck iniciou (app-server,
/// sondas). A descoberta ignora esses PIDs para não confundir um filho nosso
/// com o app do usuário em execução.
final Set<int> ownChildPids = <int>{};

/// Encerra [process] e, no Windows, a árvore inteira (`cmd /c` → node →
/// binário). `Process.kill` no Windows só mata o processo direto e deixa netos
/// órfãos segurando os pipes.
Future<void> killProcessTree(Process process) async {
  if (Platform.isWindows) {
    try {
      await Process.run(systemExecutable('taskkill'), [
        '/T',
        '/F',
        '/PID',
        '${process.pid}',
      ]).timeout(const Duration(seconds: 3));
    } catch (_) {}
    try {
      process.kill(ProcessSignal.sigkill);
    } catch (_) {}
    return;
  }
  try {
    process.kill(ProcessSignal.sigterm);
  } catch (_) {}
  try {
    await process.exitCode.timeout(const Duration(seconds: 1));
    return;
  } catch (_) {}
  try {
    process.kill(ProcessSignal.sigkill);
  } catch (_) {}
}

class DartProcessRunner implements ProcessRunner {
  const DartProcessRunner();

  /// Quanto esperar pelo fim de stdout/stderr depois que o processo saiu.
  /// Um neto herdando o pipe pode mantê-lo aberto indefinidamente.
  static const _drainGrace = Duration(seconds: 2);

  @override
  Future<ProcessResultData> run(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    Duration timeout = const Duration(seconds: 10),
    String? workingDirectory,
  }) async {
    final process = await Process.start(
      systemExecutable(executable),
      args,
      environment: _childEnvironment(environment),
      workingDirectory: _childDirectory(workingDirectory),
      runInShell: false,
    );
    ownChildPids.add(process.pid);
    final out = StringBuffer();
    final err = StringBuffer();
    final outDone = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(out.write)
        .asFuture<void>()
        .catchError((_) {});
    final errDone = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(err.write)
        .asFuture<void>()
        .catchError((_) {});
    try {
      final exitCode = await process.exitCode.timeout(timeout);
      try {
        await Future.wait([outDone, errDone]).timeout(_drainGrace);
      } on TimeoutException {
        // Saída parcial é melhor que travar a leitura.
      }
      return ProcessResultData(
        exitCode: exitCode,
        stdout: out.toString(),
        stderr: err.toString(),
      );
    } on TimeoutException {
      await killProcessTree(process);
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {}
      throw TimeoutException(
        '$executable excedeu ${timeout.inSeconds}s',
        timeout,
      );
    } finally {
      ownChildPids.remove(process.pid);
    }
  }

  @override
  Future<ProcessSession> start(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
  }) async {
    final process = await Process.start(
      systemExecutable(executable),
      args,
      environment: _childEnvironment(environment),
      workingDirectory: _childDirectory(null),
      runInShell: false,
    );
    ownChildPids.add(process.pid);
    return DartProcessSession(process);
  }
}

class DartProcessSession implements ProcessSession {
  final Process _process;
  final _stdout = StreamController<String>.broadcast();
  final _stderr = StreamController<String>.broadcast();
  bool _closed = false;

  /// Quanto esperar a saída graciosa depois de fechar o stdin.
  static const gracefulExit = Duration(seconds: 1);

  DartProcessSession(this._process) {
    // Os dois pipes são drenados desde já, com ou sem ouvinte: stderr sem
    // leitor enche o buffer do SO e trava o filho.
    _process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_stdout.add, onError: (_) {}, onDone: _stdout.close);
    _process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_stderr.add, onError: (_) {}, onDone: _stderr.close);
    _process.exitCode.then((_) => ownChildPids.remove(_process.pid));
  }

  int get pid => _process.pid;

  @override
  Stream<String> get stdoutLines => _stdout.stream;

  @override
  Stream<String> get stderrLines => _stderr.stream;

  @override
  void writeLine(String line) {
    if (_closed) return;
    _process.stdin.writeln(line);
  }

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _process.kill(signal);

  /// Fecha o stdin (o app-server sai sozinho em EOF), espera ~1 s e só então
  /// mata — no Windows, a árvore inteira.
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _process.stdin.close().timeout(const Duration(milliseconds: 500));
    } catch (_) {}
    try {
      await _process.exitCode.timeout(gracefulExit);
    } on TimeoutException {
      await killProcessTree(_process);
      try {
        await _process.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    ownChildPids.remove(_process.pid);
  }
}
