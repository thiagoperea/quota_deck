import 'dart:async';

import 'package:http/http.dart' as http_lib;
import 'package:quota_deck_models/quota_deck_models.dart';

import 'discovery.dart';
import 'errors.dart';
import 'paths.dart';
import 'process_runner.dart';

/// Orçamento de tempo de uma leitura inteira de provedor.
///
/// Cada etapa usa `min(timeout próprio, restante)`; assim um fallback ainda
/// cabe no tempo total em vez de ser cortado pelo timeout externo do serviço.
class ReadBudget {
  ReadBudget(this.total) : _clock = Stopwatch()..start();

  /// Sem limite prático: usado por quem cria [ProviderContext] direto
  /// (testes, ferramentas) e não passa orçamento.
  ReadBudget.unlimited() : this(const Duration(days: 1));

  final Duration total;
  final Stopwatch _clock;
  int _stepCount = 0;

  /// Piso só para a primeira etapa (não gerar timeout zero à toa). Nas
  /// seguintes vale o restante cru — inclusive zero, que é o contrato:
  /// orçamento acabado corta o fallback na hora em vez de lhe dar 250 ms
  /// emprestados e estourar o teto externo.
  static const minimumStep = Duration(milliseconds: 250);

  Duration get elapsed => _clock.elapsed;

  Duration get remaining {
    final left = total - _clock.elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  bool get exhausted => remaining <= Duration.zero;

  /// Timeout de uma etapa: o menor entre o teto da etapa e o restante.
  Duration step(Duration cap) {
    final first = _stepCount++ == 0;
    final left = remaining;
    final value = cap < left ? cap : left;
    return first && value < minimumStep ? minimumStep : value;
  }
}

/// Sinal de cancelamento de uma leitura individual.
///
/// O serviço cancela quando o timeout externo estoura: callbacks registrados
/// com [onCancel] derrubam o recurso que o adapter abriu (cliente HTTP
/// descartável, sessão do `codex app-server`) em vez de deixá-lo rodando até
/// o timeout interno. Adapters também conferem [throwIfCancelled] entre
/// etapas para não iniciar o fallback depois que o chamador desistiu.
///
/// Cancelar não interrompe um `await` em curso por si só — quem interrompe é
/// o callback (fechar cliente/sessão faz o `await` lançar).
class CancellationToken {
  bool _cancelled = false;
  final List<void Function()> _callbacks = [];

  bool get isCancelled => _cancelled;

  /// Registra [callback] para o cancelamento; se já cancelado, roda já.
  void onCancel(void Function() callback) {
    if (_cancelled) {
      _run(callback);
      return;
    }
    _callbacks.add(callback);
  }

  /// Cancela e roda os callbacks uma única vez, na ordem de registro.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final callbacks = List<void Function()>.of(_callbacks);
    _callbacks.clear();
    callbacks.forEach(_run);
  }

  static void _run(void Function() callback) {
    try {
      callback();
    } catch (_) {
      // Um recurso que falha ao fechar não pode impedir os demais.
    }
  }

  /// Ponto de checagem entre etapas: cancelado ⇒ [TimeoutException].
  void throwIfCancelled() {
    if (_cancelled) {
      throw TimeoutException('Leitura cancelada (tempo esgotado).');
    }
  }
}

/// Tetos por etapa. Somados, cabem no orçamento padrão do serviço, de modo
/// que o fallback de cada provedor ainda roda.
abstract final class StepTimeouts {
  /// Orçamento total por provedor em `snapshot()`.
  static const providerBudget = Duration(seconds: 20);

  /// Requisição HTTP para a API de uso de um provedor.
  static const http = Duration(seconds: 8);

  /// RPC local (Antigravity), por tentativa HTTP/HTTPS.
  static const localRpc = Duration(seconds: 6);

  /// Resposta do `codex app-server`.
  static const appServer = Duration(seconds: 4);

  /// `agy --version`.
  static const cliVersion = Duration(seconds: 3);

  /// `agy -p /usage` (cerca de 3 s; folga para a partida a frio).
  static const cliUsage = Duration(seconds: 15);

  /// `detect()` de um adapter; passou disso, a detecção fica "indefinida".
  static const detect = Duration(seconds: 8);
}

class ProviderContext {
  final AppPaths paths;
  final http_lib.Client http;
  final ProcessRunner process;
  final Map<String, String> env;
  final DateTime Function() now;
  final void Function(String message) log;
  final SystemDiscovery discovery;
  final ReadBudget budget;

  /// Cancelamento desta leitura (um por leitura no serviço; contexto criado
  /// direto em teste/ferramenta ganha um token novo, nunca cancelado).
  final CancellationToken cancellation;

  ProviderContext({
    required this.paths,
    required this.http,
    required this.process,
    required this.env,
    required this.now,
    required this.log,
    SystemDiscovery? discovery,
    ReadBudget? budget,
    CancellationToken? cancellation,
  }) : discovery = discovery ?? SystemDiscovery(process, env: env),
       budget = budget ?? ReadBudget.unlimited(),
       cancellation = cancellation ?? CancellationToken();

  /// Mesmo contexto com outro orçamento (um por provedor e por leitura).
  /// [http]/[cancellation] podem ser trocados por leitura (cliente
  /// descartável + token próprio); omitidos, os atuais são preservados.
  ProviderContext withBudget(
    ReadBudget budget, {
    http_lib.Client? http,
    CancellationToken? cancellation,
  }) => ProviderContext(
    paths: paths,
    http: http ?? this.http,
    process: process,
    env: env,
    now: now,
    log: log,
    discovery: discovery,
    budget: budget,
    cancellation: cancellation ?? this.cancellation,
  );

  /// Timeout de uma etapa respeitando o orçamento restante.
  Duration stepTimeout(Duration cap) => budget.step(cap);
}

abstract class ProviderAdapter {
  ProviderId get id;

  /// Nunca faz rede e nunca lança.
  Future<DetectionResult> detect(ProviderContext ctx);

  /// Lê a quota; lança [QdeckException] em erro.
  Future<ProviderSnapshot> read(ProviderContext ctx);

  /// Diagnóstico sem expor segredos.
  Future<List<DoctorCheck>> doctor(ProviderContext ctx);
}
