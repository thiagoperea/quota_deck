part of '../provider_wizard.dart';

extension _SummaryView on _ProviderWizardState {
  Widget _summary(QdPalette palette) {
    final enabled = ProviderId.values.where(_isEnabled).toList(growable: false);
    final nothingDetected = _steps.isEmpty;
    // Não detectados = fora das etapas congeladas.
    final hidden = [
      for (final provider in ProviderId.values)
        if (!_frozenSteps.contains(provider)) provider,
    ];
    // Pendências contam só entre os provedores que ficam no painel.
    final pending = [
      for (final provider in ProviderId.values)
        if (_isEnabled(provider) &&
            (_statusFor(provider) == _ProviderStatus.signInNeeded ||
                _statusFor(provider) == _ProviderStatus.notDetected))
          provider,
    ];
    final ordered = [
      ...pending,
      for (final provider in ProviderId.values)
        if (!pending.contains(provider)) provider,
    ];
    // Recolhido: só detectados; expandido: todos (flag própria do resumo,
    // sem mexer nas etapas — pós-P22).
    final visibleRows = _summaryExpanded
        ? ordered
        : [
            for (final provider in ordered)
              if (_frozenSteps.contains(provider)) provider,
          ];
    final title = nothingDetected
        ? 'Nenhuma ferramenta detectada'
        : pending.isEmpty
        ? 'Tudo pronto'
        : 'Falta conectar ${pending.length} '
              '${pending.length == 1 ? 'provedor' : 'provedores'}';
    final subtitle = nothingDetected
        ? 'Abra o app ou rode o CLI de um provedor e use "Detectar de novo". '
              'Você também pode habilitar manualmente abaixo.'
        : pending.isNotEmpty
        ? 'Os pendentes estão no topo. Abra a ferramenta, faça login e use '
              '"Detectar de novo".'
        : enabled.isEmpty
        ? 'Nenhum provedor ativo. Você pode ativar depois nas configurações.'
        : '${enabled.length} de ${ProviderId.values.length} provedores '
              'aparecem no painel.';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(
            color: pending.isNotEmpty ? palette.yellow : palette.text,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: TextStyle(color: palette.muted, fontSize: 11, height: 1.45),
        ),
        if (widget.state.detectionError != null) ...[
          const SizedBox(height: 6),
          Text(
            widget.state.detectionError!,
            style: TextStyle(
              color: palette.red,
              fontSize: QdType.small,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('wizard-redetect'),
          onPressed: widget.state.detecting
              ? null
              : () async {
                  await widget.state.redetect();
                  if (!mounted) return;
                  _rebuild(() {});
                },
          icon: widget.state.detecting
              ? SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.green,
                  ),
                )
              : const Icon(Icons.refresh, size: 14),
          label: const Text('Detectar de novo'),
          style: OutlinedButton.styleFrom(
            foregroundColor: palette.text,
            side: BorderSide(color: palette.borderStrong),
            minimumSize: const Size(0, 40),
            textStyle: const TextStyle(fontSize: QdType.small),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < visibleRows.length; i++) ...[
          _SummaryRow(
            provider: visibleRows[i],
            enabled: _isEnabled(visibleRows[i]),
            status: _statusFor(visibleRows[i]),
            detection: widget.state.detectionFor(visibleRows[i]),
            onChanged: (value) => _setEnabled(visibleRows[i], value),
          ),
          if (i < visibleRows.length - 1) const SizedBox(height: 8),
        ],
        if (hidden.isNotEmpty) ...[
          const SizedBox(height: 10),
          TextButton.icon(
            key: const Key('wizard-show-all'),
            onPressed: () =>
                _rebuild(() => _summaryExpanded = !_summaryExpanded),
            icon: Icon(
              _summaryExpanded ? Icons.expand_less : Icons.expand_more,
              size: 14,
            ),
            label: Text(
              _summaryExpanded
                  ? 'Mostrar menos'
                  : 'Mostrar ${hidden.length} provedor'
                        '${hidden.length == 1 ? '' : 'es'} não detectado'
                        '${hidden.length == 1 ? '' : 's'}',
            ),
            style: TextButton.styleFrom(
              foregroundColor: palette.muted,
              textStyle: const TextStyle(fontSize: QdType.small),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: palette.panel2,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: palette.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.tune, size: 14, color: palette.dim),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Dá para mudar isso a qualquer momento no botão do assistente '
                  'no topo ou nas configurações.',
                  style: TextStyle(
                    color: palette.dim,
                    fontSize: QdType.meta,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.provider,
    required this.enabled,
    required this.status,
    required this.detection,
    required this.onChanged,
  });

  final ProviderId provider;
  final bool enabled;
  final _ProviderStatus status;
  final DetectionResult? detection;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final surfaces = detection?.installedSurfaces ?? const <SurfaceState>[];
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 6, 4, 6),
      decoration: BoxDecoration(
        color: palette.panel2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          ProviderAvatar(provider: provider, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      provider.displayName,
                      style: TextStyle(
                        color: enabled ? palette.text : palette.dim,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    // Texto simples (pós-P22): pill competia com o nome.
                    for (final surface in surfaces)
                      Text(
                        surface.surface.label,
                        style: TextStyle(
                          color: surface.authenticated
                              ? palette.green
                              : surface.installed
                              ? palette.yellow
                              : palette.dim,
                          fontSize: QdType.meta,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
                // Respiro da pill (pós-P22): colada no nome, lia-se grudada.
                const SizedBox(height: 5),
                _StatusChip(status: status),
              ],
            ),
          ),
          Semantics(
            label: 'Mostrar ${provider.displayName} no painel',
            toggled: enabled,
            child: Switch(
              key: Key('wizard-summary-toggle-${provider.name}'),
              value: enabled,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}
