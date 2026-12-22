/// Protocolo v1 do "Ver no celular" (`docs/celular.md`): o que o PC envia.
library;

import 'dart:convert';
import 'dart:math';

import 'models.dart';
import 'status.dart';

const remoteProtocolVersion = 1;

/// Mensagem de uma versão de protocolo que este código não entende.
class RemoteVersionException implements Exception {
  const RemoteVersionException(this.version);

  final Object? version;

  @override
  String toString() => 'RemoteVersionException: versão $version';
}

/// Resumo das quotas sem conta, plano, créditos nem mensagem de erro.
class RemoteSnapshot {
  const RemoteSnapshot({required this.generatedAt, required this.providers});

  /// Aplica o que o painel do PC aplica: provedores habilitados, ordem
  /// escolhida e janelas ocultas de fora.
  factory RemoteSnapshot.fromEnvelope(
    SnapshotEnvelope envelope,
    AppConfig config,
  ) {
    final results = envelope.results.where((result) {
      if (!config.isEnabled(result.provider)) return false;
      final surface = result.surface;
      return surface == null ||
          config.isSurfaceEnabled(result.provider, surface);
    }).toList();
    results.sort((a, b) {
      final byRank = config
          .providerRank(a.provider)
          .compareTo(config.providerRank(b.provider));
      if (byRank != 0) return byRank;
      return a.provider.displayName.toLowerCase().compareTo(
        b.provider.displayName.toLowerCase(),
      );
    });
    return RemoteSnapshot(
      generatedAt: envelope.generatedAt,
      providers: [
        for (final result in results)
          RemoteProvider(
            provider: result.provider.wireName,
            fetchedAt: result.fetchedAt,
            stale: result.stale,
            errorCode: result.errors.firstOrNull?.code,
            windows: [
              for (final window in sortWindowsForDisplay(
                result.windows.where(
                  (w) =>
                      config.visibilityFor(result.provider, w.id) !=
                      WindowVisibility.hidden,
                ),
              ))
                RemoteWindow(
                  label: window.label,
                  group: window.group,
                  kind: window.kind,
                  usedPercent: window.usedPercent,
                  resetsAt: window.resetsAt,
                ),
            ],
          ),
      ],
    );
  }

  factory RemoteSnapshot.fromJson(Map<String, dynamic> json) {
    if (json['v'] != remoteProtocolVersion) {
      throw RemoteVersionException(json['v']);
    }
    return RemoteSnapshot(
      generatedAt: _requireDate(json['at']),
      providers: [
        for (final item in json['providers'] as List<dynamic>)
          RemoteProvider.fromJson(item as Map<String, dynamic>),
      ],
    );
  }

  final DateTime generatedAt;
  final List<RemoteProvider> providers;

  Map<String, dynamic> toJson() => {
    'v': remoteProtocolVersion,
    'at': formatDate(generatedAt),
    'providers': [for (final provider in providers) provider.toJson()],
  };

  /// Muda só quando vale a pena publicar de novo: ignora os horários de
  /// leitura e o reset, que alguns provedores recalculam a cada consulta.
  String get contentSignature => jsonEncode([
    for (final p in providers)
      [
        p.provider,
        p.stale,
        p.errorCode,
        for (final w in p.windows) [w.group, w.label, w.usedPercent],
      ],
  ]);
}

class RemoteProvider {
  const RemoteProvider({
    required this.provider,
    required this.fetchedAt,
    this.stale = false,
    this.errorCode,
    this.windows = const [],
  });

  factory RemoteProvider.fromJson(Map<String, dynamic> json) => RemoteProvider(
    provider: json['p'] as String,
    fetchedAt: _requireDate(json['at']),
    stale: json['s'] == true,
    errorCode: json['e'] as String?,
    windows: [
      for (final item in json['w'] as List<dynamic>)
        RemoteWindow.fromJson(item as Map<String, dynamic>),
    ],
  );

  /// Texto, e não `ProviderId`: um provedor novo não quebra quem lê.
  final String provider;
  final DateTime fetchedAt;
  final bool stale;
  final String? errorCode;
  final List<RemoteWindow> windows;

  Map<String, dynamic> toJson() => {
    'p': provider,
    'at': formatDate(fetchedAt),
    's': stale,
    'e': errorCode,
    'w': [for (final window in windows) window.toJson()],
  };
}

class RemoteWindow {
  const RemoteWindow({
    required this.label,
    this.group,
    required this.kind,
    required this.usedPercent,
    this.resetsAt,
  });

  factory RemoteWindow.fromJson(Map<String, dynamic> json) => RemoteWindow(
    label: json['l'] as String,
    group: json['g'] as String?,
    kind: WindowKind.fromWire(json['k'] as String?),
    usedPercent: clampPercent((json['u'] as num).toDouble()),
    resetsAt: parseDate(json['r']),
  );

  final String label;
  final String? group;
  final WindowKind kind;
  final double usedPercent;
  final DateTime? resetsAt;

  Map<String, dynamic> toJson() => {
    'l': label,
    'g': group,
    'k': kind.wireName,
    'u': usedPercent,
    'r': formatDate(resetsAt),
  };
}

/// O que o QR code carrega.
class RemotePairing {
  const RemotePairing({
    required this.server,
    required this.topic,
    required this.key,
  });

  /// Tópico e chave novos, do gerador criptográfico do sistema.
  factory RemotePairing.generate({Uri? server, Random? random}) {
    final source = random ?? Random.secure();
    List<int> bytes(int length) => [
      for (var i = 0; i < length; i++) source.nextInt(256),
    ];
    final hex = [
      for (final byte in bytes(16)) byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    return RemotePairing(
      server: server ?? defaultServer,
      topic: 'qdeck-$hex',
      key: bytes(32),
    );
  }

  factory RemotePairing.parse(String text) {
    final uri = Uri.parse(text);
    if (uri.scheme != 'quotadeck' || uri.host != 'pair') {
      throw const FormatException('não é um código de pareamento');
    }
    final query = uri.queryParameters;
    if (query['v'] != '$remoteProtocolVersion') {
      throw RemoteVersionException(query['v']);
    }
    final server = Uri.tryParse(query['s'] ?? '');
    final topic = query['t'] ?? '';
    final key = base64Url.decode(base64Url.normalize(query['k'] ?? ''));
    if (server == null ||
        server.scheme != 'https' ||
        !_topicPattern.hasMatch(topic) ||
        key.length != 32) {
      throw const FormatException('código de pareamento incompleto');
    }
    return RemotePairing(server: server, topic: topic, key: key);
  }

  static final defaultServer = Uri.parse('https://quotadeck.duckdns.org');
  static final _topicPattern = RegExp(r'^qdeck-[0-9a-f]{32}$');

  final Uri server;
  final String topic;
  final List<int> key;

  String toUri() => Uri(
    scheme: 'quotadeck',
    host: 'pair',
    queryParameters: {
      'v': '$remoteProtocolVersion',
      's': '$server',
      't': topic,
      'k': base64Url.encode(key).replaceAll('=', ''),
    },
  ).toString();

  /// Sem a chave, para não vazar em log.
  @override
  String toString() => 'RemotePairing($server)';
}

DateTime _requireDate(Object? value) =>
    parseDate(value) ?? (throw const FormatException('data ausente'));
