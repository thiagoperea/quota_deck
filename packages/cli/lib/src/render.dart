import 'dart:io';
import 'dart:math' as math;

import 'package:quota_deck_models/quota_deck_models.dart';

const _reset = '\x1b[0m';
const _bold = '\x1b[1m';
const _dim = '\x1b[2m';
const _green = '\x1b[32m';
const _yellow = '\x1b[33m';
const _red = '\x1b[31m';
const _barWidth = 20;
final _ansiPattern = RegExp(r'\x1B\[[0-9;:]*[A-Za-z]');
final _controlPattern = RegExp(r'[\x00-\x1F\x7F]+');

/// Renderiza o envelope de snapshot como tabela humana.
///
/// Paridade com a GUI (Ponto 19): provedores na ordem da config
/// (providerRank, depois nome), janelas em sortWindowsForDisplay
/// (5h→7d→30d) e janela oculta nas configurações fora da tabela.
/// [config] nulo = sem filtro de visibilidade (uso em testes).
String formatSnapshot(
  SnapshotEnvelope envelope, {
  bool color = false,
  DateTime? now,
  AppConfig? config,
}) {
  final buffer = StringBuffer();
  final rows = <List<String>>[];
  final usedKinds = <SourceKind>{};

  for (final result in _sortedResults(envelope, config)) {
    final account = _safeCell(_accountLabel(result.account));
    final windows = _displayWindows(result, config);
    if (windows.isEmpty) {
      // Tudo oculto na config: o provedor sai da tabela, igual ao painel.
      if (result.windows.isNotEmpty && config != null) continue;
      final status = result.hasError ? 'erro' : 'sem dado';
      final source = _friendlySnapshotSource(result);
      rows.add([
        result.provider.displayName,
        account,
        '-',
        '-',
        '-',
        result.stale ? '$source · desatualizado' : source,
        _style(status, result.hasError ? _red : _dim, color),
      ]);
      continue;
    }

    for (final window in windows) {
      usedKinds.add(window.source);
      final windowLabel = _safeCell(
        window.group == null
            ? window.label
            : '${window.label} · ${window.group}',
      );
      final source = _sourceKindLabel(window.source);
      rows.add([
        result.provider.displayName,
        account,
        windowLabel,
        _usedCell(window.usedPercent, window.status, color),
        window.resetsAt == null
            ? 'não informada'
            : relativeTime(window.resetsAt, now: now),
        result.stale ? '$source · desatualizado' : source,
        _style(_statusLabel(window.status), _statusColor(window.status), color),
      ]);
    }
  }

  if (rows.isEmpty) {
    buffer.writeln('Nenhum provedor habilitado ou detectado.');
  } else {
    const header = [
      'Provedor',
      'Conta',
      'Janela',
      'Uso',
      'Reset',
      'Fonte',
      'Status',
    ];
    final widths = List<int>.filled(header.length, 0);
    for (var index = 0; index < header.length; index++) {
      widths[index] = header[index].length;
    }
    for (final row in rows) {
      for (var index = 0; index < row.length; index++) {
        widths[index] = math.max(widths[index], _visibleLength(row[index]));
      }
    }

    String line(List<String> cells) {
      final padded = <String>[];
      for (var index = 0; index < cells.length; index++) {
        padded.add(_pad(cells[index], widths[index]));
      }
      return padded.join('  ');
    }

    buffer.writeln(
      line([for (final title in header) _style(title, _bold, color)]),
    );
    buffer.writeln(line([for (final width in widths) '-' * width]));
    for (final row in rows) {
      buffer.writeln(line(row));
    }
    if (usedKinds.isNotEmpty) {
      final kinds = usedKinds.toList()
        ..sort((a, b) => a.wireName.compareTo(b.wireName));
      buffer.writeln();
      buffer.writeln(
        'Fontes: ${kinds.map((k) => '${_sourceKindLabel(k)} = ${_sourceKindDescription(k)}').join(' · ')}',
      );
    }
  }

  _writeErrors(buffer, envelope, color);
  return buffer.toString().trimRight();
}

/// Linha compacta para statusline/scripts.
///
/// Paridade com a GUI (Ponto 19): pior janela do conjunto de risco
/// (oculta fora), identificada pela janela curta (5h/7d/30d) e com `~`
/// quando o dado está stale — `OC 14%·30d~`. Erro `!` e sem-dado `-`
/// continuam distintos.
String formatStatusline(SnapshotEnvelope envelope, {AppConfig? config}) {
  final parts = <String>[];
  for (final result in _sortedResults(envelope, config)) {
    final code = switch (result.provider) {
      ProviderId.opencode => 'OC',
      ProviderId.antigravity => 'AG',
      ProviderId.codex => 'CX',
      ProviderId.claude => 'CL',
    };
    final window = worstWindowAmong(_displayWindows(result, config));
    if (window == null) {
      parts.add('$code ${result.hasError ? '!' : '-'}');
    } else {
      final short = _kindShort(window.kind);
      final stale = result.stale ? '~' : '';
      final pct = '${formatPercent(window.usedPercent)}%';
      parts.add(short.isEmpty ? '$code $pct$stale' : '$code $pct·$short$stale');
    }
  }
  // Nenhum provedor no envelope: a linha não pode sair vazia (o host a
  // mostraria como "tudo certo"). Mesmo glifo dos erros por provedor.
  if (parts.isEmpty) return '!';
  return parts.join(' · ');
}

/// Renderiza os checks do doctor como tabela humana.
String formatDoctor(List<DoctorCheck> checks, {bool color = false}) {
  if (checks.isEmpty) return 'Nenhum check de diagnóstico disponível.';

  const header = ['Provedor', 'Check', 'Status', 'Mensagem'];
  final rows = [
    for (final check in checks)
      [
        check.provider.displayName,
        _safeCell(check.label),
        _style(_doctorLabel(check.status), _doctorColor(check.status), color),
        _safeCell(check.message),
      ],
  ];

  final widths = List<int>.filled(header.length, 0);
  for (var index = 0; index < header.length; index++) {
    widths[index] = header[index].length;
  }
  for (final row in rows) {
    for (var index = 0; index < row.length; index++) {
      widths[index] = math.max(widths[index], _visibleLength(row[index]));
    }
  }

  String line(List<String> cells) {
    final padded = <String>[];
    for (var index = 0; index < cells.length; index++) {
      padded.add(_pad(cells[index], widths[index]));
    }
    return padded.join('  ');
  }

  final buffer = StringBuffer();
  buffer.writeln(
    line([for (final title in header) _style(title, _bold, color)]),
  );
  buffer.writeln(line([for (final width in widths) '-' * width]));
  for (final row in rows) {
    buffer.writeln(line(row));
  }
  return buffer.toString().trimRight();
}

/// Renderiza um resumo de histórico.
String formatHistory(HistorySummary summary, {bool color = false}) {
  final buffer = StringBuffer();
  buffer.writeln(
    _style(
      'Histórico: ${summary.provider.displayName} / ${_safeCell(summary.windowId)}',
      _bold,
      color,
    ),
  );

  final burn = _decimal(summary.burnRatePerHour);
  final eta = summary.etaHours == null
      ? 'sem consumo'
      : '${_decimal(summary.etaHours!)} h';
  buffer.writeln('Burn rate: $burn%/h   ETA: $eta');

  if (summary.samples.isEmpty) {
    buffer.writeln('Sem amostras no período.');
    return buffer.toString().trimRight();
  }

  buffer.writeln();
  buffer.writeln('${_pad('Horário', 20)}  ${_pad('Uso', 8)}  Stale');
  for (final sample in summary.samples) {
    buffer.writeln(
      '${_pad(_formatTimestamp(sample.fetchedAt), 20)}  '
      '${_pad('${formatPercent(sample.usedPercent)}%', 8)}  '
      '${sample.stale ? 'sim' : 'não'}',
    );
  }
  return buffer.toString().trimRight();
}

/// Renderiza a configuração como texto humano.
String formatSettings(AppConfig config) {
  final providers = config.providers.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final providerList = providers
      .map((entry) => '${_safeCell(entry.key)}=${entry.value ? 'on' : 'off'}')
      .join(', ');

  final buffer = StringBuffer()
    ..writeln('Provedores: $providerList')
    ..writeln('Atualização: ${config.refreshSeconds}s')
    ..writeln('Cache: ${config.cacheTtlSeconds}s')
    ..writeln(
      'Histórico: ${config.historyEnabled ? 'on' : 'off'} '
      '(retenção ${config.retentionDays} dias)',
    )
    ..writeln(
      'Notificações: ${config.notificationsEnabled ? 'on' : 'off'} '
      '(aviso ${config.warningThreshold}%, crítico ${config.criticalThreshold}%)',
    )
    ..writeln('Reset próximo: ${config.resetSoonMinutes} min')
    ..writeln('Tema: ${config.theme}')
    ..writeln('Iniciar no login: ${config.launchAtLogin ? 'on' : 'off'}');
  return buffer.toString().trimRight();
}

String _accountLabel(AccountInfo account) {
  final plan = account.plan?.trim();
  if (plan == null || plan.isEmpty) return account.label;
  return '${account.label} ($plan)';
}

String _usedCell(double used, QuotaStatus status, bool color) {
  final value = clampPercent(used);
  final filled = ((value / 100 * _barWidth).round())
      .clamp(0, _barWidth)
      .toInt();
  final bar = '${'█' * filled}${'░' * (_barWidth - filled)}';
  final plain = '[$bar] ${formatPercent(value)}%';
  return _style(plain, _statusColor(status), color);
}

/// Provedores na ordem da GUI: providerRank da config, desempate por nome.
List<ProviderSnapshot> _sortedResults(
  SnapshotEnvelope envelope,
  AppConfig? config,
) {
  final results = envelope.results.toList();
  results.sort((a, b) {
    final byRank = (config?.providerRank(a.provider) ?? 999).compareTo(
      config?.providerRank(b.provider) ?? 999,
    );
    return byRank != 0
        ? byRank
        : a.provider.displayName.compareTo(b.provider.displayName);
  });
  return results;
}

/// Janelas como a GUI mostra: oculta fora (com config), agrupadas por
/// grupo (ordem de aparecimento) e, dentro do grupo, 5h→7d→30d — o card
/// agrupa assim; ordenar só por tipo misturaria os grupos (Ponto 19).
/// Sob demanda fica (o CLI é a lista completa).
List<QuotaWindow> _displayWindows(ProviderSnapshot result, AppConfig? config) {
  final windows = config == null
      ? result.windows
      : result.windows.where(
          (w) =>
              config.visibilityFor(result.provider, w.id) !=
              WindowVisibility.hidden,
        );
  final sorted = sortWindowsForDisplay(windows);
  final groups = <String?, List<QuotaWindow>>{};
  for (final window in sorted) {
    groups.putIfAbsent(window.group, () => []).add(window);
  }
  return [for (final entry in groups.entries) ...entry.value];
}

/// Mesmos rótulos da GUI (Ponto 19) — nunca o wireName em inglês.
String _statusLabel(QuotaStatus status) => switch (status) {
  QuotaStatus.ok => 'ok',
  QuotaStatus.warning => 'atenção',
  QuotaStatus.critical => 'crítico',
  QuotaStatus.limited => 'limite',
  QuotaStatus.unknown => 'sem dado',
};

String _doctorLabel(DoctorStatus status) => switch (status) {
  DoctorStatus.ok => 'ok',
  DoctorStatus.warn => 'aviso',
  DoctorStatus.fail => 'falha',
};

String _sourceKindLabel(SourceKind kind) => switch (kind) {
  SourceKind.api => 'API',
  SourceKind.rpc => 'RPC local',
  SourceKind.appServer => 'app-server',
  SourceKind.cli => 'CLI',
  SourceKind.headers => 'headers',
  SourceKind.log => 'log',
  SourceKind.cache => 'cache',
};

String _sourceKindDescription(SourceKind kind) => switch (kind) {
  SourceKind.api => 'API do provedor',
  SourceKind.rpc => 'processo local do provedor',
  SourceKind.appServer => 'app-server do provedor',
  SourceKind.cli => 'CLI do provedor',
  SourceKind.headers => 'headers da resposta',
  SourceKind.log => 'log local',
  SourceKind.cache => 'último dado local (estimado)',
};

/// Fonte do snapshot sem janelas: mesmo mapa amigável da GUI (Ponto 14/19).
String _friendlySnapshotSource(ProviderSnapshot snapshot) {
  final id = snapshot.sourceId ?? snapshot.source;
  return switch (id) {
    'claude-desktop-oauth' => 'sessão do Claude Desktop (ao vivo)',
    'claude-desktop-history' => 'histórico local do Claude Desktop (estimado)',
    'claude-oauth-usage' => 'API do Claude Code',
    'opencode-db' || 'opencode-usage-api' => 'API do OpenCode',
    'codex-app-server' => 'app-server do Codex',
    'codex-wham-usage' => 'API de uso do Codex',
    'antigravity-language-server' => 'RPC local do Antigravity',
    'antigravity-cli' => 'CLI do Antigravity',
    _ => snapshot.source,
  };
}

/// Janela curta pro statusline (Ponto 19): por tipo, sem rótulo completo.
String _kindShort(WindowKind kind) => switch (kind) {
  WindowKind.rolling || WindowKind.session => '5h',
  WindowKind.weekly => '7d',
  WindowKind.monthly => '30d',
  WindowKind.credits => 'créd',
  WindowKind.model || WindowKind.unknown => '',
};

String _statusColor(QuotaStatus status) => switch (status) {
  QuotaStatus.ok => _green,
  QuotaStatus.warning => _yellow,
  QuotaStatus.critical || QuotaStatus.limited => _red,
  QuotaStatus.unknown => _dim,
};

String _doctorColor(DoctorStatus status) => switch (status) {
  DoctorStatus.ok => _green,
  DoctorStatus.warn => _yellow,
  DoctorStatus.fail => _red,
};

String _style(String value, String code, bool color) =>
    color ? '$code$value$_reset' : value;

int _visibleLength(String value) =>
    value.replaceAll(_ansiPattern, '').runes.length;

/// Decimal no mesmo padrão pt-BR dos percentuais (`10,0`, não `10.0`).
String _decimal(double value) => value.toStringAsFixed(1).replaceAll('.', ',');

final _emailPattern = RegExp(
  r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}',
);

/// Texto vindo de API/config entra na tabela como célula segura: sem
/// sequências de escape/controle (que quebram a linha ou sequestram o
/// terminal mesmo com `--no-color`), sem segredos, sem e-mails crus
/// (`redact` não cobre e-mail solto em texto) e sem o caminho de casa.
String _safeCell(String value) {
  final stripped = redact(
    value
        .replaceAll(_ansiPattern, ' ')
        .replaceAll(_controlPattern, ' ')
        .replaceAll(RegExp(r' {2,}'), ' ')
        .trim(),
  );
  final maskedEmails = stripped.replaceAllMapped(
    _emailPattern,
    (match) => maskEmail(match.group(0)),
  );
  return _maskHome(maskedEmails);
}

String _pad(String value, int width) =>
    value + ' ' * math.max(0, width - _visibleLength(value));

String _maskHome(String value) {
  final home =
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  if (home == null || home.isEmpty) return value;
  return value.replaceAll(home, '~');
}

String _formatTimestamp(DateTime value) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

void _writeErrors(StringBuffer buffer, SnapshotEnvelope envelope, bool color) {
  // Erros por resultado primeiro; depois os globais que ainda não apareceram
  // (sem dedupe, o mesmo erro sairia duas vezes — envelope.errors é a soma
  // dos erros dos resultados). Antes, qualquer erro por resultado calava os
  // globais na tela humana (o JSON mostrava tudo).
  final seen = <String>{};
  final messages = <String>[
    for (final result in envelope.results)
      for (final error in result.errors)
        if (seen.add('${error.code}|${error.message}'))
          '${result.provider.displayName} ${error.code}: '
              '${_safeCell(error.message)}',
  ];
  for (final error in envelope.errors) {
    if (seen.add('${error.code}|${error.message}')) {
      messages.add('${error.code}: ${_safeCell(error.message)}');
    }
  }
  if (messages.isEmpty) return;

  buffer.writeln();
  buffer.writeln(_style('Avisos:', _bold, color));
  for (final message in messages) {
    buffer.writeln('  - $message');
  }
}
