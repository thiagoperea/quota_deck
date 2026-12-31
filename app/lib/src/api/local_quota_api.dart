import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

import '../version.dart';
import 'quota_api.dart';

/// Implementação desktop: o core roda em um isolate próprio.
///
/// O `QuotaService` abre SQLite, dispara processos (`tasklist`, `where`) e
/// espera HTTP. Manter isso no isolate da UI fazia o refresh pendurar e
/// engasgar frames. O worker é persistente para preservar o cache de
/// detecção (5 min) e o cache de quota entre chamadas.
class LocalQuotaApi implements QuotaApi {
  LocalQuotaApi({
    this.paths,
    this.serviceFactory,
    @visibleForTesting this.workerEntrypoint = _coreWorkerMain,
    @visibleForTesting this.callTimeout = const Duration(seconds: 45),
  });

  final AppPaths? paths;

  /// Injetado em testes: roda no mesmo isolate, sem worker.
  final Future<QuotaService> Function(AppPaths paths)? serviceFactory;

  /// Função de entrada do isolate (testes simulam worker travado/quebrado).
  final void Function(List<Object?> args) workerEntrypoint;

  /// Tempo máximo de uma chamada antes de declarar o worker travado.
  final Duration callTimeout;

  Future<QuotaService>? _serviceFuture;
  AppPaths? _resolvedPaths;

  /// Spawn em andamento ou concluído. Guardar o Future (e não só o cliente)
  /// impede que chamadas concorrentes criem dois workers.
  Future<_CoreClient>? _clientFuture;
  _CoreClient? _client;
  bool _closed = false;

  /// Quantos workers foram criados (diagnóstico/testes).
  @visibleForTesting
  int spawnCount = 0;

  /// Quantos workers mortos/travados foram encerrados antes do descarte.
  @visibleForTesting
  int discardedClients = 0;

  AppPaths get _paths => _resolvedPaths ??= paths ?? AppPaths.forPlatform();

  Future<QuotaService> _service() {
    final existing = _serviceFuture;
    if (existing != null) return existing;
    final future =
        serviceFactory?.call(_paths) ??
        DefaultQuotaService.create(paths: _paths);
    _serviceFuture = future;
    return future;
  }

  Future<_CoreClient> _core() {
    final resolved = _client;
    if (resolved != null && resolved.isDead) _discard(resolved);
    final existing = _clientFuture;
    if (existing != null) return existing;
    if (_closed) {
      return Future.error(
        const ApiException('O core de quotas foi encerrado.'),
      );
    }
    spawnCount++;
    late final Future<_CoreClient> future;
    future = () async {
      try {
        final client = await _CoreClient.spawn(
          _paths.dataDir.path,
          entrypoint: workerEntrypoint,
          callTimeout: callTimeout,
        );
        if (!identical(_clientFuture, future)) {
          // `close()` ou descarte enquanto o spawn rodava.
          unawaited(client.close());
          throw const ApiException('O core de quotas foi encerrado.');
        }
        _client = client;
        return client;
      } catch (_) {
        if (identical(_clientFuture, future)) _clientFuture = null;
        rethrow;
      }
    }();
    _clientFuture = future;
    return future;
  }

  /// Encerra (sempre) e esquece um worker morto ou travado; a próxima
  /// chamada cria outro.
  void _discard(_CoreClient client) {
    if (identical(_client, client)) {
      _client = null;
      _clientFuture = null;
    }
    discardedClients++;
    unawaited(client.close());
  }

  Future<Map<String, dynamic>> _call(
    String op, [
    Map<String, dynamic>? args,
  ]) async {
    _CoreClient? client;
    try {
      client = await _core();
      return await client.call(op, args);
    } on ApiException {
      // Worker travado ou quebrado: fecha antes de descartar para não deixar
      // um isolate pendurado consumindo CPU/arquivos.
      if (client != null && client.isDead) _discard(client);
      rethrow;
    } catch (error) {
      if (client != null) _discard(client);
      throw ApiException(friendlyCoreError(error));
    }
  }

  @override
  Future<SummaryPayload> fetchSummary() async {
    final paths = _paths;
    if (serviceFactory != null) {
      final service = await _service();
      return SummaryPayload(
        envelope: await service.snapshot(),
        config: await service.getConfig(),
        meta: _meta(paths),
      );
    }
    final data = await _call('summary');
    return SummaryPayload(
      envelope: SnapshotEnvelope.fromJson(
        (data['envelope'] as Map).cast<String, dynamic>(),
      ),
      config: AppConfig.fromJson(
        (data['config'] as Map).cast<String, dynamic>(),
      ),
      meta: _meta(paths),
    );
  }

  ApiMeta _meta(AppPaths paths) => ApiMeta(
    version: appVersion,
    dataDir: paths.maskedDataDir,
    providers: [
      for (final provider in ProviderId.values)
        ApiProviderInfo(id: provider, name: provider.displayName),
    ],
  );

  @override
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  }) async {
    if (serviceFactory != null) {
      final service = await _service();
      return service.refresh(provider: provider, forceDetect: forceDetect);
    }
    final data = await _call('refresh', {
      if (provider != null) 'provider': provider.wireName,
      'forceDetect': forceDetect,
    });
    return SnapshotEnvelope.fromJson(
      (data['envelope'] as Map).cast<String, dynamic>(),
    );
  }

  @override
  Future<List<DetectionResult>> detect() async {
    if (serviceFactory != null) {
      final service = await _service();
      return service.detect();
    }
    final data = await _call('detect');
    final items = (data['detections'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map((item) => DetectionResult.fromJson(item.cast<String, dynamic>()))
        .toList(growable: false);
  }

  @override
  Future<List<DoctorCheck>> fetchDoctor() async {
    if (serviceFactory != null) {
      final service = await _service();
      return service.doctor();
    }
    final data = await _call('doctor');
    final items = (data['checks'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map((item) => DoctorCheck.fromJson(item.cast<String, dynamic>()))
        .toList(growable: false);
  }

  @override
  Future<HistorySummary> fetchHistory({
    required ProviderId provider,
    required String windowId,
    int hours = 24,
  }) async {
    if (serviceFactory != null) {
      final service = await _service();
      return service.history(
        provider: provider,
        windowId: windowId,
        window: Duration(hours: hours),
      );
    }
    final data = await _call('history', {
      'provider': provider.wireName,
      'windowId': windowId,
      'hours': hours,
    });
    return HistorySummary.fromJson(
      (data['history'] as Map).cast<String, dynamic>(),
    );
  }

  @override
  Future<AppConfig> fetchSettings() async {
    if (serviceFactory != null) {
      final service = await _service();
      return service.getConfig();
    }
    final data = await _call('settings');
    return AppConfig.fromJson((data['config'] as Map).cast<String, dynamic>());
  }

  @override
  Future<AppConfig> saveSettings(AppConfig config) async {
    if (serviceFactory != null) {
      final service = await _service();
      return service.updateConfig(config);
    }
    final data = await _call('saveSettings', {'config': config.toJson()});
    return AppConfig.fromJson((data['config'] as Map).cast<String, dynamic>());
  }

  @override
  Future<void> close() async {
    _closed = true;
    final pending = _clientFuture;
    _clientFuture = null;
    _client = null;
    if (pending != null) {
      try {
        final client = await pending;
        await client.close();
      } catch (_) {}
    }
    final future = _serviceFuture;
    if (future != null) {
      try {
        final service = await future;
        await service.dispose();
      } catch (_) {}
    }
  }
}

/// Chamada pendente no worker, com o timer que a declara travada. O timer
/// é (re)armado quando o worker avisa que *começou* a executar (started):
/// tempo de fila não é tempo de execução.
class _PendingCall {
  _PendingCall(this.completer);

  final Completer<Map<String, dynamic>> completer;
  Timer? timer;
}

/// Cliente RPC do isolate do core. Serializa modelos com `toJson`/`fromJson`.
class _CoreClient {
  _CoreClient._(this._fromWorker, this._callTimeout) {
    // O erro de "não ficou pronto" pode chegar antes de alguém esperar.
    _ready.future.ignore();
  }

  final ReceivePort _fromWorker;
  final Duration _callTimeout;
  Isolate? _isolate;
  SendPort? _toWorker;
  final Map<int, _PendingCall> _pending = {};
  final Completer<SendPort> _ready = Completer<SendPort>();
  int _nextId = 0;
  bool _closed = false;
  bool _dead = false;

  /// Worker travou, quebrou ou foi encerrado: o chamador deve descartar este
  /// cliente.
  bool get isDead => _closed || _dead;

  static Future<_CoreClient> spawn(
    String dataDir, {
    required void Function(List<Object?> args) entrypoint,
    required Duration callTimeout,
  }) async {
    final client = _CoreClient._(ReceivePort(), callTimeout);
    client._fromWorker.listen(client._onMessage);

    try {
      client._isolate = await Isolate.spawn(
        entrypoint,
        [dataDir, client._fromWorker.sendPort],
        debugName: 'quota-deck-core',
        onError: client._fromWorker.sendPort,
        onExit: client._fromWorker.sendPort,
      );
    } catch (_) {
      client._fromWorker.close();
      throw const ApiException('Não foi possível iniciar o core de quotas.');
    }

    try {
      client._toWorker = await client._ready.future.timeout(
        const Duration(seconds: 20),
      );
    } catch (_) {
      client._dead = true;
      client._isolate?.kill(priority: Isolate.immediate);
      client._fromWorker.close();
      throw const ApiException('Não foi possível iniciar o core de quotas.');
    }
    return client;
  }

  void _onMessage(Object? message) {
    if (message is SendPort) {
      if (!_ready.isCompleted) _ready.complete(message);
      return;
    }
    // `onError` manda `[erro, stack]` e `onExit` manda `null`. Antes eram
    // ignorados e as chamadas pendentes esperavam o timeout de 45 s.
    if (message == null || message is List) {
      _fatal();
      return;
    }
    if (message is! Map) return;
    final requestId = message['id'];
    if (requestId is! int) return;
    final pending = _pending[requestId];
    if (pending == null) return;
    if (message['started'] == true) {
      // Saiu da fila e começou: o prazo de execução recomeça daqui.
      _armTimer(requestId, pending);
      return;
    }
    _pending.remove(requestId);
    pending.timer?.cancel();
    final completer = pending.completer;
    if (completer.isCompleted) return;
    if (message['ok'] == true) {
      final data = message['data'];
      completer.complete(
        data is Map ? data.cast<String, dynamic>() : <String, dynamic>{},
      );
    } else {
      completer.completeError(
        ApiException(message['error']?.toString() ?? 'Falha no core.'),
      );
    }
  }

  /// Worker caiu: falha tudo o que estava pendente na hora e marca o cliente
  /// como morto para que a próxima chamada crie outro.
  void _fatal() {
    if (_closed) return;
    final firstTime = !_dead;
    _dead = true;
    if (!_ready.isCompleted) {
      _ready.completeError(
        const ApiException('O core de quotas encerrou inesperadamente.'),
      );
    }
    _failPending(
      const ApiException(
        'O core de quotas parou inesperadamente. Tente novamente.',
      ),
    );
    if (firstTime) _isolate?.kill(priority: Isolate.immediate);
  }

  void _failPending(ApiException error) {
    final pendings = _pending.values.toList(growable: false);
    _pending.clear();
    for (final pending in pendings) {
      pending.timer?.cancel();
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(error);
      }
    }
  }

  /// (Re)arma o prazo de execução de uma chamada: vale a partir de agora.
  void _armTimer(int id, _PendingCall pending) {
    pending.timer?.cancel();
    pending.timer = Timer(_callTimeout, () {
      if (!identical(_pending[id], pending)) return;
      _pending.remove(id);
      _dead = true;
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(
          const ApiException(
            'O core demorou demais para responder. Tente novamente.',
          ),
        );
      }
    });
  }

  Future<Map<String, dynamic>> call(
    String op, [
    Map<String, dynamic>? args,
  ]) async {
    if (_closed) {
      throw const ApiException('O core de quotas foi encerrado.');
    }
    if (_dead) {
      throw const ApiException(
        'O core de quotas parou inesperadamente. Tente novamente.',
      );
    }
    final id = _nextId++;
    final pending = _PendingCall(Completer<Map<String, dynamic>>());
    _pending[id] = pending;
    _armTimer(id, pending);
    _toWorker!.send({'id': id, 'op': op, 'args': args});
    try {
      return await pending.completer.future;
    } finally {
      pending.timer?.cancel();
      if (identical(_pending[id], pending)) _pending.remove(id);
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final toWorker = _toWorker;
    if (toWorker != null && !_dead) {
      // Espera o worker sair de fato: matá-lo no meio do `dispose` deixa o
      // banco do histórico aberto (no Windows, o arquivo fica preso).
      final exited = ReceivePort();
      _isolate?.addOnExitListener(exited.sendPort);
      try {
        toWorker.send({'id': -1, 'op': 'shutdown'});
        await exited.first.timeout(const Duration(seconds: 2));
      } catch (_) {
        // Preso numa leitura: o `kill` abaixo encerra.
      } finally {
        exited.close();
      }
    }
    _isolate?.kill(priority: Isolate.immediate);
    _fromWorker.close();
    _failPending(const ApiException('O core de quotas foi encerrado.'));
  }
}

/// Entrada do isolate do core. Cria o serviço sob demanda e responde por
/// mensagens `{id, op, args}` com `{id, ok, data|error}`.
Future<void> _coreWorkerMain(List<Object?> args) async {
  final dataDir = args[0] as String;
  final host = args[1] as SendPort;
  final requests = ReceivePort();
  host.send(requests.sendPort);

  QuotaService? service;
  Future<QuotaService> resolve() async => service ??=
      await DefaultQuotaService.create(paths: AppPaths(Directory(dataDir)));

  await for (final message in requests) {
    if (message is! Map) continue;
    final id = message['id'];
    final op = message['op']?.toString() ?? '';
    if (op == 'shutdown') {
      await service?.dispose();
      requests.close();
      return;
    }
    final rawArgs = message['args'];
    final callArgs = rawArgs is Map
        ? rawArgs.cast<String, Object?>()
        : const <String, Object?>{};
    // Aviso de início: o cliente só conta o timeout daqui em diante, então
    // esperar atrás de outra chamada não mata esta.
    host.send({'id': id, 'started': true});
    try {
      final core = await resolve();
      final data = await _dispatch(core, op, callArgs);
      host.send({'id': id, 'ok': true, 'data': data});
    } catch (error) {
      host.send({'id': id, 'ok': false, 'error': friendlyCoreError(error)});
    }
  }
}

Future<Map<String, dynamic>> _dispatch(
  QuotaService core,
  String op,
  Map<String, Object?> args,
) async {
  switch (op) {
    case 'summary':
      return {
        'envelope': (await core.snapshot()).toJson(),
        'config': (await core.getConfig()).toJson(),
      };
    case 'refresh':
      final provider = ProviderId.tryParse(args['provider']?.toString());
      return {
        'envelope': (await core.refresh(
          provider: provider,
          forceDetect: args['forceDetect'] == true,
        )).toJson(),
      };
    case 'detect':
      final detections = await core.detect();
      return {
        'detections': [for (final detection in detections) detection.toJson()],
      };
    case 'doctor':
      final checks = await core.doctor();
      return {
        'checks': [for (final check in checks) check.toJson()],
      };
    case 'history':
      final provider =
          ProviderId.tryParse(args['provider']?.toString()) ??
          ProviderId.opencode;
      final windowId = args['windowId']?.toString() ?? '';
      final hours = switch (args['hours']) {
        final int value => value,
        final num value => value.toInt(),
        _ => 24,
      };
      final summary = await core.history(
        provider: provider,
        windowId: windowId,
        window: Duration(hours: hours),
      );
      return {'history': summary.toJson()};
    case 'settings':
      return {'config': (await core.getConfig()).toJson()};
    case 'saveSettings':
      final raw = args['config'];
      if (raw is! Map) {
        throw const ApiException('Configuração inválida.');
      }
      final saved = await core.updateConfig(
        AppConfig.fromJson(raw.cast<String, dynamic>()),
      );
      return {'config': saved.toJson()};
    default:
      throw ApiException('Operação desconhecida: $op');
  }
}

/// Mensagem amigável (PT, acionável) para qualquer erro do core/isolate.
/// Exceções cruas nunca viram texto de tela: viram uma destas frases —
/// o tipo concreto fica só no log local de erros não tratados.
@visibleForTesting
String friendlyCoreError(Object error) {
  if (error is QdeckException) return error.message;
  if (error is ApiException) return error.message;
  if (error is SocketException) {
    return 'Sem conexão. Verifique a rede ou o proxy e tente novamente.';
  }
  if (error is HandshakeException || error is TlsException) {
    return 'Falha de TLS. Verifique proxy, certificado ou relógio do '
        'sistema e tente novamente.';
  }
  if (error is TimeoutException) {
    return 'Tempo esgotado ao falar com o core de quotas. '
        'Tente novamente.';
  }
  if (error is FileSystemException) {
    return 'Não foi possível acessar os dados locais. Verifique '
        'permissões e espaço em disco e tente novamente.';
  }
  if (error is FormatException) {
    return 'Resposta inesperada dos dados locais. Se persistir, '
        'rode qdeck doctor.';
  }
  return 'Falha inesperada no core de quotas. Tente novamente; '
      'se persistir, rode qdeck doctor.';
}
