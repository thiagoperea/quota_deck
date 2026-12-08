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

  /// Piso para não gerar timeout zero/negativo (que dispara na hora).
  static const minimumStep = Duration(milliseconds: 250);

  Duration get elapsed => _clock.elapsed;

  Duration get remaining {
    final left = total - _clock.elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  bool get exhausted => remaining <= Duration.zero;

  /// Timeout de uma etapa: o menor entre o teto da etapa e o restante.
  Duration step(Duration cap) {
    final left = remaining;
    final value = cap < left ? cap : left;
    return value < minimumStep ? minimumStep : value;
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

  ProviderContext({
    required this.paths,
    required this.http,
    required this.process,
    required this.env,
    required this.now,
    required this.log,
    SystemDiscovery? discovery,
    ReadBudget? budget,
  }) : discovery = discovery ?? SystemDiscovery(process, env: env),
       budget = budget ?? ReadBudget.unlimited();

  /// Mesmo contexto com outro orçamento (um por provedor e por leitura).
  ProviderContext withBudget(ReadBudget budget) => ProviderContext(
    paths: paths,
    http: http,
    process: process,
    env: env,
    now: now,
    log: log,
    discovery: discovery,
    budget: budget,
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
