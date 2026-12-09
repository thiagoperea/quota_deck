import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late Directory temp;
  late File hub;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_antigravity_');
    final daemon = Directory('${temp.path}/.gemini/antigravity/daemon');
    await daemon.create(recursive: true);
    hub = File('${daemon.path}/hub_49195.json');
    await hub.writeAsString(
      jsonEncode({
        'pid': 1234,
        'httpPort': 49195,
        'httpsPort': 0,
        'lsVersion': '2.29.0',
        'csrfToken': 'csrf-test',
      }),
    );
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  ProviderContext context(http.Client client, {int killExit = 0}) =>
      ProviderContext(
        paths: AppPaths(temp),
        http: client,
        process: FakeProcessRunner(
          results: {
            'kill -0 1234': ProcessResultData(
              exitCode: killExit,
              stdout: '',
              stderr: '',
            ),
            'tasklist /FI PID eq 1234 /NH': ProcessResultData(
              exitCode: killExit,
              stdout: killExit == 0 ? '1234' : '',
              stderr: '',
            ),
          },
        ),
        env: {'HOME': temp.path},
        now: () => DateTime.utc(2026, 11, 8, 12),
        log: (_) {},
      );

  test('cancelamento durante o POST não entrega o resultado', () async {
    final fixture = File('test/fixtures/antigravity-quota-summary.json')
        .readAsStringSync();
    final gate = Completer<void>();
    var entered = false;
    final token = CancellationToken();
    final ctx = ProviderContext(
      paths: AppPaths(temp),
      http: MockClient((_) async {
        entered = true;
        await gate.future;
        return http.Response(fixture, 200);
      }),
      process: FakeProcessRunner(
        results: {
          'kill -0 1234': const ProcessResultData(
            exitCode: 0,
            stdout: '',
            stderr: '',
          ),
          'tasklist /FI PID eq 1234 /NH': const ProcessResultData(
            exitCode: 0,
            stdout: '1234',
            stderr: '',
          ),
        },
      ),
      env: {'HOME': temp.path},
      now: () => DateTime.utc(2026, 11, 8, 12),
      log: (_) {},
      cancellation: token,
    );

    final reading = const AntigravityProvider().read(ctx);
    for (var i = 0; i < 100 && !entered; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(entered, isTrue, reason: 'POST deve estar em andamento');

    token.cancel();
    gate.complete();
    // Mesmo com a resposta chegando depois, quem cancelou não recebe o dado
    // nem dispara a tentativa HTTPS.
    await expectLater(reading, throwsA(isA<TimeoutException>()));
  });

  test('reads grouped quota via local RPC', () async {
    final fixture = File('test/fixtures/antigravity-quota-summary.json')
        .readAsStringSync();
    final snapshot = await const AntigravityProvider().read(
      context(MockClient((_) async => http.Response(fixture, 200))),
    );

    expect(snapshot.provider, ProviderId.antigravity);
    expect(snapshot.windows, hasLength(5));
    expect(snapshot.windows.first.group, 'Gemini Models');
    // O fixture (gravado do servidor) ainda diz "Claude and GPT models";
    // o adapter normaliza para o nome atual do grupo.
    expect(
      snapshot.windows.firstWhere((w) => w.id == '3p-weekly').group,
      'Claude Models',
    );
    expect(snapshot.windows.first.usedPercent, closeTo(4.2, 0.1));
    expect(snapshot.confidence, Confidence.high);
  });

  test('accepts nested/oneof remaining and ignores disabled buckets', () async {
    final body = jsonEncode({
      'response': {
        'groups': [
          {
            'displayName': 'Gemini Models',
            'buckets': [
              {
                'bucketId': 'a',
                'window': '5h',
                'remaining': {'case': 'remainingFraction', 'value': 0.5},
                'resetTime': 1794163949,
              },
              {
                'bucketId': 'b',
                'window': 'weekly',
                'remaining': {'remainingFraction': 0.25},
                'resetTime': '2026-11-15T12:00:00Z',
              },
              {
                'bucketId': 'c',
                'window': 'weekly',
                'remainingFraction': 1,
                'disabled': true,
              },
            ],
          },
        ],
      },
    });
    final snapshot = await const AntigravityProvider().read(
      context(MockClient((_) async => http.Response(body, 200))),
    );
    expect(snapshot.windows, hasLength(2));
    expect(snapshot.windows[0].usedPercent, 50);
    expect(snapshot.windows[1].usedPercent, 75);
    expect(snapshot.windows[0].resetsAt, isNotNull);
  });

  test('hub sem nenhuma porta vira schemaChanged', () async {
    await hub.writeAsString(
      jsonEncode({
        'pid': 1234,
        'httpPort': 0,
        'httpsPort': 0,
        'lsVersion': '2.29.0',
        'csrfToken': 'csrf-test',
      }),
    );
    expect(
      () => const AntigravityProvider().read(
        context(MockClient((_) async => http.Response('{}', 200))),
      ),
      throwsA(
        isA<QdeckException>().having(
          (e) => e.code,
          'code',
          QdeckErrorCode.schemaChanged,
        ),
      ),
    );
  });

  test('bucket com fração não-finita é ignorado, não vira janela', () async {
    final body = jsonEncode({
      'response': {
        'groups': [
          {
            'displayName': 'Gemini Models',
            'buckets': [
              {
                'bucketId': 'ok',
                'window': '5h',
                'remainingFraction': 0.5,
                'resetTime': 1794163949,
              },
              {
                'bucketId': 'nan',
                'window': '5h',
                'remainingFraction': 'NaN',
                'resetTime': 1794163949,
              },
              {
                'bucketId': 'inf',
                'window': 'weekly',
                'remainingFraction': 'Infinity',
                'resetTime': 1794163949,
              },
            ],
          },
        ],
      },
    });
    final snapshot = await const AntigravityProvider().read(
      context(MockClient((_) async => http.Response(body, 200))),
    );
    expect(snapshot.windows, hasLength(1));
    expect(snapshot.windows.single.id, 'ok');
  });

  test(
    'HTTP falho cai para a HTTPS (handshake com servidor puro falha)',
    () async {
      // Socket cru na porta HTTPS: responde texto puro e fecha — o cliente
      // TLS falha no handshake na hora. É a prova de que a segunda porta foi
      // tentada (a primeira é MockClient que só lança SocketException).
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close());
      server.listen((socket) {
        socket.write('HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n');
        socket.close();
      });
      await hub.writeAsString(
        jsonEncode({
          'pid': 1234,
          'httpPort': 1,
          'httpsPort': server.port,
          'lsVersion': '2.29.0',
          'csrfToken': 'csrf-test',
        }),
      );
      expect(
        () => const AntigravityProvider().read(
          context(
            MockClient((_) async => throw const SocketException('refused')),
          ),
        ),
        throwsA(anyOf(isA<HandshakeException>(), isA<TlsException>())),
      );
    },
  );

  test('reports provider not running when pid is dead', () async {
    expect(
      () => const AntigravityProvider().read(
        context(MockClient((_) async => http.Response('{}', 200)), killExit: 1),
      ),
      throwsA(
        isA<QdeckException>().having(
          (e) => e.code,
          'code',
          QdeckErrorCode.providerNotRunning,
        ),
      ),
    );
  });
}
