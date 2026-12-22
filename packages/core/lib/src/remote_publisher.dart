/// Publica o resumo cifrado no relay (`docs/celular.md`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:quota_deck_models/quota_deck_models.dart';

import 'cache.dart' show chmodFile, uniqueTempFile;
import 'remote_codec.dart';

/// Guarda o pareamento e decide quando vale a pena enviar. Sem pareamento o
/// recurso está desligado e nada sai da máquina.
class RemotePublisher {
  RemotePublisher(
    this.file, {
    http.Client? client,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client(),
       _now = clock ?? DateTime.now;

  static const minInterval = Duration(seconds: 60);
  static const heartbeat = Duration(minutes: 60);

  /// `remote.json`: guarda a chave, por isso fica fora do `config.json`.
  final File file;
  final Duration timeout;
  final http.Client _client;
  final DateTime Function() _now;

  RemotePairing? _pairing;
  DateTime? _lastSentAt;
  DateTime? _lastAttemptAt;
  String? _lastSignature;
  String? _lastError;
  Future<void>? _sending;

  RemotePairing? get pairing => _pairing;
  bool get enabled => _pairing != null;
  DateTime? get lastSentAt => _lastSentAt;

  /// Mensagem curta para a tela; `null` quando o último envio deu certo.
  String? get lastError => _lastError;

  /// Arquivo ausente ou ilegível deixa o recurso desligado.
  Future<void> load() async {
    try {
      if (!await file.exists()) return;
      final json = jsonDecode(await file.readAsString()) as Map;
      _pairing = RemotePairing.parse(json['pairing'] as String);
    } catch (_) {
      _pairing = null;
    }
  }

  /// Liga o recurso ou troca o código: os aparelhos antigos param de receber.
  Future<void> pair({Uri? server}) async {
    final pairing = RemotePairing.generate(server: server);
    await file.parent.create(recursive: true);
    final tmp = uniqueTempFile(file);
    await tmp.writeAsString(
      jsonEncode({'pairing': pairing.toUri()}),
      flush: true,
    );
    await chmodFile(tmp);
    await tmp.rename(file.path);
    _reset(pairing);
  }

  Future<void> disable() async {
    if (await file.exists()) await file.delete();
    _reset(null);
  }

  void _reset(RemotePairing? pairing) {
    _pairing = pairing;
    _lastSentAt = null;
    _lastAttemptAt = null;
    _lastSignature = null;
    _lastError = null;
  }

  /// Envia se o conteúdo mudou ou o relay está perto de esquecer. Nunca
  /// lança: falha vira [lastError] e a próxima leitura tenta de novo.
  Future<void> publish(RemoteSnapshot snapshot) {
    return _sending ??= _publish(snapshot).whenComplete(() => _sending = null);
  }

  Future<void> _publish(RemoteSnapshot snapshot) async {
    final pairing = _pairing;
    if (pairing == null) return;
    final now = _now();
    final last = _lastAttemptAt;
    if (last != null && now.difference(last) < minInterval) return;
    final signature = snapshot.contentSignature;
    final sent = _lastSentAt;
    if (signature == _lastSignature &&
        sent != null &&
        now.difference(sent) < heartbeat) {
      return;
    }
    _lastAttemptAt = now;
    String? error;
    try {
      final response = await _client
          .post(
            pairing.server.resolve(pairing.topic),
            body: await encodeRemoteMessage(snapshot, pairing.key),
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        error = 'O servidor respondeu ${response.statusCode}.';
      }
    } catch (_) {
      error = 'Sem resposta do servidor.';
    }
    // O código pode ter sido trocado ou desligado durante o envio.
    if (!identical(pairing, _pairing)) return;
    _lastError = error;
    if (error == null) {
      _lastSentAt = now;
      _lastSignature = signature;
    }
  }

  void close() => _client.close();
}
