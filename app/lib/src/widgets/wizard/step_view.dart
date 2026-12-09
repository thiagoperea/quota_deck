part of '../provider_wizard.dart';

extension _ProviderStepView on _ProviderWizardState {
  Widget _providerStep(QdPalette palette, ProviderId provider) {
    final guide = _guideFor(provider);
    final detection = widget.state.detectionFor(provider);
    // Tudo já conectado: o passo a passo de login vira ruído (pós-P22) —
    // a detecção é automática, a etapa vira confirmação.
    final allConnected =
        detection != null &&
        detection.surfaces.isNotEmpty &&
        detection.surfaces.every((s) => s.authenticated);
    final status = _statusFor(provider);
    final enabled = _isEnabled(provider);
    final checking = _checking.contains(provider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ProviderAvatar(provider: provider, size: 32),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    provider.displayName,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  _StatusChip(status: status),
                ],
              ),
            ),
            // Rótulo visível do switch (Ponto 16): antes só o Semantics dizia.
            Text(
              'No painel',
              style: TextStyle(color: palette.muted, fontSize: QdType.micro),
            ),
            const SizedBox(width: 8),
            Semantics(
              label: 'Mostrar ${provider.displayName} no painel',
              toggled: enabled,
              child: Switch(
                key: Key('wizard-toggle-${provider.name}'),
                value: enabled,
                onChanged: (value) => _setEnabled(provider, value),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          guide.summary,
          style: TextStyle(color: palette.muted, fontSize: 11, height: 1.45),
        ),
        if (!enabled) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: palette.panel2,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: palette.border),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.visibility_off_outlined,
                  size: 14,
                  color: palette.dim,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Desativado: fica fora do painel, dos resets e do tray.',
                    style: TextStyle(
                      color: palette.dim,
                      fontSize: QdType.micro,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        _sectionLabel(palette, 'SUPERFÍCIES DETECTADAS'),
        const SizedBox(height: 7),
        if (detection == null || detection.surfaces.isEmpty)
          Text(
            'Detecção ainda não rodou para este provedor.',
            style: TextStyle(color: palette.dim, fontSize: QdType.micro),
          )
        else
          for (final surface in detection.surfaces) ...[
            _SurfaceRow(surface: surface),
            const SizedBox(height: 6),
          ],
        if (!allConnected) ...[
          const SizedBox(height: 6),
          _sectionLabel(palette, 'COMO CONECTAR'),
          const SizedBox(height: 7),
          for (var i = 0; i < guide.steps.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _GuideStep(number: '${i + 1}', text: guide.steps[i]),
          ],
          if (guide.command != null) ...[
            const SizedBox(height: 10),
            _CommandBox(
              command: guide.command!,
              onCopy: () => _copy(guide.command!),
            ),
          ],
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            OutlinedButton.icon(
              key: Key('wizard-verify-${provider.name}'),
              onPressed: checking || widget.state.detecting
                  ? null
                  : () => unawaited(_verify(provider)),
              icon: checking
                  ? SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.green,
                      ),
                    )
                  : const Icon(Icons.refresh, size: 14),
              label: const Text('Detectar agora'),
              style: OutlinedButton.styleFrom(
                foregroundColor: palette.text,
                side: BorderSide(color: palette.borderStrong),
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: const TextStyle(
                  fontSize: QdType.small,
                  fontWeight: FontWeight.w600,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                checking ? 'Consultando…' : guide.hint,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.dim,
                  fontSize: QdType.meta,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
      ],
    );
  }

  Widget _sectionLabel(QdPalette palette, String text) {
    return Text(
      text,
      style: TextStyle(
        color: palette.dim,
        fontSize: QdType.micro,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.9,
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final _ProviderStatus status;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final (label, color) = switch (status) {
      _ProviderStatus.connected => ('conectado', palette.green),
      _ProviderStatus.credentialFound => (
        'credencial encontrada',
        palette.blue,
      ),
      _ProviderStatus.signInNeeded => ('login necessário', palette.yellow),
      _ProviderStatus.noData => ('sem dados', palette.blue),
      _ProviderStatus.notDetected => ('não detectado', palette.dim),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: QdType.micro,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SurfaceRow extends StatelessWidget {
  const _SurfaceRow({required this.surface});

  final SurfaceState surface;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final color = surface.authenticated
        ? palette.green
        : surface.installed
        ? palette.yellow
        : palette.dim;
    final state = surface.authenticated
        ? 'conectado'
        : surface.installed
        ? 'login necessário'
        : 'ausente';
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: palette.panel2,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Texto simples no mesmo tamanho do estado (pós-P22): o pill do
          // SurfaceChip picotava a hierarquia de labels da etapa. Largura
          // fixa: sem ela, "Desktop" e "CLI" quebravam a coluna do detalhe
          // em x diferentes (desalinhado, apontado pelo usuário no teste).
          SizedBox(
            width: 68,
            child: Semantics(
              label:
                  'Superfície ${surface.surface.label}, '
                  '${surface.authenticated
                      ? 'conectada'
                      : surface.installed
                      ? 'login necessário'
                      : 'ausente'}',
              excludeSemantics: true,
              child: Text(
                surface.surface.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: QdType.meta,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      state,
                      style: TextStyle(
                        color: color,
                        fontSize: QdType.meta,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (surface.version != null)
                      Text(
                        'v${surface.version}',
                        style: TextStyle(
                          color: palette.dim,
                          fontSize: QdType.micro,
                        ),
                      ),
                    if (!surface.live)
                      Text(
                        'histórico',
                        style: TextStyle(
                          color: palette.blue,
                          fontSize: QdType.micro,
                        ),
                      ),
                  ],
                ),
                if ((surface.reason ?? '').isNotEmpty)
                  Text(
                    surface.reason!,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: QdType.meta,
                      height: 1.3,
                    ),
                  ),
                if ((surface.location ?? '').isNotEmpty)
                  Text(
                    surface.location!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.dim,
                      fontSize: QdType.micro,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GuideStep extends StatelessWidget {
  const _GuideStep({required this.number, required this.text});

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 18,
          height: 18,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.panel2,
            shape: BoxShape.circle,
            border: Border.all(color: palette.border),
          ),
          child: Text(
            number,
            style: TextStyle(
              color: palette.muted,
              fontSize: QdType.micro,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: palette.muted,
              fontSize: QdType.small,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}

class _CommandBox extends StatelessWidget {
  const _CommandBox({required this.command, required this.onCopy});

  final String command;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
      decoration: BoxDecoration(
        color: palette.panel2,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              command,
              style: TextStyle(
                color: palette.green,
                fontSize: 11.5,
                fontFamily: 'monospace',
              ),
            ),
          ),
          IconButton(
            key: const Key('wizard-copy-command'),
            onPressed: onCopy,
            tooltip: 'Copiar comando',
            icon: Icon(Icons.copy, size: 14, color: palette.muted),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
