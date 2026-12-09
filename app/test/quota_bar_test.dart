import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quota_deck/src/theme.dart';
import 'package:quota_deck/src/widgets/quota_bar.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

Future<void> _pumpBar(
  WidgetTester tester, {
  required double used,
  QuotaStatus? status,
  int? warningThreshold,
  int? criticalThreshold,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 220,
            child: QuotaBar(
              usedPercent: used,
              status: status,
              warningThreshold: warningThreshold,
              criticalThreshold: criticalThreshold,
            ),
          ),
        ),
      ),
    ),
  );
}

Color _fillColor(WidgetTester tester) {
  final container = tester.widget<Container>(
    find.byKey(const Key('quota-bar-fill')),
  );
  final decoration = container.decoration! as BoxDecoration;
  return decoration.color!;
}

void main() {
  testWidgets('QuotaBar fica verde abaixo de 80%', (tester) async {
    await _pumpBar(tester, used: 42);
    expect(_fillColor(tester), QdPalette.dark.green);
  });

  testWidgets('QuotaBar fica amarela em warning', (tester) async {
    await _pumpBar(tester, used: 85);
    expect(_fillColor(tester), QdPalette.dark.yellow);
  });

  testWidgets('QuotaBar fica vermelha em crítico', (tester) async {
    await _pumpBar(tester, used: 96);
    expect(_fillColor(tester), QdPalette.dark.red);
  });

  testWidgets('QuotaBar respeita status limited explícito', (tester) async {
    await _pumpBar(tester, used: 10, status: QuotaStatus.limited);
    expect(_fillColor(tester), QdPalette.dark.red);
  });

  testWidgets('QuotaBar limita valores acima de 100%', (tester) async {
    await _pumpBar(tester, used: 150);
    final fraction = tester.widget<FractionallySizedBox>(
      find.byType(FractionallySizedBox),
    );
    expect(fraction.widthFactor, 1);
  });

  testWidgets('QuotaBar usa limiares dados no fallback de status (Ponto 13)', (
    tester,
  ) async {
    // 75% seria "ok" no default 80/95, mas é warning com limiar 70.
    await _pumpBar(
      tester,
      used: 75,
      warningThreshold: 70,
      criticalThreshold: 90,
    );
    expect(_fillColor(tester), QdPalette.dark.yellow);
  });

  testWidgets('QuotaBar desenha ticks só com limiares dados (Ponto 13)', (
    tester,
  ) async {
    await _pumpBar(tester, used: 50);
    expect(find.byKey(const Key('quota-tick-warning')), findsNothing);
    expect(find.byKey(const Key('quota-tick-critical')), findsNothing);

    await _pumpBar(
      tester,
      used: 50,
      warningThreshold: 70,
      criticalThreshold: 90,
    );
    expect(find.byKey(const Key('quota-tick-warning')), findsOneWidget);
    expect(find.byKey(const Key('quota-tick-critical')), findsOneWidget);
    // Tick de 70% sobre barra de 220px: x ≈ 154.
    final box = tester.getTopLeft(find.byKey(const Key('quota-tick-warning')));
    final barLeft = tester.getTopLeft(find.byType(QuotaBar)).dx;
    expect(box.dx - barLeft, closeTo(154, 1));
  });

  testWidgets('QuotaBar anima o preenchimento até o valor novo (Ponto 22)', (
    tester,
  ) async {
    await _pumpBar(tester, used: 10);
    double factor() => tester
        .widget<FractionallySizedBox>(find.byType(FractionallySizedBox))
        .widthFactor!;

    expect(factor(), closeTo(0.1, 0.001));
    await _pumpBar(tester, used: 80);
    // Primeiro frame ainda animando a partir de 10%.
    expect(factor(), lessThan(0.8));
    await tester.pump(const Duration(milliseconds: 300));
    expect(factor(), closeTo(0.8, 0.001));
  });

  testWidgets('QuotaBar expõe valor acessível com vírgula pt-BR', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpBar(tester, used: 42.5);
    final node = tester.getSemantics(find.byType(QuotaBar));
    expect(node.label, contains('42,5 por cento usado'));
    handle.dispose();
  });
}
