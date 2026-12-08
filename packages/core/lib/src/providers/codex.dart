import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:quota_deck_models/quota_deck_models.dart';

import '../errors.dart';
import '../paths.dart';
import '../provider.dart';

class CodexProvider implements ProviderAdapter {
  const CodexProvider();

  @override
  ProviderId get id => ProviderId.codex;

  @override
  Future<DetectionResult> detect(ProviderContext ctx) async {
    final auth = AppPaths.codexAuth(env: ctx.env);
    final hasAuth = await auth.exists();
    final binary = await _binaryPath(ctx);
    // Só o app (GUI) conta como Desktop: a CLI e o nosso próprio app-server
    // também se chamam `codex`.
    final running = await ctx.discovery.isDesktopRunning(const ['codex']);
    final desktopDir = _desktopDir(ctx);
    final appBundle = await ctx.discovery.hasAppBundle(const [
      'Codex',
      'OpenAI Codex',
    ]);
    // No Windows/Linux o diretório do app conta como instalação (mesma regra
    // do Claude Desktop): sem isso, app fechado + CLI fora do PATH virava
    // "não instalado" mesmo com auth.json válido e o fallback wham viável.
    final desktopInstalled =
        appBundle || running || (!Platform.isMacOS && desktopDir != null);
    return DetectionResult.fromSurfaces(
      provider: id,
      surfaces: [
        SurfaceState(
          surface: ProviderSurface.desktop,
          installed: desktopInstalled,
          authenticated: hasAuth,
          live: true,
          location: running
              ? 'processo codex'
              : (desktopInstalled && desktopDir != null
                    ? AppPaths.maskPath(desktopDir, env: ctx.env)
                    : null),
          reason: hasAuth
              ? 'Sessão em auth.json compartilhada com o app desktop.'
              : desktopInstalled
              ? 'Codex Desktop detectado, sem auth.json.'
              : 'Codex Desktop não instalado.',
          action: hasAuth ? null : 'Abra o Codex e faça login.',
        ),
        SurfaceState(
          surface: ProviderSurface.cli,
          installed: binary != null,
          authenticated: hasAuth,
          live: true,
          location: binary == null
              ? null
              : AppPaths.maskPath(binary, env: ctx.env),
          reason: hasAuth
              ? 'CLI usa o mesmo auth.json.'
              : 'CLI detectada; auth.json ausente (pode estar no keyring).',
          action: hasAuth ? null : 'Rode codex no terminal e faça login.',
        ),
      ],
    );
  }

  String? _desktopDir(ProviderContext ctx) {
    final home = ctx.env['HOME'] ?? ctx.env['USERPROFILE'] ?? '';
    final candidates = <String>[
      if ((ctx.env['LOCALAPPDATA'] ?? '').isNotEmpty)
        p.join(ctx.env['LOCALAPPDATA']!, 'OpenAI', 'Codex'),
      if (home.isNotEmpty)
        p.join(home, 'Library', 'Application Support', 'Codex'),
      if (home.isNotEmpty) p.join(home, '.config', 'Codex'),
    ];
    for (final candidate in candidates) {
      if (Directory(candidate).existsSync()) return candidate;
    }
    return null;
  }

  Future<ProviderSurface> _surfaceOf(ProviderContext ctx) async {
    final bundle = await ctx.discovery.hasAppBundle(const [
      'Codex',
      'OpenAI Codex',
    ]);
    if (bundle || await ctx.discovery.isDesktopRunning(const ['codex'])) {
      return ProviderSurface.desktop;
    }
    return ProviderSurface.cli;
  }

  @override
  Future<ProviderSnapshot> read(ProviderContext ctx) async {
    final binary = await _binaryPath(ctx);
    if (binary != null) {
      try {
        return await _readAppServer(ctx, binary);
      } on QdeckException catch (e) {
        ctx.log(
          'Codex app-server indisponível (${e.code.wireName}); usando fallback.',
        );
      } catch (e) {
        ctx.log('Codex app-server falhou (${e.runtimeType}); usando fallback.');
      }
    }
    // Quem desistiu (timeout externo) não ganha um fallback: era o caminho
    // que mantinha trabalho vivo depois do abandono.
    ctx.cancellation.throwIfCancelled();
    return _readWham(ctx);
  }

  @override
  Future<List<DoctorCheck>> doctor(ProviderContext ctx) async {
    final checks = <DoctorCheck>[];
    final authFile = AppPaths.codexAuth(env: ctx.env);
    final exists = await authFile.exists();
    checks.add(
      DoctorCheck(
        provider: id,
        id: 'auth',
        label: 'auth.json',
        status: exists ? DoctorStatus.ok : DoctorStatus.warn,
        message: exists
            ? 'Encontrado em ${AppPaths.maskPath(authFile.path, env: ctx.env)}'
            : 'Não encontrado (pode estar no keyring).',
      ),
    );
    final read = await _readAuth(ctx);
    final auth = read.auth;
    checks.add(
      DoctorCheck(
        provider: id,
        id: 'auth-mode',
        label: 'Modo de autenticação',
        status: read.unreadable
            ? DoctorStatus.fail
            : auth == null
            ? DoctorStatus.warn
            : auth.mode == 'chatgpt'
            ? DoctorStatus.ok
            : DoctorStatus.warn,
        message: read.unreadable
            ? 'auth.json ilegível (JSON inválido ou sem objeto). Refaça o login no Codex.'
            : auth == null
            ? 'Sem auth.json legível.'
            : 'auth_mode=${auth.mode}; tokens=${auth.token != null ? 'presentes' : 'ausentes'}; last_refresh=${auth.lastRefresh ?? 'n/a'}',
      ),
    );
    final binary = await _binaryAvailable(ctx);
    checks.add(
      DoctorCheck(
        provider: id,
        id: 'binary',
        label: 'Binário codex',
        status: binary ? DoctorStatus.ok : DoctorStatus.warn,
        message: binary
            ? 'Disponível; app-server será tentado primeiro.'
            : 'Não encontrado; usando wham/usage.',
      ),
    );
    return checks;
  }

  Future<bool> _binaryAvailable(ProviderContext ctx) async =>
      await _binaryPath(ctx) != null;

  Future<String?> _binaryPath(ProviderContext ctx) async =>
      await ctx.discovery.firstBinary(const ['codex', 'codex.cmd']) ??
      _bundledBinary(ctx);

  /// `codex.exe` embutido no Codex Desktop (Windows), fora do PATH:
  /// `%LOCALAPPDATA%\OpenAI\Codex\bin\<hash-de-versão>\codex.exe`. Quando há
  /// mais de uma versão, vale a mais recente.
  String? _bundledBinary(ProviderContext ctx) {
    final localAppData = ctx.env['LOCALAPPDATA'] ?? '';
    if (localAppData.isEmpty) return null;
    final roots = [
      p.join(localAppData, 'OpenAI', 'Codex', 'bin'),
      p.join(localAppData, 'Programs', 'OpenAI', 'Codex', 'bin'),
    ];
    final names = Platform.isWindows
        ? const ['codex.exe', 'codex.cmd', 'codex']
        : const ['codex'];
    String? best;
    DateTime? bestAt;
    for (final root in roots) {
      final rootDir = Directory(root);
      if (!rootDir.existsSync()) continue;
      final dirs = <Directory>[rootDir];
      try {
        for (final entry in rootDir.listSync(followLinks: false)) {
          if (entry is Directory) dirs.add(entry);
        }
      } catch (_) {
        continue;
      }
      for (final dir in dirs) {
        for (final name in names) {
          final file = File(p.join(dir.path, name));
          if (!file.existsSync()) continue;
          final modified = file.statSync().modified;
          if (bestAt == null || modified.isAfter(bestAt)) {
            best = file.path;
            bestAt = modified;
          }
        }
      }
    }
    return best;
  }

  /// Comando para iniciar o binário resolvido. No Windows, `.cmd`/`.bat` só
  /// rodam via `cmd /c`; `.exe` (ou caminho sem extensão em Unix) roda direto.
  static (String, List<String>) launchCommand(
    String binary,
    List<String> args, {
    bool? windows,
  }) {
    final lower = binary.toLowerCase();
    if ((windows ?? Platform.isWindows) &&
        (lower.endsWith('.cmd') || lower.endsWith('.bat'))) {
      return ('cmd', ['/c', binary, ...args]);
    }
    return (binary, args);
  }

  Future<_AuthRead> _readAuth(ProviderContext ctx) async {
    final file = AppPaths.codexAuth(env: ctx.env);
    if (!await file.exists()) return const _AuthRead.missing();
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return const _AuthRead.unreadable();
      final tokens = raw['tokens'];
      final token = tokens is Map ? tokens['access_token']?.toString() : null;
      final accountId = tokens is Map ? tokens['account_id']?.toString() : null;
      final email = tokens is Map
          ? tokens['email']?.toString()
          : raw['email']?.toString();
      return _AuthRead.ok(
        _CodexAuth(
          mode: (raw['auth_mode'] ?? 'unknown').toString(),
          token: token,
          accountId: accountId,
          email: email,
          lastRefresh: raw['last_refresh']?.toString(),
        ),
      );
    } on FileSystemException catch (e) {
      ctx.log('Codex: auth.json ilegível (${e.runtimeType}).');
      return const _AuthRead.unreadable();
    } catch (e) {
      ctx.log('Codex: auth.json ilegível (${e.runtimeType}).');
      return const _AuthRead.unreadable();
    }
  }

  Future<ProviderSnapshot> _readWham(ProviderContext ctx) async {
    final read = await _readAuth(ctx);
    if (read.unreadable) {
      throw QdeckException(
        code: QdeckErrorCode.credentialUnreadable,
        provider: id,
        message:
            'auth.json do Codex existe mas não pôde ser lido. '
            'Abra o Codex e faça login novamente.',
      );
    }
    final auth = read.auth;
    if (auth == null || auth.token == null || auth.token!.isEmpty) {
      final installed =
          await _binaryAvailable(ctx) ||
          await ctx.discovery.hasAppBundle(const ['Codex', 'OpenAI Codex']) ||
          await ctx.discovery.isRunning(const ['codex']);
      throw QdeckException(
        code: installed
            ? QdeckErrorCode.authMissing
            : QdeckErrorCode.notInstalled,
        provider: id,
        message: installed
            ? 'Codex sem auth.json/keyring com access_token. Abra o Codex para autenticar.'
            : 'Codex não encontrado nesta máquina.',
      );
    }
    if (auth.mode == 'apikey') {
      throw QdeckException(
        code: QdeckErrorCode.apiKeyMode,
        provider: id,
        message:
            'Codex em auth_mode=apikey; limites de assinatura não disponíveis.',
      );
    }

    final headers = <String, String>{
      'Authorization': 'Bearer ${auth.token}',
      'Accept': 'application/json',
      'User-Agent': 'codex-cli',
    };
    if (auth.accountId != null && auth.accountId!.isNotEmpty) {
      headers['chatgpt-account-id'] = auth.accountId!;
    }

    final response = await ctx.http
        .get(
          Uri.parse('https://chatgpt.com/backend-api/wham/usage'),
          headers: headers,
        )
        .timeout(ctx.stepTimeout(StepTimeouts.http));

    final httpError = httpStatusException(
      statusCode: response.statusCode,
      provider: id,
      authExpiredMessage:
          'Codex retornou 401. Abra o Codex para renovar o login.',
      rateLimitMessage: 'Rate limit no endpoint de uso do Codex.',
      networkMessage: (status) => 'Codex respondeu HTTP $status.',
      headers: response.headers,
    );
    if (httpError != null) throw httpError;

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw QdeckException(
        code: QdeckErrorCode.schemaChanged,
        provider: id,
        message: 'Resposta do Codex não é um objeto JSON.',
      );
    }
    final rateLimit = decoded['rate_limit'];
    if (rateLimit is! Map) {
      throw QdeckException(
        code: QdeckErrorCode.schemaChanged,
        provider: id,
        message: 'Resposta do Codex sem rate_limit.',
      );
    }

    final windows = <QuotaWindow>[];
    final limitReached =
        rateLimit['limit_reached'] == true || rateLimit['allowed'] == false;
    for (final key in const ['primary_window', 'secondary_window']) {
      final item = rateLimit[key];
      if (item is! Map) continue;
      final usedRaw = asDoubleOrNull(item['used_percent']);
      if (usedRaw == null) continue;
      final used = clampPercent(usedRaw);
      final seconds = asIntOrNull(item['limit_window_seconds']) ?? 0;
      final duration = seconds > 0 ? durationLabel(seconds) : null;
      final windowId = switch (seconds) {
        18000 => 'primary-5h',
        604800 => 'secondary-7d',
        _ => duration == null ? key : '$key-$duration',
      };
      windows.add(
        QuotaWindow(
          id: windowId,
          label: switch (seconds) {
            18000 => '5 horas',
            604800 => 'Semanal (7d)',
            _ => duration == null ? key : 'Janela de $duration',
          },
          kind: kindForWindow(windowId, durationSeconds: seconds),
          usedPercent: used,
          remainingPercent: clampPercent(100 - used),
          resetsAt: parseDate(item['reset_at']),
          status: statusForUsed(used),
          source: SourceKind.api,
        ),
      );
    }
    if (windows.isEmpty) {
      throw QdeckException(
        code: QdeckErrorCode.schemaChanged,
        provider: id,
        message: 'Codex respondeu sem janelas de rate limit.',
      );
    }
    if (limitReached) {
      markLimitedWindow(
        windows,
        reachedType: decoded['rate_limit_reached_type']?.toString(),
      );
    }

    final credits = decoded['credits'];
    final resetCredits = decoded['rate_limit_reset_credits'];
    CreditsInfo? creditsInfo;
    if (credits is Map) {
      final resetCount = resetCredits is Map
          ? asIntOrNull(resetCredits['available_count'])
          : null;
      creditsInfo = CreditsInfo(
        hasCredits: credits['has_credits'] == true,
        unlimited: credits['unlimited'] == true,
        balance: asDoubleOrNull(credits['balance']),
        note: resetCount == null ? null : '$resetCount créditos de reset',
      );
    }

    final rawEmail = decoded['email']?.toString();
    final email = rawEmail != null && rawEmail.contains('@')
        ? rawEmail
        : auth.email;
    return ProviderSnapshot(
      provider: id,
      account: AccountInfo(
        label: 'Codex',
        plan: decoded['plan_type']?.toString(),
        maskedEmail: maskEmail(email),
      ),
      windows: windows,
      credits: creditsInfo,
      source: 'codex-wham-usage',
      sourceId: 'codex-wham-usage',
      surface: await _surfaceOf(ctx),
      fetchedAt: ctx.now(),
      confidence: Confidence.medium,
    );
  }

  Future<ProviderSnapshot> _readAppServer(
    ProviderContext ctx,
    String binary,
  ) async {
    final (executable, args) = launchCommand(binary, const ['app-server']);
    final session = await ctx.process.start(executable, args);
    try {
      final completer = Completer<Map<String, dynamic>>();
      late StreamSubscription<String> sub;
      sub = session.stdoutLines.listen((line) {
        try {
          final decoded = jsonDecode(line);
          if (decoded is Map<String, dynamic> && decoded['id'] == 1) {
            if (!completer.isCompleted) completer.complete(decoded);
          }
        } catch (_) {}
      });

      // Cancelamento (timeout externo do serviço): derruba a sessão na hora
      // e acorda quem espera a resposta, em vez de esperar o timeout da etapa
      // com o processo vivo.
      ctx.cancellation.onCancel(() {
        if (!completer.isCompleted) {
          completer.completeError(
            TimeoutException('Codex app-server cancelado.'),
          );
        }
        unawaited(sub.cancel());
        unawaited(session.close());
      });

      session.writeLine(
        jsonEncode({
          'method': 'initialize',
          'id': 0,
          'params': {
            'clientInfo': {
              'name': 'quotadeck',
              'title': 'QuotaDeck',
              'version': '0.1.0',
            },
          },
        }),
      );
      session.writeLine(jsonEncode({'method': 'initialized', 'params': {}}));
      session.writeLine(
        jsonEncode({'method': 'account/rateLimits/read', 'id': 1}),
      );

      Map<String, dynamic> response;
      final wait = ctx.stepTimeout(StepTimeouts.appServer);
      try {
        response = await completer.future.timeout(wait);
      } on TimeoutException {
        throw QdeckException(
          code: QdeckErrorCode.network,
          provider: id,
          message: 'Codex app-server não respondeu em ${wait.inSeconds}s.',
        );
      } finally {
        await sub.cancel();
      }

      final result = response['result'];
      if (result is! Map) {
        throw QdeckException(
          code: QdeckErrorCode.schemaChanged,
          provider: id,
          message: 'Codex app-server respondeu sem result.',
        );
      }
      Map? rateLimits;
      if (result['rateLimits'] is Map) {
        rateLimits = result['rateLimits'] as Map;
      } else if (result['rateLimitsByLimitId'] is Map) {
        final byId = result['rateLimitsByLimitId'] as Map;
        if (byId['codex'] is Map) rateLimits = byId['codex'] as Map;
      }
      if (rateLimits == null) {
        throw QdeckException(
          code: QdeckErrorCode.schemaChanged,
          provider: id,
          message: 'Codex app-server respondeu sem rateLimits.',
        );
      }

      final windows = <QuotaWindow>[];
      for (final key in const ['primary', 'secondary']) {
        final item = rateLimits[key];
        if (item is! Map) continue;
        final usedRaw = asDoubleOrNull(item['usedPercent']);
        if (usedRaw == null) continue;
        final used = clampPercent(usedRaw);
        final mins = asIntOrNull(item['windowDurationMins']) ?? 0;
        final seconds = mins > 0 ? mins * 60 : 0;
        // Sem duração conhecida: id/rótulo pela chave (igual ao wham), em vez
        // de "primary-0d"/"Janela de 0d".
        final duration = seconds > 0 ? durationLabel(seconds) : null;
        final windowId = switch (mins) {
          300 => 'primary-5h',
          10080 => 'secondary-7d',
          _ => duration == null ? key : '$key-$duration',
        };
        windows.add(
          QuotaWindow(
            id: windowId,
            label: switch (mins) {
              300 => '5 horas',
              10080 => 'Semanal (7d)',
              _ =>
                duration == null ? labelForWindow(key) : 'Janela de $duration',
            },
            kind: kindForWindow(
              windowId,
              durationSeconds: seconds > 0 ? seconds : null,
            ),
            usedPercent: used,
            remainingPercent: clampPercent(100 - used),
            resetsAt: parseDate(item['resetsAt']),
            status: statusForUsed(used),
            source: SourceKind.appServer,
          ),
        );
      }
      if (windows.isEmpty) {
        throw QdeckException(
          code: QdeckErrorCode.schemaChanged,
          provider: id,
          message: 'Codex app-server sem janelas.',
        );
      }
      final reachedType = rateLimits['rateLimitReachedType'];
      if (reachedType != null) {
        markLimitedWindow(windows, reachedType: reachedType.toString());
      }

      final resetCredits = result['rateLimitResetCredits'];
      final resetCount = resetCredits is Map
          ? asIntOrNull(resetCredits['availableCount'])
          : null;

      return ProviderSnapshot(
        provider: id,
        account: AccountInfo(
          label: 'Codex',
          plan: result['planType']?.toString(),
        ),
        windows: windows,
        credits: resetCount == null
            ? null
            : CreditsInfo(
                hasCredits: false,
                unlimited: false,
                note: '$resetCount créditos de reset',
              ),
        source: 'codex-app-server',
        sourceId: 'codex-app-server',
        surface: await _surfaceOf(ctx),
        fetchedAt: ctx.now(),
        confidence: Confidence.high,
      );
    } finally {
      await session.close();
    }
  }
}

/// Aplica "limite atingido" (sinal global da API) só à janela certa.
///
/// Antes toda janela virava `limited` — a semanal a 40% aparecia esgotada
/// porque a de 5h bateu 100%. Ordem: janela cujo id casa com o
/// [reachedType] (`primary`/`secondary`/`5h`/`7d`); senão as que já estão em
/// 100% (o `statusForUsed` já as marca); senão só a mais usada.
void markLimitedWindow(List<QuotaWindow> windows, {String? reachedType}) {
  if (windows.isEmpty) return;
  final type = (reachedType ?? '').toLowerCase();
  if (type.isNotEmpty) {
    final hints = <String>[
      if (type.contains('primary')) 'primary',
      if (type.contains('secondary')) 'secondary',
      if (type.contains('5h') || type.contains('five')) '5h',
      if (type.contains('7d') ||
          type.contains('week') ||
          type.contains('seven'))
        '7d',
    ];
    var matched = false;
    for (var i = 0; i < windows.length; i++) {
      final id = windows[i].id.toLowerCase();
      if (hints.any(id.contains)) {
        windows[i] = windows[i].copyWith(status: QuotaStatus.limited);
        matched = true;
      }
    }
    if (matched) return;
  }
  if (windows.any((w) => w.usedPercent >= 100)) return;
  var worst = 0;
  for (var i = 1; i < windows.length; i++) {
    if (windows[i].usedPercent > windows[worst].usedPercent) worst = i;
  }
  windows[worst] = windows[worst].copyWith(status: QuotaStatus.limited);
}

class _CodexAuth {
  final String mode;
  final String? token;
  final String? accountId;
  final String? email;
  final String? lastRefresh;

  const _CodexAuth({
    required this.mode,
    required this.token,
    required this.accountId,
    required this.email,
    required this.lastRefresh,
  });
}

/// Resultado da leitura do auth.json: distingue "não existe" de "existe mas
/// não dá para ler", que antes viravam o mesmo `NOT_INSTALLED`.
class _AuthRead {
  const _AuthRead.missing() : auth = null, unreadable = false;
  const _AuthRead.unreadable() : auth = null, unreadable = true;
  const _AuthRead.ok(this.auth) : unreadable = false;

  final _CodexAuth? auth;
  final bool unreadable;
}
