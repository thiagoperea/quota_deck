import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quota_deck/src/desktop/single_instance.dart';
import 'package:quota_deck/src/desktop/window_mode.dart';

Future<int> _freePort() async {
  final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = probe.port;
  await probe.close();
  return port;
}

void main() {
  const fast = Duration(milliseconds: 500);

  test('segunda instância do mesmo usuário pede show e recebe ok', () async {
    final port = await _freePort();
    var shows = 0;
    final first = SingleInstance(
      port: port,
      userToken: 'u1',
      replyTimeout: fast,
      onShow: () async => shows++,
    );
    addTearDown(first.dispose);
    expect(await first.acquire(), isTrue);

    final second = SingleInstance(port: port, userToken: 'u1');
    expect(await second.acquire(), isFalse);
    expect(await second.notifyExisting(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(shows, 1);
  });

  test('--startup só confirma (ping) e não abre a janela', () async {
    final port = await _freePort();
    var shows = 0;
    final first = SingleInstance(
      port: port,
      userToken: 'u1',
      onShow: () async => shows++,
    );
    addTearDown(first.dispose);
    await first.acquire();

    final second = SingleInstance(port: port, userToken: 'u1');
    expect(await second.notifyExisting(show: false), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(shows, 0);
  });

  test('instância de outro usuário não é confundida com a nossa', () async {
    final port = await _freePort();
    var shows = 0;
    final other = SingleInstance(
      port: port,
      userToken: 'outro',
      replyTimeout: fast,
      onShow: () async => shows++,
    );
    addTearDown(other.dispose);
    await other.acquire();

    final mine = SingleInstance(
      port: port,
      userToken: 'eu',
      replyTimeout: fast,
    );
    expect(await mine.notifyExisting(), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(shows, 0);
  });

  test('porta ocupada por outro programa: não sai em silêncio', () async {
    final foreign = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(foreign.close);
    // Programa qualquer: aceita e responde lixo.
    foreign.listen((socket) {
      socket.write('HTTP/1.1 400 Bad Request\r\n\r\n');
      unawaited(socket.flush().then((_) => socket.destroy()));
    });
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    // Programa mudo: aceita e nunca responde.
    final held = <Socket>[];
    silent.listen(held.add);
    addTearDown(() {
      for (final socket in held) {
        socket.destroy();
      }
    });

    final a = SingleInstance(port: foreign.port, replyTimeout: fast);
    expect(await a.notifyExisting(), isFalse);

    final watch = Stopwatch()..start();
    final b = SingleInstance(port: silent.port, replyTimeout: fast);
    expect(await b.notifyExisting(), isFalse);
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('mensagem grande demais é descartada sem show', () async {
    final port = await _freePort();
    var shows = 0;
    final first = SingleInstance(
      port: port,
      userToken: 'u1',
      replyTimeout: fast,
      onShow: () async => shows++,
    );
    addTearDown(first.dispose);
    await first.acquire();

    final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
    final payload = 'qdeck:show:u1${'x' * 4096}\n';
    socket.add(utf8.encode(payload));
    await socket.flush();
    final reply = await utf8.decoder
        .bind(socket)
        .join()
        .timeout(const Duration(seconds: 3), onTimeout: () => '');
    socket.destroy();
    expect(reply, isNot(contains('quotadeck:ok')));
    expect(shows, 0);
  });

  test('token padrão é um hash estável (FNV-1a 64)', () {
    expect(SingleInstance.fnv1a64(''), 'cbf29ce484222325');
    expect(SingleInstance.fnv1a64('a'), 'af63dc4c8601ec8c');
    expect(
      SingleInstance.defaultUserToken(),
      SingleInstance.defaultUserToken(),
    );
    expect(
      SingleInstance.defaultUserToken(),
      matches(RegExp(r'^[0-9a-f]{16}$')),
    );
  });

  test('segunda instância reabre pelo mesmo caminho da bandeja', () {
    expect(
      mainWindowRestoreFor(miniMode: false, visible: true),
      MainWindowRestore.raise,
    );
    expect(
      mainWindowRestoreFor(miniMode: true, visible: true),
      MainWindowRestore.openCompact,
    );
    expect(
      mainWindowRestoreFor(miniMode: false, visible: false),
      MainWindowRestore.openCompact,
    );
  });
}
