import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Instância única via socket loopback: a segunda execução pede foco e sai.
///
/// Protocolo (uma linha por conexão, UTF-8, no máximo [maxMessageBytes]):
///
/// * cliente → `qdeck:<show|ping>:<token>\n`
/// * servidor → `quotadeck:ok:<token>\n` (só quando o token é o mesmo)
///
/// O token identifica o usuário do sistema ([defaultUserToken]). Assim:
/// * qualquer outro programa que esteja na porta não responde o token e o
///   cliente não sai em silêncio achando que o QuotaDeck já está aberto;
/// * a instância de OUTRO usuário da mesma máquina (que ocupa a mesma porta
///   de loopback) também não é confundida com a nossa.
///
/// Nesses casos o app inicia normalmente, só sem a garantia de instância
/// única.
class SingleInstance {
  SingleInstance({
    this.port = 47831,
    this.onShow,
    String? userToken,
    this.replyTimeout = const Duration(seconds: 2),
  }) : userToken = userToken ?? defaultUserToken();

  final int port;
  final Future<void> Function()? onShow;

  /// Identificador do usuário (hash, nunca o nome em claro).
  final String userToken;

  /// Quanto o cliente espera a resposta (e o servidor espera a mensagem).
  final Duration replyTimeout;

  /// Teto de uma mensagem recebida. Qualquer coisa maior é descartada.
  static const int maxMessageBytes = 256;

  static const _requestPrefix = 'qdeck';
  static const _replyPrefix = 'quotadeck:ok';

  ServerSocket? _server;

  /// `true` se esta instância passou a ser a dona da porta.
  Future<bool> acquire() async {
    try {
      final server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        port,
        shared: false,
      );
      _server = server;
      server.listen((client) => unawaited(_handle(client)));
      return true;
    } on SocketException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _handle(Socket client) async {
    try {
      final line = await _readLine(client, replyTimeout);
      if (line == null) return;
      final parts = line.split(':');
      if (parts.length != 3 || parts[0] != _requestPrefix) return;
      final command = parts[1];
      if (parts[2] != userToken) return;
      if (command != 'show' && command != 'ping') return;
      client.write('$_replyPrefix:$userToken\n');
      await client.flush();
      if (command == 'show') await onShow?.call();
    } catch (_) {
      // Conexão estranha/abortada: ignora sem registrar conteúdo.
    } finally {
      client.destroy();
    }
  }

  /// Avisa a instância que já roda. Com [show] ela vem para frente; sem ele
  /// (inicialização com `--startup`) só confirma que existe.
  ///
  /// Devolve `true` apenas quando a dona da porta respondeu o handshake com o
  /// nosso token — ou seja, é o QuotaDeck deste mesmo usuário.
  Future<bool> notifyExisting({bool show = true}) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: replyTimeout,
      );
      socket.write('$_requestPrefix:${show ? 'show' : 'ping'}:$userToken\n');
      await socket.flush();
      final reply = await _readLine(socket, replyTimeout);
      return reply == '$_replyPrefix:$userToken';
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  /// Lê uma linha (até `\n` ou fim da conexão) com teto de tamanho e prazo.
  /// `null` em timeout, erro ou mensagem grande demais.
  static Future<String?> _readLine(Socket socket, Duration timeout) async {
    final buffer = BytesBuilder(copy: false);
    final done = Completer<String?>();
    late final StreamSubscription<Uint8List> subscription;

    void finish(String? value) {
      if (!done.isCompleted) done.complete(value);
    }

    String decode(List<int> bytes) {
      try {
        return utf8.decode(bytes).trim();
      } catch (_) {
        return '';
      }
    }

    subscription = socket.listen(
      (chunk) {
        final newline = chunk.indexOf(10);
        if (newline >= 0) {
          buffer.add(chunk.sublist(0, newline));
          if (buffer.length > maxMessageBytes) {
            finish(null);
          } else {
            finish(decode(buffer.takeBytes()));
          }
          return;
        }
        buffer.add(chunk);
        if (buffer.length > maxMessageBytes) finish(null);
      },
      onError: (Object _) => finish(null),
      onDone: () => finish(
        buffer.length > maxMessageBytes ? null : decode(buffer.takeBytes()),
      ),
      cancelOnError: true,
    );
    try {
      return await done.future.timeout(timeout, onTimeout: () => null);
    } finally {
      await subscription.cancel();
    }
  }

  Future<void> dispose() async {
    try {
      await _server?.close();
    } catch (_) {}
  }

  /// Hash estável do usuário atual (nome + pasta pessoal). Não identifica a
  /// pessoa fora da máquina e nunca vai em claro para o socket.
  static String defaultUserToken() {
    final env = Platform.environment;
    final user = env['USERNAME'] ?? env['USER'] ?? env['LOGNAME'] ?? '';
    final home = env['USERPROFILE'] ?? env['HOME'] ?? '';
    return fnv1a64('$user|$home');
  }

  /// FNV-1a de 64 bits em hexadecimal (sem dependência de `crypto`).
  static String fnv1a64(String value) {
    // Feito em duas metades de 32 bits para funcionar igual em qualquer
    // plataforma (sem depender de inteiros de 64 bits com overflow).
    var hi = 0xcbf29ce4;
    var lo = 0x84222325;
    for (final byte in utf8.encode(value)) {
      lo ^= byte;
      // Multiplica (hi:lo) pelo primo FNV 0x00000100_000001b3.
      final loTimes = lo * 0x1b3;
      final newLo = loTimes & 0xffffffff;
      final carry = loTimes ~/ 0x100000000;
      final newHi = (hi * 0x1b3 + (lo << 8) + carry) & 0xffffffff;
      hi = newHi;
      lo = newLo;
    }
    return hi.toRadixString(16).padLeft(8, '0') +
        lo.toRadixString(16).padLeft(8, '0');
  }
}
