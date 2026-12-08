part of '../home_page.dart';

class _TrendPanel extends StatelessWidget {
  const _TrendPanel({required this.state, required this.compact});

  final AppState state;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final quota = state.tightest;
    final history = state.featuredHistory;
    final values =
        history?.samples.map((sample) => sample.usedPercent).toList() ??
        const <double>[];
    final samples = values.length;
    final collecting = samples < 3;
    final color = quota == null
        ? palette.green
        : QuotaBar.colorFor(context, quota.window.status);

    return _Panel(
      title: 'Tendência',
      trailing: quota == null
          ? '24 h'
          : '${quota.snapshot.provider.displayName} · ${quota.window.label}',
      compact: compact,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (collecting)
            Container(
              height: compact ? 42 : 54,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: palette.border),
                borderRadius: BorderRadius.circular(QdRadius.control),
              ),
              child: Text(
                samples == 0
                    ? 'Sem amostras ainda — a tendência aparece após 3 leituras.'
                    : 'Coletando amostras ($samples/3)…',
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.dim, fontSize: QdType.meta),
              ),
            )
          else
            Sparkline(values: values, color: color, height: compact ? 42 : 54),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _LegendDot(color: color),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            'uso',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: QdType.micro,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _LegendDot(color: palette.yellow),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            'atenção 80%',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: QdType.micro,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (!collecting && history?.etaHours != null)
                Flexible(
                  child: Text(
                    'ETA ${_formatEta(history!.etaHours)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.blue,
                      fontSize: QdType.micro,
                      fontWeight: FontWeight.w600,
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

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 6,
    height: 6,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
