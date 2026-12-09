part of '../home_page.dart';

class _Header extends StatelessWidget {
  const _Header({
    required this.state,
    required this.compact,
    required this.onRefresh,
    required this.onWizard,
    required this.onCustomize,
    required this.onSettings,
  });

  final AppState state;
  final bool compact;
  final VoidCallback onRefresh;
  final VoidCallback onWizard;
  final VoidCallback onCustomize;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final enabled = ProviderId.values.where(state.config.isEnabled).length;
    // Definição única de frescor (Ponto 3): idade do snapshot visível mais
    // antigo — a mesma do mini. Nada de relógio do envelope aqui.
    final lastUpdate = state.lastUpdatedAt;
    final staleData =
        state.anyRefreshFailed || state.visibleSnapshots.any((s) => s.stale);
    // Ações por largura (Ponto 9): rótulos só em janelas largas (≥1300px,
    // onde o conteúdo máx. de 1180px também folga para o título);
    // 600–1299 ícones visíveis; compacto mantém o menu "…".
    final showLabels = !compact && MediaQuery.sizeOf(context).width >= 1300;
    final updateLabel = lastUpdate == null
        ? (state.refreshing ? 'atualizando…' : 'carregando')
        : staleData
        ? 'Sem atualizar · dados de ${relativeTime(lastUpdate)}'
        : 'Atualizado ${relativeTime(lastUpdate)}';
    // Detalhe do relógio (Ponto 15): o Tooltip era hover-only num Container
    // não focável — o mesmo texto vai no Semantics p/ leitor de tela/teclado.
    final ageDetail = lastUpdate == null
        ? 'Aguardando os dados'
        : 'Coleta mais antiga visível: '
              '${DateFormat('dd/MM/yyyy HH:mm').format(lastUpdate.toLocal())}';

    return Row(
      children: [
        _LogoMark(size: compact ? 30 : 34),
        if (!compact) ...[
          SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // FittedBox: em aperto (fonte ampliada/janela média) o
                // título reduz em vez de quebrar letra a letra/estourar.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'QuotaDeck',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'local-first · $enabled provedores',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: QdType.meta,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ] else
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                key: const Key('header-age'),
                lastUpdate == null
                    ? 'carregando…'
                    : staleData
                    ? 'sem atualizar · ${relativeTime(lastUpdate)}'
                    : 'atualizado ${relativeTime(lastUpdate)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.muted, fontSize: QdType.micro),
              ),
            ),
          ),
        if (!compact) ...[
          Tooltip(
            message: ageDetail,
            child: Semantics(
              container: true,
              excludeSemantics: true,
              label: '$updateLabel · $ageDetail',
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: palette.panel2,
                  borderRadius: BorderRadius.circular(QdRadius.pill),
                  border: Border.all(color: palette.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        // Azul = atualizando; amarelo = stale/falha; verde = fresco.
                        color: state.refreshing
                            ? palette.blue
                            : staleData
                            ? palette.yellow
                            : palette.green,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      updateLabel,
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: QdType.micro,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (showLabels) ...[
          _LabeledHeaderButton(
            key: const Key('header-refresh'),
            icon: Icons.refresh_rounded,
            label: 'Atualizar',
            tooltip: 'Atualizar agora (R)',
            onPressed: state.refreshing ? null : onRefresh,
            busy: state.refreshing,
          ),
          const SizedBox(width: 6),
          _LabeledHeaderButton(
            key: const Key('header-customize'),
            icon: Icons.view_quilt,
            label: 'Personalizar',
            tooltip: 'Ordem e visibilidade das janelas',
            onPressed: onCustomize,
          ),
          const SizedBox(width: 6),
          _LabeledHeaderButton(
            key: const Key('header-wizard'),
            icon: Icons.checklist_rtl,
            label: 'Provedores',
            tooltip: 'Assistente de provedores',
            onPressed: onWizard,
          ),
          const SizedBox(width: 6),
          _LabeledHeaderButton(
            key: const Key('header-settings'),
            icon: Icons.tune,
            label: 'Configurações',
            tooltip: 'Configurações (S)',
            onPressed: onSettings,
          ),
        ] else if (!compact) ...[
          _HeaderButton(
            key: const Key('header-refresh'),
            icon: state.refreshing ? Icons.sync : Icons.refresh_rounded,
            tooltip: 'Atualizar agora (R)',
            onPressed: state.refreshing ? null : onRefresh,
            compact: compact,
            busy: state.refreshing,
          ),
          const SizedBox(width: 6),
          _HeaderButton(
            key: const Key('header-customize'),
            icon: Icons.view_quilt,
            tooltip: 'Personalizar painel',
            onPressed: onCustomize,
            compact: compact,
          ),
          const SizedBox(width: 6),
          _HeaderButton(
            key: const Key('header-wizard'),
            icon: Icons.checklist_rtl,
            tooltip: 'Assistente de provedores',
            onPressed: onWizard,
            compact: compact,
          ),
          const SizedBox(width: 6),
          _HeaderButton(
            key: const Key('header-settings'),
            icon: Icons.tune,
            tooltip: 'Configurações (S)',
            onPressed: onSettings,
            compact: compact,
          ),
        ] else ...[
          _HeaderButton(
            key: const Key('header-refresh'),
            icon: state.refreshing ? Icons.sync : Icons.refresh_rounded,
            tooltip: 'Atualizar agora (R)',
            onPressed: state.refreshing ? null : onRefresh,
            compact: compact,
            busy: state.refreshing,
          ),
          const SizedBox(width: 6),
          _HeaderButton(
            key: const Key('header-customize'),
            icon: Icons.view_quilt,
            tooltip: 'Personalizar painel',
            onPressed: onCustomize,
            compact: true,
          ),
          const SizedBox(width: 6),
          PopupMenuButton<String>(
            key: const Key('header-menu'),
            tooltip: 'Mais opções',
            color: palette.panel,
            constraints: const BoxConstraints(minWidth: 230, maxWidth: 300),
            onSelected: (value) {
              switch (value) {
                case 'wizard':
                  onWizard();
                case 'settings':
                  onSettings();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                key: const Key('header-wizard'),
                value: 'wizard',
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(Icons.checklist_rtl, size: 16, color: palette.muted),
                    const Text('Assistente de provedores'),
                  ],
                ),
              ),
              PopupMenuItem(
                key: const Key('header-settings'),
                value: 'settings',
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(Icons.tune, size: 16, color: palette.muted),
                    const Text('Configurações (S)'),
                  ],
                ),
              ),
            ],
            child: Container(
              width: compact ? 36 : 38,
              height: compact ? 36 : 38,
              decoration: BoxDecoration(
                color: palette.panel2,
                borderRadius: BorderRadius.circular(QdRadius.control),
                // Gatilho interativo: borda forte legível (Ponto 15).
                border: Border.all(color: palette.borderStrong),
              ),
              child: Icon(Icons.more_horiz, size: 18, color: palette.muted),
            ),
          ),
        ],
      ],
    );
  }
}

/// Botão rotulado do header em larguras grandes (Ponto 9): mesmo visual
/// do antigo "Personalizar", com spinner no estado busy de atualizar.
class _LabeledHeaderButton extends StatelessWidget {
  const _LabeledHeaderButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: TextButton.icon(
        key: key,
        onPressed: onPressed,
        icon: busy
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: palette.green,
                ),
              )
            : Icon(icon, size: 16),
        label: Text(label),
        style: TextButton.styleFrom(
          foregroundColor: palette.text,
          backgroundColor: palette.panel2,
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: const TextStyle(
            fontSize: QdType.small,
            fontWeight: FontWeight.w600,
          ),
          side: BorderSide(color: palette.borderStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(QdRadius.control),
          ),
        ),
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    required this.compact,
    this.busy = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool compact;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final size = compact ? 36.0 : 38.0;
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: size,
        height: size,
        child: IconButton(
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: palette.panel2,
            side: BorderSide(color: palette.borderStrong),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
          icon: busy
              ? SizedBox(
                  width: compact ? 14 : 16,
                  height: compact ? 14 : 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.green,
                  ),
                )
              : Icon(icon, size: compact ? 16 : 18),
        ),
      ),
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final info = state.update!;
    return Container(
      key: const Key('update-banner'),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: palette.blue.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(QdRadius.card),
        border: Border.all(color: palette.blue.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.system_update_alt, size: 15, color: palette.blue),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'v${info.version} disponível',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.text,
                fontSize: QdType.small,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            key: const Key('update-download'),
            // Falha ao abrir o navegador não é silenciosa (Ponto 19): o
            // bool do openUpdate era ignorado e nada acontecia.
            onPressed: () async {
              final ok = await state.openUpdate();
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Não foi possível abrir a página de download.',
                    ),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            },
            style: TextButton.styleFrom(
              foregroundColor: palette.blue,
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: const Text(
              'Baixar',
              style: TextStyle(fontSize: QdType.meta),
            ),
          ),
          IconButton(
            tooltip: 'Dispensar',
            onPressed: state.dismissUpdate,
            icon: const Icon(Icons.close, size: 15),
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }
}

class _LogoMark extends StatelessWidget {
  const _LogoMark({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Semantics(
      label: 'QuotaDeck',
      image: true,
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * 0.3),
          gradient: SweepGradient(
            transform: const GradientRotation(-1.15),
            colors: [
              palette.green,
              palette.green,
              palette.border,
              palette.border,
            ],
            stops: const [0, 0.62, 0.62, 1],
          ),
          boxShadow: [
            BoxShadow(
              color: palette.green.withValues(alpha: 0.18),
              blurRadius: 14,
              spreadRadius: -4,
            ),
          ],
        ),
        alignment: Alignment.center,
        child: Container(
          width: size * 0.44,
          height: size * 0.44,
          decoration: BoxDecoration(
            color: palette.panel,
            shape: BoxShape.circle,
            border: Border.all(color: palette.border.withValues(alpha: 0.6)),
          ),
        ),
      ),
    );
  }
}
