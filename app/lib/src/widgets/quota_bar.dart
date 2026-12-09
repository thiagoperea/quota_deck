import 'package:material_ui/material_ui.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

import '../theme.dart';

/// Barra horizontal de uso (0–100%). A cor segue o status da janela.
///
/// Com [warningThreshold]/[criticalThreshold] dados, desenha ticks nesses
/// pontos (Ponto 13) e os usa no fallback de status — sem eles, vale o
/// default histórico 80/95 do `statusForUsed`.
///
/// O preenchimento anima até o valor novo a cada refresh (Ponto 22),
/// respeitando "reduzir movimento" via [QdMotion].
class QuotaBar extends StatefulWidget {
  const QuotaBar({
    super.key,
    required this.usedPercent,
    this.status,
    this.height = 6,
    this.color,
    this.warningThreshold,
    this.criticalThreshold,
  });

  final double usedPercent;
  final QuotaStatus? status;
  final double height;
  final Color? color;
  final int? warningThreshold;
  final int? criticalThreshold;

  static Color colorFor(BuildContext context, QuotaStatus status) {
    final palette = QdPalette.of(context);
    return switch (status) {
      QuotaStatus.ok => palette.green,
      QuotaStatus.warning => palette.yellow,
      QuotaStatus.critical || QuotaStatus.limited => palette.red,
      QuotaStatus.unknown => palette.dim,
    };
  }

  @override
  State<QuotaBar> createState() => _QuotaBarState();
}

class _QuotaBarState extends State<QuotaBar> {
  double _fromFraction = 0;

  double get _fraction => clampPercent(widget.usedPercent) / 100;

  @override
  void initState() {
    super.initState();
    _fromFraction = _fraction;
  }

  @override
  void didUpdateWidget(QuotaBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _fromFraction = clampPercent(oldWidget.usedPercent) / 100;
  }

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final effectiveStatus =
        widget.status ??
        statusForUsed(
          widget.usedPercent,
          warningThreshold: widget.warningThreshold ?? 80,
          criticalThreshold: widget.criticalThreshold ?? 95,
        );
    final fillColor =
        widget.color ?? QuotaBar.colorFor(context, effectiveStatus);
    final value = clampPercent(widget.usedPercent);
    final fraction = value / 100;
    final height = widget.height;

    return Semantics(
      label: '${formatPercent(value)} por cento usado',
      value: '${formatPercent(value)}%',
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: LayoutBuilder(
          builder: (context, constraints) => ClipRRect(
            borderRadius: BorderRadius.circular(height),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: palette.borderStrong.withValues(alpha: 0.45)),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: _fromFraction, end: fraction),
                    duration: QdMotion.of(
                      context,
                      const Duration(milliseconds: 250),
                    ),
                    curve: Curves.easeOut,
                    builder: (context, animated, child) => FractionallySizedBox(
                      widthFactor: animated.clamp(0.0, 1.0),
                      heightFactor: 1,
                      child: child,
                    ),
                    child: Container(
                      key: const Key('quota-bar-fill'),
                      decoration: BoxDecoration(
                        color: fillColor,
                        borderRadius: BorderRadius.circular(height),
                        // Largura zero + sombra = ponto colorido no início da
                        // barra vazia.
                        boxShadow: fraction <= 0.001
                            ? null
                            : [
                                BoxShadow(
                                  color: fillColor.withValues(alpha: 0.35),
                                  blurRadius: 6,
                                  spreadRadius: -2,
                                ),
                              ],
                      ),
                    ),
                  ),
                ),
                // Ticks dos limiares (Ponto 13): onde a cor muda, visível
                // sobre o trilho e sobre o preenchimento.
                if (widget.warningThreshold != null)
                  _tick(
                    constraints.maxWidth,
                    widget.warningThreshold!,
                    palette,
                    const Key('quota-tick-warning'),
                  ),
                if (widget.criticalThreshold != null)
                  _tick(
                    constraints.maxWidth,
                    widget.criticalThreshold!,
                    palette,
                    const Key('quota-tick-critical'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tick(double maxWidth, int percent, QdPalette palette, Key key) {
    final x = (maxWidth * percent / 100).clamp(1.0, maxWidth - 3);
    return Positioned(
      left: x,
      top: 0,
      bottom: 0,
      width: 2,
      child: ColoredBox(key: key, color: palette.text.withValues(alpha: 0.35)),
    );
  }
}
