import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

RemoteSnapshot _snapshot(double used) => RemoteSnapshot(
  generatedAt: DateTime.utc(2026, 12, 22),
  providers: [
    RemoteProvider(
      provider: 'claude',
      fetchedAt: DateTime.utc(2026, 12, 22),
      windows: [
        RemoteWindow(
          label: '5 horas',
          kind: WindowKind.session,
          usedPercent: used,
        ),
      ],
    ),
  ],
);

void main() {
  late Directory dir;
  late File file;
  late DateTime now;
  late List<http.Request> requests;
  late int status;

  RemotePublisher publisher() => RemotePublisher(
    file,
    clock: () => now,
    client: MockClient((request) async {
      requests.add(request);
      return http.Response('', status);
    }),
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('qdeck-remote');
    file = File('${dir.path}/remote.json');
    now = DateTime.utc(2026, 12, 22, 12);
    requests = [];
    status = 200;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void advance(Duration duration) => now = now.add(duration);

  test('desligado não envia nada', () async {
    final remote = publisher();
    await remote.load();
    await remote.publish(_snapshot(1));
    expect(requests, isEmpty);
  });

  test('envia cifrado para o tópico e o relay recebe o que decifra', () async {
    final remote = publisher();
    await remote.pair();
    await remote.publish(_snapshot(42));
    final pairing = remote.pairing!;
    expect(requests.single.url.toString(), endsWith('/${pairing.topic}'));
    final decoded = await decodeRemoteMessage(
      requests.single.body,
      pairing.key,
    );
    expect(decoded.providers.single.windows.single.usedPercent, 42);
    expect(remote.lastSentAt, now);
  });

  test('só repete quando muda ou passa o intervalo de reenvio', () async {
    final remote = publisher();
    await remote.pair();
    await remote.publish(_snapshot(1));
    advance(const Duration(seconds: 30));
    await remote.publish(_snapshot(2)); // mudou, mas cedo demais
    expect(requests, hasLength(1));
    advance(const Duration(minutes: 1));
    await remote.publish(_snapshot(1)); // igual ao enviado
    expect(requests, hasLength(1));
    await remote.publish(_snapshot(2));
    expect(requests, hasLength(2));
    advance(RemotePublisher.heartbeat);
    await remote.publish(_snapshot(2));
    expect(requests, hasLength(3));
  });

  test('falha vira mensagem e a leitura seguinte tenta de novo', () async {
    final remote = publisher();
    await remote.pair();
    status = 429;
    await remote.publish(_snapshot(1));
    expect(remote.lastError, contains('429'));
    expect(remote.lastSentAt, isNull);
    status = 200;
    advance(RemotePublisher.minInterval);
    await remote.publish(_snapshot(1));
    expect(remote.lastError, isNull);
    expect(requests, hasLength(2));
  });

  test('pareamento sobrevive ao reinício; desligar apaga a chave', () async {
    final first = publisher();
    await first.pair();
    final second = publisher();
    await second.load();
    expect(second.pairing!.topic, first.pairing!.topic);
    await second.pair();
    expect(second.pairing!.topic, isNot(first.pairing!.topic));
    await second.disable();
    expect(file.existsSync(), isFalse);
    expect(second.enabled, isFalse);
  });

  test('arquivo corrompido deixa desligado', () async {
    file.writeAsStringSync('não é json');
    final remote = publisher();
    await remote.load();
    expect(remote.enabled, isFalse);
  });
}
