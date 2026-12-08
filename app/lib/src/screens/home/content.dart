part of '../home_page.dart';

class _Content extends StatelessWidget {
  const _Content({
    required this.state,
    required this.compact,
    required this.onAuthAction,
    required this.keyFor,
  });

  final AppState state;
  final bool compact;
  final ValueChanged<ProviderSnapshot> onAuthAction;
  final GlobalKey Function(int index, ProviderSnapshot snapshot) keyFor;

  @override
  Widget build(BuildContext context) {
    final cards = [
      for (var index = 0; index < state.visibleSnapshots.length; index++)
        KeyedSubtree(
          key: keyFor(index, state.visibleSnapshots[index]),
          child: RepaintBoundary(
            child: ProviderCard(
              snapshot: state.visibleSnapshots[index],
              compact: compact,
              windows: state.windowsFor(
                state.visibleSnapshots[index],
                includeOnDemand: false,
              ),
              onDemandWindows: state.onDemandWindowsFor(
                state.visibleSnapshots[index],
              ),
              onRetry: () => unawaited(
                state.refresh(provider: state.visibleSnapshots[index].provider),
              ),
              onAuthAction: () => onAuthAction(state.visibleSnapshots[index]),
              onOpenWizard: () => unawaited(showProviderWizard(context)),
              onOpenCustomize: () => unawaited(showCustomizePage(context)),
            ),
          ),
        ),
    ];

    final side = [
      _ResetsPanel(state: state, compact: compact),
      SizedBox(height: compact ? 10 : 12),
      _TrendPanel(state: state, compact: compact),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        // 760 px: abaixo disso o painel lateral desce; acima, cabe ao lado.
        final wide = !compact && constraints.maxWidth >= 760;
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < cards.length; i++) ...[
                      if (i > 0) const SizedBox(height: 12),
                      cards[i],
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: side,
                ),
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) SizedBox(height: compact ? 10 : 12),
              cards[i],
            ],
            SizedBox(height: compact ? 12 : 16),
            ...side,
          ],
        );
      },
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.child,
    required this.compact,
    this.trailing,
  });

  final String title;
  final Widget child;
  final bool compact;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Container(
      padding: EdgeInsets.all(compact ? 11 : 13),
      decoration: BoxDecoration(
        color: palette.panel2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: compact ? QdType.small : QdType.body,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (trailing != null)
                Flexible(
                  child: Text(
                    trailing!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: palette.dim,
                      fontSize: QdType.micro,
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: compact ? 7 : 8),
          child,
        ],
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 20,
        vertical: compact ? 28 : 44,
      ),
      decoration: BoxDecoration(
        color: palette.panel2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        children: [
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
          const SizedBox(height: 14),
          Text(
            'Lendo credenciais locais…',
            style: TextStyle(
              color: palette.text,
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'OpenCode Go · Antigravity · Codex · Claude Code',
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.muted, fontSize: 10),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final version = state.meta?.version ?? appVersion;
    return Row(
      children: [
        const Spacer(),
        Text('v$version', style: TextStyle(color: palette.dim, fontSize: 9)),
      ],
    );
  }
}

String _decimal(double value) => value.toStringAsFixed(1).replaceAll('.', ',');
