import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path/path.dart' as p;
import 'package:quota_deck_models/quota_deck_models.dart';

import '../errors.dart';
import '../paths.dart';
import '../provider.dart';

class AntigravityProvider implements ProviderAdapter {
  const AntigravityProvider();

  @override
  ProviderId get id => ProviderId.antigravity;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) async {
    final hub = await _findHub(ctx);
    final home = ctx.env['HOME'] ?? ctx.env['USERPROFILE'] ?? '';
    final installedDir =
        Directory(
          p.join(ctx.env['LOCALAPPDATA'] ?? home, 'Programs', 'antigravity'),
        ).existsSync() ||
        Directory(p.join(home, 'Applications', 'Antigravity.app'))
            .existsSync() ||
        Directory('/Applications/Antigravity.app').existsSync() ||
        await ctx.discovery.which('antigravity') != null;
    final running = await ctx.discovery.isRunning(const [
      'antigravity',
      'language_server',
    ]);
    SurfaceState surface({
      required bool authenticated,
      String? reason,
      String? location,
    }) => SurfaceState(
      surface: ProviderSurface.desktop,
      installed: hub != null || installedDir || running,
      authenticated: authenticated,
      live: true,
      location: location,
      reason: reason,
      action: authenticated
          ? null
          : 'Abra o Antigravity, faça login e mantenha o app aberto.',
    );

    if (hub == null) {
      return DetectionResult.fromSurfaces(
        provider: id,
        surfaces: [
          surface(
            authenticated: false,
            reason: installedDir || running
                ? 'Antigravity instalado, sem daemon/hub ativo.'
                : 'Antigravity não encontrado.',
          ),
        ],
      );
    }
    final meta = _readHub(hub);
    if (meta == null) {
      return DetectionResult.fromSurfaces(
        provider: id,
        surfaces: [
          surface(
            authenticated: false,
            location: AppPaths.maskPath(hub.path, env: ctx.env),
            reason: 'hub do Antigravity ilegível.',
          ),
        ],
      );
    }
    final alive = await _pidAlive(ctx, meta.pid);
    return DetectionResult.fromSurfaces(
      provider: id,
      surfaces: [
        surface(
          authenticated: alive,
          location: AppPaths.maskPath(hub.path, env: ctx.env),
          reason: alive
              ? 'language_server/hub ativo.'
              : 'Antigravity não está em execução (pid ${meta.pid}).',
        ),
      ],
    );
  }

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async {
    final hub = await _findHub(ctx);
    if (hub == null) {
      final installed =
          await ctx.discovery.isRunning(const [
            'antigravity',
            'language_server',
          ]) ||
          Directory(
            p.join(
              ctx.env['LOCALAPPDATA'] ?? ctx.env['HOME'] ?? '',
              'Programs',
              'antigravity',
            ),
          ).existsSync();
      throw QdeckException(
        code: installed
            ? QdeckErrorCode.providerNotRunning
            : QdeckErrorCode.notInstalled,
        provider: id,
        message: installed
            ? 'Daemon do Antigravity não encontrado. Abra o Antigravity.'
            : 'Antigravity não encontrado nesta máquina.',
      );
    }
    final meta = _readHub(hub);
    if (meta == null) {
      throw QdeckException(
        code: QdeckErrorCode.schemaChanged,
        provider: id,
        message: 'hub do Antigravity ilegível.',
      );
    }
    if (!await _pidAlive(ctx, meta.pid)) {
      throw QdeckException(
        code: QdeckErrorCode.providerNotRunning,
        provider: id,
        message: 'Antigravity não está em execução. Abra o Antigravity.',
      );
    }
    if (meta.csrfToken.isEmpty || (meta.httpPort == 0 && meta.httpsPort == 0)) {
      throw QdeckException(
        code: QdeckErrorCode.schemaChanged,
        provider: id,
        message: 'hub do Antigravity sem porta/CSRF.',
      );
    }

    final response = await _postQuota(ctx, meta);
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw QdeckException(
        code: QdeckErrorCode.schemaChanged,
        provider: id,
        message: 'Resposta do Antigravity não é um objeto JSON.',
      );
    }

    final payload = decoded['response'] is Map<String, dynamic>
        ? decoded['response'] as Map<String, dynamic>
        : decoded;
    final groups = payload['groups'];
    if (groups is! List) {
      throw QdeckException(
        code: QdeckErrorCode.schemaChanged,
        provider: id,
        message: 'Resposta do Antigravity sem groups.',
      );
    }

    final windows = <QuotaWindow>[];
    for (final group in groups) {
      if (group is! Map) continue;
      final groupName = _displayGroupName(group['displayName']?.toString());
      final buckets = group['buckets'];
      if (buckets is! List) continue;
      for (final bucket in buckets) {
        if (bucket is! Map || bucket['disabled'] == true) continue;
        final remaining = _remainingFraction(bucket);
        if (remaining == null) continue;
        final used = clampPercent((1.0 - remaining) * 100.0);
        final window =
            bucket['window']?.toString() ??
            bucket['bucketId']?.toString() ??
            'unknown';
        final kind = switch (window) {
          '5h' => WindowKind.session,
          'weekly' => WindowKind.weekly,
          _ => WindowKind.unknown,
        };
        final quota = QuotaWindow(
          id: bucket['bucketId']?.toString() ?? window,
          label: labelForWindow(window, bucket['displayName']?.toString()),
          kind: kind,
          group: groupName,
          usedPercent: used,
          remainingPercent: clampPercent(remaining * 100.0),
          resetsAt: parseDate(bucket['resetTime']),
          status: statusForUsed(used),
          source: SourceKind.rpc,
        );
        windows.add(quota);
      }
    }
    _disambiguateIds(windows);

    if (windows.isEmpty) {
      throw QdeckException(
        code: QdeckErrorCode.schemaChanged,
        provider: id,
        message: 'Antigravity respondeu sem buckets de quota.',
      );
    }

    return ProviderSnapshot(
      provider: id,
      account: const AccountInfo(label: 'Antigravity'),
      windows: windows,
      source: 'antigravity-language-server',
      sourceId: 'antigravity-language-server',
      surface: ProviderSurface.desktop,
      fetchedAt: ctx.now(),
      confidence: Confidence.high,
    );
  }

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async {
    final checks = <DoctorCheck>[];
    final hub = await _findHub(ctx);
    checks.add(
      DoctorCheck(
        provider: id,
        id: 'hub',
        label: 'Daemon do Antigravity',
        status: hub == null ? DoctorStatus.fail : DoctorStatus.ok,
        message: hub == null
            ? 'hub_*.json não encontrado.'
            : 'Encontrado em ${AppPaths.maskPath(hub.path, env: ctx.env)}',
      ),
    );
    if (hub == null) return checks;

    final meta = _readHub(hub);
    checks.add(
      DoctorCheck(
        provider: id,
        id: 'pid',
        label: 'Processo',
        status: meta == null
            ? DoctorStatus.fail
            : await _pidAlive(ctx, meta.pid)
            ? DoctorStatus.ok
            : DoctorStatus.fail,
        message: meta == null
            ? 'hub ilegível.'
            : 'pid ${meta.pid}; http ${meta.httpPort}; https ${meta.httpsPort}',
      ),
    );
    checks.add(
      DoctorCheck(
        provider: id,
        id: 'csrf',
        label: 'CSRF local',
        status: meta != null && meta.csrfToken.isNotEmpty
            ? DoctorStatus.ok
            : DoctorStatus.fail,
        message: meta != null && meta.csrfToken.isNotEmpty
            ? 'presente (não exposto).'
            : 'ausente.',
      ),
    );
    return checks;
  }

  /// Ids únicos entre grupos: o mesmo `bucketId` (ex.: `5h`) em dois grupos
  /// colidia no cache/histórico/visibilidade. Só os ids repetidos ganham o
  /// prefixo do grupo; os que já eram únicos ficam estáveis.
  static void _disambiguateIds(List<QuotaWindow> windows) {
    final counts = <String, int>{};
    for (final window in windows) {
      counts[window.id] = (counts[window.id] ?? 0) + 1;
    }
    if (!counts.values.any((count) => count > 1)) return;
    final used = <String>{};
    for (var i = 0; i < windows.length; i++) {
      final window = windows[i];
      if ((counts[window.id] ?? 0) < 2) {
        used.add(window.id);
        continue;
      }
      final slug = (window.group ?? 'grupo')
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      var id = '${slug.isEmpty ? 'grupo' : slug}:${window.id}';
      var n = 2;
      while (!used.add(id)) {
        id = '${slug.isEmpty ? 'grupo' : slug}:${window.id}-${n++}';
      }
      windows[i] = QuotaWindow(
        id: id,
        label: window.label,
        kind: window.kind,
        group: window.group,
        usedPercent: window.usedPercent,
        remainingPercent: window.remainingPercent,
        resetsAt: window.resetsAt,
        status: window.status,
        source: window.source,
      );
    }
  }

  Future<File?> _findHub(ProviderContext ctx) async {
    final dir = AppPaths.antigravityDaemonDir(env: ctx.env);
    if (!dir.existsSync()) return null;
    // O daemon apaga/reescreve hubs a qualquer momento: arquivo que some
    // entre o list e o stat é ignorado em vez de derrubar a leitura.
    final dated = <(File, DateTime)>[];
    try {
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        if (!p.basename(entity.path).startsWith('hub_')) continue;
        try {
          dated.add((entity, entity.lastModifiedSync()));
        } on FileSystemException {
          continue;
        }
      }
    } on FileSystemException {
      return null;
    }
    if (dated.isEmpty) return null;
    dated.sort((a, b) => b.$2.compareTo(a.$2));
    // Prefere o hub mais recente cujo language_server realmente está vivo.
    // Uma única listagem de processos serve para todos os hubs.
    for (final (file, _) in dated) {
      final meta = _readHub(file);
      if (meta == null) continue;
      if (await _pidAlive(ctx, meta.pid)) return file;
    }
    return dated.first.$1;
  }

  _AntigravityHub? _readHub(File file) {
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return null;
      return _AntigravityHub(
        pid: asIntOrNull(decoded['pid']) ?? 0,
        httpPort: asIntOrNull(decoded['httpPort']) ?? 0,
        httpsPort: asIntOrNull(decoded['httpsPort']) ?? 0,
        csrfToken: decoded['csrfToken']?.toString() ?? '',
        version: decoded['lsVersion']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> _pidAlive(ProviderContext ctx, int pid) async {
    if (pid <= 0) return false;
    // Uma listagem compartilhada (TTL curto) em vez de um tasklist por hub;
    // confere também o nome, já que o PID pode ter sido reaproveitado.
    final alive = await ctx.discovery.isPidAlive(
      pid,
      expectedNames: const ['language_server', 'antigravity'],
    );
    if (alive != null) return alive;
    // Listagem indisponível: sonda só este PID.
    try {
      if (Platform.isWindows) {
        final result = await ctx.process.run('tasklist', [
          '/FI',
          'PID eq $pid',
          '/NH',
        ], timeout: const Duration(seconds: 5));
        return result.ok && result.stdout.contains('$pid');
      }
      final result = await ctx.process.run('kill', [
        '-0',
        '$pid',
      ], timeout: const Duration(seconds: 3));
      return result.ok;
    } catch (_) {
      return false;
    }
  }

  Future<http.Response> _postQuota(
    ProviderContext ctx,
    _AntigravityHub meta,
  ) async {
    final body = jsonEncode(const <String, dynamic>{});
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Connect-Protocol-Version': '1',
      'x-codeium-csrf-token': meta.csrfToken,
    };
    final path =
        '/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary';

    if (meta.httpPort > 0) {
      try {
        final response = await ctx.http
            .post(
              Uri.parse('http://127.0.0.1:${meta.httpPort}$path'),
              headers: headers,
              body: body,
            )
            .timeout(ctx.stepTimeout(StepTimeouts.localRpc));
        ctx.cancellation.throwIfCancelled();
        _checkStatus(response, meta);
        return response;
      } catch (e) {
        if (e is QdeckException) rethrow;
        // Cancelado durante a tentativa: não abre a segunda porta.
        ctx.cancellation.throwIfCancelled();
        ctx.log(
          'Antigravity: HTTP local falhou (${e.runtimeType}); tentando HTTPS.',
        );
      }
    }

    if (meta.httpsPort > 0) {
      final io = HttpClient()
        ..badCertificateCallback = (cert, host, port) =>
            host == '127.0.0.1' || host == 'localhost';
      final client = IOClient(io);
      ctx.cancellation.onCancel(client.close);
      try {
        final response = await client
            .post(
              Uri.parse('https://127.0.0.1:${meta.httpsPort}$path'),
              headers: headers,
              body: body,
            )
            .timeout(ctx.stepTimeout(StepTimeouts.localRpc));
        _checkStatus(response, meta);
        return response;
      } finally {
        client.close();
      }
    }

    throw QdeckException(
      code: QdeckErrorCode.providerNotRunning,
      provider: id,
      message: 'Antigravity sem porta HTTP/HTTPS disponível.',
    );
  }

  void _checkStatus(http.Response response, _AntigravityHub meta) {
    if (response.statusCode == 404) {
      throw QdeckException(
        code: QdeckErrorCode.schemaChanged,
        provider: id,
        message:
            'RPC do Antigravity não encontrado (versão ${meta.version ?? '?'}).',
      );
    }
    final httpError = httpStatusException(
      statusCode: response.statusCode,
      provider: id,
      authExpiredMessage:
          'Antigravity rejeitou o CSRF local. Abra o app novamente.',
      rateLimitMessage: 'Rate limit no RPC local do Antigravity.',
      networkMessage: (status) => 'Antigravity respondeu HTTP $status.',
      headers: response.headers,
    );
    if (httpError != null) throw httpError;
  }

  /// O servidor ainda rotula o grupo como "Claude and GPT models", mas
  /// hoje ele só tem modelos Claude (GPT-OSS saiu) — exibir o nome atual.
  static String? _displayGroupName(String? name) => switch (name) {
    'Claude and GPT models' => 'Claude Models',
    _ => name,
  };

  double? _remainingFraction(Map bucket) {
    dynamic value = bucket['remainingFraction'];
    if (value == null) {
      final remaining = bucket['remaining'];
      if (remaining is Map) {
        value = remaining['remainingFraction'];
        if (value == null && remaining['case'] == 'remainingFraction') {
          value = remaining['value'];
        }
      }
    }
    // NaN/Infinity não são fração: virariam janela fantasma em 0%/100% em
    // vez de serem ignorados como o bucket sem valor.
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    if (parsed == null || !parsed.isFinite) return null;
    return parsed.clamp(0.0, 1.0).toDouble();
  }
}

class _AntigravityHub {
  final int pid;
  final int httpPort;
  final int httpsPort;
  final String csrfToken;
  final String? version;

  const _AntigravityHub({
    required this.pid,
    required this.httpPort,
    required this.httpsPort,
    required this.csrfToken,
    this.version,
  });
}
