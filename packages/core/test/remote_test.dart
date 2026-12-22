import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

/// Vetor gerado fora do Dart (Node); o app Android lê o mesmo arquivo.
final _vector = jsonDecode(
  File('test/fixtures/remote-v1.json').readAsStringSync(),
) as Map<String, dynamic>;

final _key = base64Url.decode(base64Url.normalize(_vector['key'] as String));

QuotaWindow _window(String id, WindowKind kind, {String? group}) => QuotaWindow(
  id: id,
  label: id,
  kind: kind,
  group: group,
  usedPercent: 10,
  remainingPercent: 90,
  status: QuotaStatus.ok,
  source: SourceKind.api,
);

ProviderSnapshot _provider(ProviderId id, List<QuotaWindow> windows) =>
    ProviderSnapshot(
      provider: id,
      account: const AccountInfo(label: 'conta', maskedEmail: 'a***@x.com'),
      windows: windows,
      source: 'teste',
      fetchedAt: DateTime.utc(2026, 12, 22, 12),
    );

SnapshotEnvelope _envelope(List<ProviderSnapshot> results) => SnapshotEnvelope(
  generatedAt: DateTime.utc(2026, 12, 22, 12, 1),
  results: results,
);

void main() {
  test('lê o vetor fixo do protocolo v1', () async {
    final snapshot = await decodeRemoteMessage(
      _vector['message'] as String,
      _key,
    );
    expect(snapshot.toJson(), _vector['payload']);
  });

  test('cifra e decifra, com IV novo a cada envio', () async {
    final snapshot = RemoteSnapshot.fromJson(
      _vector['payload'] as Map<String, dynamic>,
    );
    final first = await encodeRemoteMessage(snapshot, _key);
    final second = await encodeRemoteMessage(snapshot, _key);
    expect(first, isNot(second));
    expect(first, isNot(contains('=')));
    final decoded = await decodeRemoteMessage(first, _key);
    expect(decoded.toJson(), _vector['payload']);
  });

  test('chave errada não decifra', () {
    expect(
      decodeRemoteMessage(
        _vector['message'] as String,
        RemotePairing.generate().key,
      ),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test('versão desconhecida é recusada', () {
    expect(
      () => RemoteSnapshot.fromJson({'v': 2}),
      throwsA(isA<RemoteVersionException>()),
    );
  });

  test('segue a ordem do painel e deixa janela oculta de fora', () {
    const config = AppConfig(
      providerOrder: ['codex', 'claude'],
      windowVisibility: {'claude|monthly': WindowVisibility.hidden},
      providers: {'opencode': false},
    );
    final snapshot = RemoteSnapshot.fromEnvelope(
      _envelope([
        _provider(ProviderId.claude, [
          _window('weekly', WindowKind.weekly),
          _window('monthly', WindowKind.monthly),
          _window('session', WindowKind.session),
        ]),
        _provider(ProviderId.opencode, []),
        _provider(ProviderId.codex, []),
      ]),
      config,
    );
    expect(snapshot.providers.map((p) => p.provider), ['codex', 'claude']);
    expect(snapshot.providers.last.windows.map((w) => w.label), [
      'session',
      'weekly',
    ]);
  });

  test('conta e e-mail não entram na mensagem', () {
    final json = jsonEncode(
      RemoteSnapshot.fromEnvelope(
        _envelope([_provider(ProviderId.claude, [])]),
        const AppConfig(providers: {}),
      ).toJson(),
    );
    expect(json, isNot(contains('conta')));
    expect(json, isNot(contains('@')));
  });

  group('pareamento', () {
    test('vai e volta pelo link, sem expor a chave no toString', () {
      final pairing = RemotePairing.generate();
      final parsed = RemotePairing.parse(pairing.toUri());
      expect(parsed.server, RemotePairing.defaultServer);
      expect(parsed.topic, pairing.topic);
      expect(parsed.key, pairing.key);
      expect('$pairing', isNot(contains(pairing.topic)));
    });

    test('recusa servidor sem HTTPS e link de outra coisa', () {
      final insecure = RemotePairing.generate(
        server: Uri.parse('http://exemplo.test'),
      );
      expect(
        () => RemotePairing.parse(insecure.toUri()),
        throwsFormatException,
      );
      expect(
        () => RemotePairing.parse('https://exemplo.test'),
        throwsFormatException,
      );
    });
  });
}
