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
    final lastUpdate = state.lastRefreshAt ?? state.lastUpdatedAt;
    final updateLabel = lastUpdate == null
        ? 'carregando'
        : 'Atualizado ${relativeTime(lastUpdate)}';

    return Row(
      children: [
        _LogoMark(size: compact ? 30 : 34),
        if (!compact) ...[
          SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'QuotaDeck',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'local-first · $enabled provedores',
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: QdType.meta,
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
                lastUpdate == null ? 'carregando…' : relativeTime(lastUpdate),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.muted, fontSize: QdType.micro),
              ),
            ),
          ),
        if (!compact) ...[
          Tooltip(
            message: lastUpdate == null
                ? 'Aguardando os dados'
                : 'Última coleta: '
                      '${DateFormat('dd/MM/yyyy HH:mm').format(lastUpdate.toLocal())}',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                      color: state.refreshing
                          ? palette.yellow
                          : state.hasStaleData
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
          const SizedBox(width: 8),
        ],
        _HeaderButton(
          key: const Key('header-refresh'),
          icon: state.refreshing ? Icons.sync : Icons.refresh_rounded,
          tooltip: 'Atualizar agora (R)',
          onPressed: state.refreshing ? null : onRefresh,
          compact: compact,
          busy: state.refreshing,
        ),
        const SizedBox(width: 6),
        if (compact)
          _HeaderButton(
            key: const Key('header-customize'),
            icon: Icons.view_quilt,
            tooltip: 'Personalizar painel',
            onPressed: onCustomize,
            compact: true,
          )
        else
          Tooltip(
            message: 'Ordem e visibilidade das janelas',
            child: TextButton.icon(
              key: const Key('header-customize'),
              onPressed: onCustomize,
              icon: const Icon(Icons.view_quilt, size: 16),
              label: const Text('Personalizar'),
              style: TextButton.styleFrom(
                foregroundColor: palette.text,
                backgroundColor: palette.panel2,
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: const TextStyle(
                  fontSize: QdType.small,
                  fontWeight: FontWeight.w600,
                ),
                side: BorderSide(color: palette.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(QdRadius.control),
                ),
              ),
            ),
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
              border: Border.all(color: palette.border),
            ),
            child: Icon(Icons.more_horiz, size: 18, color: palette.muted),
          ),
        ),
      ],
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
            side: BorderSide(color: palette.border),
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
            onPressed: () => unawaited(state.openUpdate()),
            style: TextButton.styleFrom(
              foregroundColor: palette.blue,
              minimumSize: const Size(0, 30),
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
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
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
