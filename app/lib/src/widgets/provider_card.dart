import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

import '../theme.dart';
import 'quota_bar.dart';
import 'status_badge.dart';
import '../state/error_codes.dart';

class ProviderAvatar extends StatelessWidget {
  const ProviderAvatar({super.key, required this.provider, this.size = 24});

  final ProviderId provider;
  final double size;

  static const _svgLogos = {
    ProviderId.claude: 'assets/providers/claude.svg',
    ProviderId.codex: 'assets/providers/codex.svg',
  };

  static const _pngLogos = {
    ProviderId.opencode: 'assets/providers/opencode.png',
    ProviderId.antigravity: 'assets/providers/antigravity.png',
  };

  @override
  Widget build(BuildContext context) {
    final svg = _svgLogos[provider];
    final png = _pngLogos[provider];
    final Widget logo = svg != null
        ? SvgPicture.asset(svg, width: size, height: size)
        : Image.asset(
            png!,
            width: size,
            height: size,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
          );

    return Semantics(
      label: provider.displayName,
      image: true,
      excludeSemantics: true,
      child: SizedBox(
        width: size,
        height: size,
        child: Center(child: logo),
      ),
    );
  }
}

/// Card de um provedor. Renderiza janelas agrupadas, erros de auth e cache.
class ProviderCard extends StatefulWidget {
  const ProviderCard({
    super.key,
    required this.snapshot,
    this.compact = false,
    this.onRetry,
    this.onAuthAction,
    this.onOpenWizard,
    this.onOpenCustomize,
    this.windows,
    this.onDemandWindows = const [],
    this.forceStale = false,
    this.refreshing = false,
    this.highlighted = false,
    this.warningThreshold,
    this.criticalThreshold,
  });

  final ProviderSnapshot snapshot;
  final bool compact;
  final VoidCallback? onRetry;
  final VoidCallback? onAuthAction;
  final VoidCallback? onOpenWizard;

  /// Abre a personalização do painel a partir do aviso de janelas ocultas.
  final VoidCallback? onOpenCustomize;

  /// Janelas sempre visíveis. `null` usa todas as janelas do snapshot.
  final List<QuotaWindow>? windows;

  /// Janelas atrás do "mostrar mais".
  final List<QuotaWindow> onDemandWindows;

  /// Marca os dados como antigos mesmo que o snapshot não diga isso (falha de
  /// atualização com dados antigos na tela).
  final bool forceStale;

  /// Refresh deste provedor em andamento: botão do header vira spinner.
  final bool refreshing;

  /// Foco vindo da faixa de atenção (Ponto 12): borda amarela reforçada por
  /// ~1,4s para o olho achar o card depois da rolagem.
  final bool highlighted;

  /// Limiares da configuração p/ os ticks da barra (Ponto 13). Nulos =
  /// sem ticks (uso avulso/testes antigos).
  final int? warningThreshold;
  final int? criticalThreshold;

  @override
  State<ProviderCard> createState() => _ProviderCardState();
}

class _ProviderCardState extends State<ProviderCard> {
  bool _expanded = false;

  ProviderSnapshot get snapshot => widget.snapshot;
  bool get compact => widget.compact;
  VoidCallback? get onRetry => widget.onRetry;
  VoidCallback? get onAuthAction => widget.onAuthAction;
  VoidCallback? get onOpenWizard => widget.onOpenWizard;

  List<QuotaWindow> get _alwaysWindows => widget.windows ?? snapshot.windows;

  bool get _stale => snapshot.stale || widget.forceStale;

  bool get _isAuthError => hasAuthError(snapshot);

  QdeckErrorInfo? get _authError {
    for (final error in snapshot.errors) {
      if (isAuthError(error)) return error;
    }
    return null;
  }

  // Intencionalmente fora de `authErrorCodes`: `CREDENTIAL_UNREADABLE` também
  // aparece como detalhe ("Credencial ilegível") além do card de login.
  QdeckErrorInfo? get _otherError {
    for (final error in snapshot.errors) {
      if (error.code != 'AUTH_EXPIRED' &&
          error.code != 'AUTH_MISSING' &&
          error.code != 'PERMISSION_DENIED') {
        return error;
      }
    }
    return null;
  }

  bool get _isNotInstalled =>
      snapshot.errors.any((error) => error.code == 'NOT_INSTALLED');

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final borderColor = widget.highlighted
        ? palette.yellow.withValues(alpha: 0.55)
        : _isAuthError
        ? palette.yellow.withValues(alpha: 0.45)
        : _isNotInstalled
        ? palette.border
        : _otherError != null
        ? palette.red.withValues(alpha: 0.4)
        : palette.border;
    // Cor sólida (não gradiente): gradiente com alfa baixo vira um véu cinza
    // no Impeller e derruba o contraste do tema claro.
    final cardColor = _isAuthError
        ? Color.alphaBlend(
            palette.yellow.withValues(alpha: 0.06),
            palette.panel,
          )
        : palette.panel;

    return Semantics(
      container: true,
      label: 'Provedor ${snapshot.provider.displayName}',
      child: Container(
        key: Key('provider-card-${snapshot.provider.name}'),
        padding: EdgeInsets.all(compact ? 13 : 14),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: borderColor,
            width: widget.highlighted ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(
              snapshot: snapshot,
              compact: compact,
              stale: _stale,
              // Badge usa o conjunto de risco (sempre + sob demanda), não
              // todas as janelas do snapshot: oculta não conta (Ponto 2).
              worstStatus:
                  worstWindowAmong([
                    ..._alwaysWindows,
                    ...widget.onDemandWindows,
                  ])?.status ??
                  QuotaStatus.unknown,
              auth: hasAuthError(snapshot),
              onRetry: onRetry,
              refreshing: widget.refreshing,
            ),
            if (_isNotInstalled) ...[
              const SizedBox(height: 9),
              _NotInstalledPanel(
                snapshot: snapshot,
                onOpenWizard: onOpenWizard,
              ),
            ] else if (_authError != null) ...[
              const SizedBox(height: 9),
              _AuthPanel(
                snapshot: snapshot,
                error: _authError!,
                onAction: onAuthAction,
                onRetry: onRetry,
              ),
            ] else if (_otherError != null) ...[
              const SizedBox(height: 9),
              _ErrorPanel(error: _otherError!, onRetry: onRetry),
            ],
            if (_alwaysWindows.isNotEmpty ||
                widget.onDemandWindows.isNotEmpty) ...[
              if (snapshot.hasError) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(Icons.history, size: 12, color: palette.dim),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        snapshot.sourceId == 'claude-desktop-history'
                            ? 'Histórico local do Desktop (estimado)'
                            : 'Último snapshot em cache',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.dim,
                          fontSize: QdType.micro,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ] else
                const SizedBox(height: 9),
              ..._buildGroups(context),
            ] else if (snapshot.windows.isNotEmpty) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: Key('provider-customize-${snapshot.provider.name}'),
                  onPressed: widget.onOpenCustomize,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    textStyle: const TextStyle(fontSize: QdType.small),
                  ),
                  child: const Text(
                    'Todas as janelas estão ocultas · Personalizar',
                  ),
                ),
              ),
            ] else if (_isNotInstalled) ...[
              // O painel acima já explica o estado; repetir aqui poluía o card.
            ] else if (!snapshot.hasError) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Nenhuma janela de quota disponível.',
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: QdType.small,
                      ),
                    ),
                  ),
                  if (onRetry != null)
                    TextButton(
                      onPressed: onRetry,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text(
                        'Tentar de novo',
                        style: TextStyle(fontSize: QdType.meta),
                      ),
                    ),
                ],
              ),
            ],
            if (_creditsLabel != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: palette.panel.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: palette.border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 12, color: palette.dim),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        _creditsLabel!,
                        style: TextStyle(
                          color: palette.muted,
                          fontSize: QdType.meta,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            // Rodapé de frescor condicional (faxina pós-P3/P4): fresco e
            // confiança alta é coberto pelo header global; stale/erro/
            // confiança baixa mostram fonte + idade aqui.
            if (_stale ||
                snapshot.hasError ||
                snapshot.confidence != Confidence.high) ...[
              const SizedBox(height: 6),
              Text(
                _footerLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.dim, fontSize: QdType.micro),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildGroups(BuildContext context) {
    final palette = QdPalette.of(context);
    final groups = <String?, List<QuotaWindow>>{};
    final windows = [
      ..._alwaysWindows,
      if (_expanded) ...widget.onDemandWindows,
    ];
    for (final window in sortWindowsForDisplay(windows)) {
      groups.putIfAbsent(window.group, () => []).add(window);
    }

    final widgets = <Widget>[];
    var firstGroup = true;
    for (final entry in groups.entries) {
      if (entry.key != null && entry.key!.trim().isNotEmpty) {
        widgets.add(
          Padding(
            // Respiro entre blocos (pedido do usuário pós-P22): grupo novo
            // separado da janela anterior pelo dobro do respiro interno.
            padding: EdgeInsets.only(top: firstGroup ? 0 : 16, bottom: 6),
            child: Text(
              entry.key!.toUpperCase(),
              style: TextStyle(
                color: palette.dim,
                fontSize: QdType.micro,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
          ),
        );
        firstGroup = false;
      }
      for (var i = 0; i < entry.value.length; i++) {
        // Entre janelas do mesmo grupo: 14px (era 9 — colado, pós-P22).
        if (i > 0) widgets.add(const SizedBox(height: 14));
        widgets.add(
          _WindowRow(
            window: entry.value[i],
            compact: compact,
            warningThreshold: widget.warningThreshold,
            criticalThreshold: widget.criticalThreshold,
          ),
        );
      }
    }
    if (widget.onDemandWindows.isNotEmpty) {
      widgets.add(
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: Key('provider-ondemand-${snapshot.provider.name}'),
            onPressed: () => setState(() => _expanded = !_expanded),
            icon: Icon(
              _expanded ? Icons.expand_less : Icons.expand_more,
              size: 14,
            ),
            label: Text(
              _expanded
                  ? 'Mostrar menos'
                  : 'Mostrar mais (${widget.onDemandWindows.length})',
              style: const TextStyle(fontSize: QdType.meta),
            ),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
          ),
        ),
      );
    }
    return widgets;
  }

  /// Fonte + idade deste snapshot. Confiança fora do rodapé (decisão do
  /// usuário no Ponto 3): o badge já mostra "estimado" quando é baixa.
  String get _footerLabel {
    final source = _friendlySource(snapshot);
    final ago = relativeTime(snapshot.fetchedAt);
    return _stale || snapshot.hasError
        ? '$source · desatualizado $ago '
              '(desde ${DateFormat('HH:mm').format(snapshot.fetchedAt.toLocal())})'
        : '$source · atualizado $ago';
  }

  String? get _creditsLabel {
    final credits = snapshot.credits;
    if (credits == null) return null;
    final note = credits.note?.trim();
    final hasNote = note != null && note.isNotEmpty;
    if (credits.unlimited) {
      return hasNote ? 'Créditos ilimitados · $note' : 'Créditos ilimitados';
    }
    final balance = credits.balance;
    if (balance != null) {
      // Saldo 0 também aparece (Ponto 22). Sem moeda do provedor, número
      // puro pt-BR — nada de BRL presumido; com moeda, formata com ela.
      final currency = credits.currency?.trim();
      final amount = (currency == null || currency.isEmpty)
          ? NumberFormat('#,##0.00', 'pt_BR').format(balance)
          : NumberFormat.simpleCurrency(
              locale: 'pt_BR',
              name: currency,
            ).format(balance);
      final value = 'Saldo: $amount';
      return hasNote ? '$value · $note' : value;
    }
    if (hasNote) return note;
    return null;
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.snapshot,
    required this.compact,
    required this.stale,
    required this.worstStatus,
    required this.auth,
    required this.onRetry,
    required this.refreshing,
  });

  final ProviderSnapshot snapshot;
  final bool compact;
  final bool stale;
  final QuotaStatus worstStatus;
  final bool auth;
  final VoidCallback? onRetry;
  final bool refreshing;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final plan = snapshot.account.plan;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ProviderAvatar(provider: snapshot.provider, size: compact ? 22 : 24),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 5,
                runSpacing: 3,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Tooltip(
                    // Nome completo no hover quando truncar (Ponto 15).
                    message: snapshot.provider.displayName,
                    child: Text(
                      snapshot.provider.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (plan != null && plan.trim().isNotEmpty)
                    Text(
                      plan,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: QdType.meta,
                      ),
                    ),
                  if (snapshot.surface != null)
                    // Superfície entre parênteses, discreta (decisão do
                    // usuário): sem pill colorida na fileira do nome.
                    // "· login" amarelo só com erro de auth de fato.
                    Text(
                      '(${snapshot.surface!.label}'
                      '${hasAuthError(snapshot) ? ' · login' : ''})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: hasAuthError(snapshot)
                            ? palette.yellow
                            : palette.muted,
                        fontSize: QdType.meta,
                      ),
                    ),
                  // Refresh por provedor colado no chip (ghost, sem caixa):
                  // na fileira principal ele flutuava no vão do Expanded.
                  if (onRetry != null)
                    IconButton(
                      key: Key('card-refresh-${snapshot.provider.name}'),
                      tooltip: 'Atualizar ${snapshot.provider.displayName}',
                      onPressed: refreshing ? null : onRetry,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      icon: refreshing
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.green,
                              ),
                            )
                          : const Icon(Icons.refresh_rounded, size: 16),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 110),
          child: Align(
            alignment: Alignment.topRight,
            child: StatusBadge(
              status: worstStatus,
              confidence: snapshot.confidence,
              stale: stale,
              auth: auth,
              error: snapshot.hasError && !auth,
            ),
          ),
        ),
      ],
    );
  }
}

class _WindowRow extends StatelessWidget {
  const _WindowRow({
    required this.window,
    required this.compact,
    this.warningThreshold,
    this.criticalThreshold,
  });

  final QuotaWindow window;
  final bool compact;
  final int? warningThreshold;
  final int? criticalThreshold;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final reset = window.resetsAt;
    // Faxina pós-P4: absoluto dispensa o relativo na linha visível (os
    // dois são a mesma informação); relativo fica em semantics/tooltip.
    // Sem fonte de reset, diz isso — não "sem reset" (parece "nunca zera").
    final resetLabel = reset == null
        ? 'renovação não informada'
        : reset.isAfter(DateTime.now().toUtc())
        ? 'renova ${formatWhen(reset)}'
        : 'reset era ${formatWhen(reset)}';
    final resetSemantics = reset == null
        ? resetLabel
        : '$resetLabel, ${relativeTime(reset)}';
    final used = formatPercent(window.usedPercent);
    // Restante derivado do usado (não do remainingPercent do provider, que
    // pode ser arredondado à parte): bate com o KPI "Folga" (100 − usado).
    final remaining = formatPercent(100 - window.usedPercent);

    return Semantics(
      container: true,
      label:
          '${window.label}: restam $remaining%, $used% usado, $resetSemantics',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                flex: 2,
                child: Text(
                  window.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.muted, fontSize: 11),
                ),
              ),
              const SizedBox(width: 8),
              // Align+FittedBox: número colado na direita (flush) e, em
              // 320px/fonte ampliada, reduz em vez de estourar o Row.
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Tooltip(
                      message:
                          '$used% usado · restam $remaining%'
                          '${reset == null ? '' : ' · $resetSemantics'}',
                      child: Text(
                        '$remaining% restantes',
                        style: TextStyle(
                          // Cor do status, igual ao mini (Ponto 13): antes o
                          // card era sempre branco e o mini colorido.
                          color: QuotaBar.colorFor(context, window.status),
                          fontSize: compact ? 15 : 17,
                          fontWeight: FontWeight.w700,
                          height: 1.05,
                          letterSpacing: -0.2,
                          fontFeatures: QdType.numeric,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 6 : 7),
          QuotaBar(
            usedPercent: window.usedPercent,
            status: window.status,
            height: compact ? 6 : 8,
            warningThreshold: warningThreshold,
            criticalThreshold: criticalThreshold,
          ),
          const SizedBox(height: 5),
          // "% usado" divide a linha do reset: empilhá-lo sob o restante
          // deixava um vão embaixo do rótulo da janela.
          Text(
            '$used% usado · $resetLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.dim,
              fontSize: QdType.micro,
              fontFeatures: QdType.numeric,
            ),
          ),
        ],
      ),
    );
  }
}

String _friendlySource(ProviderSnapshot snapshot) {
  final id = snapshot.sourceId ?? snapshot.source;
  return switch (id) {
    'claude-desktop-oauth' => 'sessão do Claude Desktop (ao vivo)',
    'claude-desktop-history' => 'histórico local do Claude Desktop (estimado)',
    'claude-oauth-usage' => 'API do Claude Code',
    // Os números sempre vêm da API de uso; o banco guarda só a credencial
    // (Ponto 14 — antes lia "banco local", errado).
    'opencode-db' => 'API do OpenCode',
    'opencode-usage-api' => 'API do OpenCode',
    'codex-app-server' => 'app-server do Codex',
    'codex-wham-usage' => 'API de uso do Codex',
    'antigravity-language-server' => 'RPC local do Antigravity',
    'antigravity-cli' => 'CLI do Antigravity',
    _ => snapshot.source,
  };
}

class _AuthPanel extends StatelessWidget {
  const _AuthPanel({
    required this.snapshot,
    required this.error,
    required this.onAction,
    required this.onRetry,
  });

  final ProviderSnapshot snapshot;
  final QdeckErrorInfo error;
  final VoidCallback? onAction;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    // Título/ação por código (Ponto 8): permissão negada e credencial
    // ilegível não são "sessão expirada" — e "Já renovei" não resolve
    // permissão negada pelo sistema.
    final title = switch (error.code) {
      'AUTH_MISSING' => 'Credencial ausente',
      'PERMISSION_DENIED' => 'Acesso negado à credencial',
      'CREDENTIAL_UNREADABLE' => 'Credencial ilegível',
      _ => 'Sessão expirada',
    };
    final message = error.message.trim().isNotEmpty
        ? error.message
        : switch (error.code) {
            'PERMISSION_DENIED' =>
              'O sistema negou acesso à credencial. Libere o acesso '
                  'na ferramenta original e tente de novo.',
            'CREDENTIAL_UNREADABLE' =>
              'A credencial local não pôde ser lida. Faça login '
                  'novamente na ferramenta original.',
            _ => 'Renove o login na ferramenta original.',
          };
    final showRenewed = error.code != 'PERMISSION_DENIED';

    return Container(
      key: Key('auth-panel-${snapshot.provider.name}'),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: palette.yellow.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.yellow.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lock_clock, size: 14, color: palette.yellow),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: palette.yellow,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            message,
            style: TextStyle(
              color: palette.muted,
              fontSize: QdType.small,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 7),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 4,
            runSpacing: 4,
            children: [
              if (onRetry != null && showRenewed)
                TextButton(
                  onPressed: onRetry,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.muted,
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: const TextStyle(fontSize: QdType.meta),
                  ),
                  child: const Text('Já renovei'),
                ),
              TextButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.open_in_new, size: 13),
                label: const Text('Como renovar'),
                style: TextButton.styleFrom(
                  foregroundColor: palette.yellow,
                  backgroundColor: palette.yellow.withValues(alpha: 0.1),
                  side: BorderSide(
                    color: palette.yellow.withValues(alpha: 0.4),
                  ),
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  textStyle: const TextStyle(
                    fontSize: QdType.meta,
                    fontWeight: FontWeight.w600,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NotInstalledPanel extends StatelessWidget {
  const _NotInstalledPanel({
    required this.snapshot,
    required this.onOpenWizard,
  });

  final ProviderSnapshot snapshot;
  final VoidCallback? onOpenWizard;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Container(
      key: Key('not-installed-panel-${snapshot.provider.name}'),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: palette.panel2,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.extension_off, size: 14, color: palette.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Não instalado',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onOpenWizard != null)
                TextButton(
                  onPressed: onOpenWizard,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: const TextStyle(fontSize: QdType.meta),
                  ),
                  child: const Text('Abrir assistente'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Esta ferramenta não foi encontrada nesta máquina. '
            'O painel continua mostrando o card porque ela está habilitada.',
            style: TextStyle(
              color: palette.muted,
              fontSize: QdType.small,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.error, required this.onRetry});

  final QdeckErrorInfo error;
  final VoidCallback? onRetry;

  DateTime? get _retryAt => parseDate(error.details?['retryAt']);

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final retryAt = _retryAt;
    final blocked = retryAt != null && retryAt.isAfter(DateTime.now().toUtc());
    return Container(
      key: const Key('provider-error-panel'),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: palette.red.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.red.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline, size: 14, color: palette.red),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  switch (error.code) {
                    'NO_SUBSCRIPTION' => 'Sem assinatura',
                    'API_KEY_MODE' => 'Modo API key',
                    'CREDENTIAL_UNREADABLE' => 'Credencial ilegível',
                    'RATE_LIMITED' => 'Rate limit',
                    'NETWORK' => 'Sem conexão',
                    'SCHEMA_CHANGED' => 'Resposta inesperada',
                    _ => 'Falha ao consultar',
                  },
                  style: TextStyle(
                    color: palette.red,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              // Sem assinatura/modo API key, repetir a leitura não resolve
              // nada até o plano mudar — sem botão "Tentar" inútil.
              if (onRetry != null &&
                  !blocked &&
                  error.code != 'NO_SUBSCRIPTION' &&
                  error.code != 'API_KEY_MODE')
                TextButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh, size: 13),
                  label: const Text(
                    'Tentar de novo',
                    style: TextStyle(fontSize: QdType.meta),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.red,
                    backgroundColor: palette.red.withValues(alpha: 0.1),
                    side: BorderSide(color: palette.red.withValues(alpha: 0.4)),
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            blocked
                ? '${error.message} Nova tentativa ${relativeTime(retryAt)}.'
                : error.message,
            style: TextStyle(
              color: palette.muted,
              fontSize: QdType.small,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
