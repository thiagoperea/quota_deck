/// Cifra da mensagem do protocolo v1:
/// `base64url(iv[12] ‖ AES-256-GCM(gzip(JSON)) ‖ tag[16])`, sem padding.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

/// Limite de mensagem do relay; acima disso o ntfy trata como anexo.
const remoteMessageLimit = 4096;

final _algorithm = AesGcm.with256bits();

Future<String> encodeRemoteMessage(
  RemoteSnapshot snapshot,
  List<int> key,
) async {
  final box = await _algorithm.encrypt(
    gzip.encode(utf8.encode(jsonEncode(snapshot.toJson()))),
    secretKey: SecretKey(key),
  );
  final message = base64Url.encode(box.concatenation()).replaceAll('=', '');
  if (message.length > remoteMessageLimit) {
    throw StateError('mensagem remota com ${message.length} bytes');
  }
  return message;
}

/// Lança [SecretBoxAuthenticationError] com chave errada ou mensagem alterada.
Future<RemoteSnapshot> decodeRemoteMessage(
  String message,
  List<int> key,
) async {
  final box = SecretBox.fromConcatenation(
    base64Url.decode(base64Url.normalize(message)),
    nonceLength: 12,
    macLength: 16,
  );
  final clear = await _algorithm.decrypt(box, secretKey: SecretKey(key));
  return RemoteSnapshot.fromJson(
    jsonDecode(utf8.decode(gzip.decode(clear))) as Map<String, dynamic>,
  );
}
