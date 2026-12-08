part of '../home_page.dart';

class _SummaryStats extends StatelessWidget {
  const _SummaryStats({required this.state, required this.compact});

  final AppState state;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final mostUsed = state.tightest;
    final nextReset = state.nextReset;
    final available = state.estimatedAvailablePercent;

    final resetValue = nextReset == null
        ? '—'
        : _formatResetValue(nextReset.window.resetsAt!);
    final resetSubtitle = nextReset == null
        ? 'nada nas próximas 48 h'
        : '${nextReset.snapshot.provider.displayName} · '
              '${nextReset.window.label}';

    final availableValue = available == null
        ? '—'
        : '${formatPercent(available)}%';
    // A folga é o complemento da janela mais apertada: cor vem do status
    // dessa janela, a mesma fonte usada pela barra e pelo badge.
    final availableSubtitle = mostUsed == null
        ? 'sem dados para estimar'
        : '${mostUsed.snapshot.provider.displayName} · ${mostUsed.window.label}';
    final availableColor = mostUsed == null
        ? palette.dim
        : QuotaBar.colorFor(context, mostUsed.window.status);

    if (compact) {
      // Em telas estreitas ou com fonte ampliada os dois KPIs lado a lado
      // truncam ("PRÓXIMO RES…"): empilha.
      final tight =
          MediaQuery.sizeOf(context).width < 360 ||
          MediaQuery.textScalerOf(context).scale(1) > 1.2;
      final kpiFolga = _SummaryKpi(
        label: 'FOLGA',
        value: availableValue,
        subtitle: availableSubtitle,
        color: availableColor,
      );
      final kpiReset = _SummaryKpi(
        label: 'PRÓXIMO RESET',
        value: resetValue,
        subtitle: resetSubtitle,
        color: palette.yellow,
      );
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: palette.panel2,
          borderRadius: BorderRadius.circular(QdRadius.card),
          border: Border.all(color: palette.border),
        ),
        child: tight
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  kpiFolga,
                  Divider(height: 18, color: palette.border),
                  kpiReset,
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: kpiFolga),
                  _KpiDivider(palette: palette),
                  Expanded(child: kpiReset),
                ],
              ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cards = [
          _StatCard(
            key: const Key('summary-available'),
            label: 'Folga da janela mais apertada',
            value: availableValue,
            subtitle: availableSubtitle,
            color: availableColor,
            large: true,
          ),
          _StatCard(
            label: 'Próximo reset',
            value: resetValue,
            subtitle: resetSubtitle,
            color: palette.yellow,
          ),
        ];
        if (constraints.maxWidth >= 560) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: cards[i]),
              ],
            ],
          );
        }
        return Column(
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              cards[i],
            ],
          ],
        );
      },
    );
  }
}

/// Faixa compacta com quem precisa de ação, sem reordenar os cards.
class _AttentionStrip extends StatelessWidget {
  const _AttentionStrip({
    required this.state,
    required this.compact,
    required this.onFocus,
  });

  final AppState state;
  final bool compact;
  final ValueChanged<ProviderSnapshot> onFocus;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final items = state.attentionProviders;
    if (items.isEmpty) return const SizedBox.shrink();
    final visible = items.take(3).toList(growable: false);
    final hidden = items.length - visible.length;

    return Container(
      key: const Key('attention-strip'),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: palette.yellow.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(QdRadius.card),
        border: Border.all(color: palette.yellow.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.priority_high, size: 13, color: palette.yellow),
              const SizedBox(width: 4),
              Text(
                'PRECISA DE ATENÇÃO',
                style: TextStyle(
                  color: palette.yellow,
                  fontSize: QdType.micro,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
              const Spacer(),
              if (hidden > 0)
                Text(
                  '+$hidden',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: QdType.micro,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (final snapshot in visible)
            InkWell(
              key: ObjectKey(snapshot),
              onTap: () => onFocus(snapshot),
              borderRadius: BorderRadius.circular(QdRadius.chip),
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  children: [
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: _attentionColor(context, palette, snapshot),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${snapshot.provider.displayName} · '
                        '${_attentionLabel(snapshot)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.text,
                          fontSize: QdType.small,
                        ),
                      ),
                    ),
                    Text(
                      snapshot.worstWindow == null
                          ? ''
                          : '${formatPercent(snapshot.worstWindow!.usedPercent)}%',
                      style: TextStyle(
                        color: _attentionColor(context, palette, snapshot),
                        fontSize: QdType.small,
                        fontWeight: FontWeight.w700,
                        fontFeatures: QdType.numeric,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Color _attentionColor(
    BuildContext context,
    QdPalette palette,
    ProviderSnapshot snapshot,
  ) {
    if (_needsAuth(snapshot) || snapshot.stale) return palette.yellow;
    return QuotaBar.colorFor(
      context,
      snapshot.worstWindow?.status ?? QuotaStatus.unknown,
    );
  }

  String _attentionLabel(ProviderSnapshot snapshot) {
    if (_needsAuth(snapshot)) return 'login necessário';
    if (snapshot.stale) return 'atualizado ${relativeTime(snapshot.fetchedAt)}';
    final window = snapshot.worstWindow;
    if (window == null) return 'sem janelas';
    return '${window.label} · ${_statusText(window.status)}';
  }

  String _statusText(QuotaStatus status) => switch (status) {
    QuotaStatus.warning => 'atenção',
    QuotaStatus.critical => 'crítico',
    QuotaStatus.limited => 'limite',
    QuotaStatus.unknown => 'sem dado',
    QuotaStatus.ok => 'ok',
  };

  bool _needsAuth(ProviderSnapshot snapshot) => hasAuthError(snapshot);
}

class _KpiDivider extends StatelessWidget {
  const _KpiDivider({required this.palette});

  final QdPalette palette;

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 46,
    margin: const EdgeInsets.symmetric(horizontal: 8),
    color: palette.border,
  );
}

class _SummaryKpi extends StatelessWidget {
  const _SummaryKpi({
    required this.label,
    required this.value,
    required this.subtitle,
    required this.color,
  });

  final String label;
  final String value;
  final String subtitle;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.muted,
            fontSize: QdType.micro,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: color,
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: palette.dim, fontSize: QdType.micro),
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    super.key,
    required this.label,
    required this.value,
    required this.subtitle,
    required this.color,
    this.large = false,
  });

  final String label;
  final String value;
  final String subtitle;
  final Color color;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: palette.panel2,
        borderRadius: BorderRadius.circular(QdRadius.card),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.muted,
              fontSize: QdType.micro,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: large ? QdType.kpi : 15,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              height: 1.1,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.dim, fontSize: QdType.meta),
          ),
        ],
      ),
    );
  }
}
