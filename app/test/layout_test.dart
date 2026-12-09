import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/fake_api.dart';

import 'package:quota_deck/src/app.dart';
import 'package:quota_deck/src/state/app_state.dart';
import 'package:quota_deck/src/widgets/provider_card.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

Future<AppState> _pumpApp(
  WidgetTester tester, {
  required bool compact,
  required Size size,
  bool empty = false,
  bool onboarded = true,
  bool failRefresh = false,
  Set<ProviderId>? installed,
  FakeScenario? scenario,
  bool disableAllProviders = false,
  int? warningThreshold,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final state = AppState(
    FakeQuotaApi(
      empty: empty,
      installedProviders: installed,
      scenario: scenario,
      failRefresh: failRefresh,
      config: AppConfig.defaults().copyWith(
        theme: 'dark',
        refreshSeconds: 0,
        onboardingCompleted: onboarded,
        providers: disableAllProviders
            ? {for (final p in ProviderId.values) p.wireName: false}
            : null,
        warningThreshold: warningThreshold,
      ),
    ),
  );
  addTearDown(state.dispose);
  await state.initialize();
  await state.detectProviders();

  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: state,
      child: QuotaDeckApp(compactOverride: compact),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

void main() {
  Future<void> openHeaderMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('header-menu')));
    await tester.pumpAndSettle();
  }

  test('detecta compact por query string e rota', () {
    expect(isCompactUri(Uri.parse('http://localhost/?compact=1')), isTrue);
    expect(isCompactUri(Uri.parse('http://localhost/compact')), isTrue);
    expect(isCompactUri(Uri.parse('http://localhost/')), isFalse);
  });

  testWidgets('layout compacto empilha cards em ~420px', (tester) async {
    await _pumpApp(tester, compact: true, size: const Size(420, 900));

    expect(find.byKey(const Key('quota-deck-compact')), findsOneWidget);
    expect(find.byKey(const Key('header-refresh')), findsOneWidget);
    expect(find.byKey(const Key('header-menu')), findsOneWidget);
    expect(find.byKey(const Key('header-customize')), findsOneWidget);
    expect(find.byKey(const Key('provider-card-opencode')), findsOneWidget);
    expect(find.byKey(const Key('provider-card-claude')), findsOneWidget);
    expect(find.text('MAIOR FOLGA'), findsOneWidget);
    expect(find.text('PRÓXIMO RESET'), findsOneWidget);

    final claudeBottom = tester
        .getBottomLeft(find.byKey(const Key('provider-card-claude')))
        .dy;
    final resetsTop = tester.getTopLeft(find.text('Próximos resets')).dy;
    expect(resetsTop, greaterThan(claudeBottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('layout completo usa duas colunas em 1200px', (tester) async {
    await _pumpApp(tester, compact: false, size: const Size(1200, 900));

    expect(find.byKey(const Key('quota-deck-full')), findsOneWidget);
    expect(find.byKey(const Key('provider-card-opencode')), findsOneWidget);
    expect(find.byKey(const Key('provider-card-antigravity')), findsOneWidget);
    expect(find.byKey(const Key('provider-card-codex')), findsOneWidget);
    expect(find.byKey(const Key('provider-card-claude')), findsOneWidget);
    expect(
      find.text('fonte: sessão do Claude Desktop (ao vivo)'),
      findsNothing,
    );
    expect(find.text('Próximos resets'), findsOneWidget);
    // Painel de Tendência removido a pedido do usuário (pós-P22).
    expect(find.text('Tendência'), findsNothing);
    expect(find.text('FOLGA DA JANELA MENOS USADA'), findsOneWidget);
    expect(find.text('PRÓXIMO RESET'), findsOneWidget);
    expect(find.text('Melhor agora'), findsNothing);
    expect(find.text('100% local · sem telemetria'), findsNothing);

    final cardLeft = tester
        .getTopLeft(find.byKey(const Key('provider-card-opencode')))
        .dx;
    final resetsLeft = tester.getTopLeft(find.text('Próximos resets')).dx;
    expect(resetsLeft, greaterThan(cardLeft));
    expect(tester.takeException(), isNull);
  });

  testWidgets('layout compacto suporta textScale 1.5', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpApp(tester, compact: true, size: const Size(420, 900));

    expect(find.byKey(const Key('quota-deck-compact')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('janela de 320px com fonte 1.5 não estoura', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpApp(tester, compact: true, size: const Size(320, 400));

    expect(find.byKey(const Key('quota-deck-compact')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mini avisa quando o dado está velho/após falha', (tester) async {
    final state = await _pumpApp(
      tester,
      compact: true,
      size: const Size(380, 500),
      failRefresh: true,
    );
    await state.refresh();
    state.setMiniMode(true);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('mini-stale-strip')), findsOneWidget);
    expect(find.text('Tentar de novo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('header compacto mostra a idade do dado', (tester) async {
    await _pumpApp(tester, compact: true, size: const Size(420, 900));

    expect(find.byKey(const Key('header-age')), findsOneWidget);
    // Ponto 3: texto completo ("atualizado …"), não relativo solto.
    final headerAge = tester.widget<Text>(find.byKey(const Key('header-age')));
    expect(headerAge.data, contains('atualizado'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('KPI empilha em 320px com fonte ampliada', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpApp(tester, compact: true, size: const Size(320, 520));

    final folgaBottom = tester.getBottomLeft(find.text('MAIOR FOLGA')).dy;
    final resetTop = tester.getTopLeft(find.text('PRÓXIMO RESET')).dy;
    expect(
      resetTop,
      greaterThan(folgaBottom),
      reason: 'os KPIs devem empilhar para não truncar',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('botões do header cabem em 420', (tester) async {
    await _pumpApp(tester, compact: true, size: const Size(420, 900));

    for (final key in const [
      'header-refresh',
      'header-menu',
      'header-customize',
    ]) {
      final finder = find.byKey(Key(key));
      expect(finder, findsOneWidget);
      expect(tester.getTopLeft(finder).dx, lessThan(420));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('header fica fixo ao rolar o conteúdo (Ponto 9)', (tester) async {
    await _pumpApp(tester, compact: false, size: const Size(1200, 900));

    final before = tester.getTopLeft(find.byKey(const Key('header-refresh')));
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    final after = tester.getTopLeft(find.byKey(const Key('header-refresh')));

    expect(after.dy, lessThan(120), reason: 'refresh continua visível no topo');
    expect(after.dy, closeTo(before.dy, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ações do header por largura: rótulos em 1400, ícones em 1200', (
    tester,
  ) async {
    await _pumpApp(tester, compact: false, size: const Size(1400, 900));
    expect(find.text('Atualizar'), findsOneWidget);
    expect(find.text('Personalizar'), findsOneWidget);
    expect(find.text('Provedores'), findsOneWidget);
    expect(find.text('Configurações'), findsOneWidget);
    expect(find.byKey(const Key('header-menu')), findsNothing);
    expect(tester.takeException(), isNull);

    await _pumpApp(tester, compact: false, size: const Size(1200, 900));
    expect(find.byKey(const Key('header-wizard')), findsOneWidget);
    expect(find.byKey(const Key('header-settings')), findsOneWidget);
    expect(find.text('Provedores'), findsNothing);
    expect(find.byKey(const Key('header-menu')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('modo mini lista as janelas e abre o dashboard', (tester) async {
    final state = await _pumpApp(
      tester,
      compact: true,
      size: const Size(380, 500),
    );

    state.setMiniMode(true);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('quota-deck-mini')), findsOneWidget);
    expect(find.byKey(const Key('mini-open-dashboard')), findsOneWidget);
    expect(find.text('5 horas'), findsWidgets);
    expect(find.text('Semanal (7d)'), findsWidgets);
    // Ponto 1: mini também mostra restante (principal) + usado (secundário).
    expect(find.textContaining('% restantes'), findsWidgets);
    expect(find.textContaining('% usado'), findsWidgets);
    // Ponto 4: mini mostra reset absoluto+relativo.
    expect(find.textContaining('renova '), findsWidgets);
    expect(find.text('DISPONÍVEL'), findsNothing);
    expect(find.textContaining('v0.5'), findsNothing);
    expect(find.byKey(const Key('provider-card-opencode')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mini anuncia cada janela inteira ao leitor de tela (Ponto 15)', (
    tester,
  ) async {
    final state = await _pumpApp(
      tester,
      compact: true,
      size: const Size(380, 500),
    );
    final handle = tester.ensureSemantics();
    state.setMiniMode(true);
    await tester.pumpAndSettle();

    // Label único por janela ("<rótulo>: restam X%, Y% usado, …") em vez de
    // fragmentos soltos (rótulo, número, barra, meta) — igual ao card.
    expect(find.bySemanticsLabel(RegExp(r'restam [\d,]+%')), findsWidgets);
    handle.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('mini com auth mostra botão de renovar (Ponto 11)', (
    tester,
  ) async {
    final state = await _pumpApp(
      tester,
      compact: true,
      size: const Size(380, 500),
      scenario: FakeScenario.edgeCases,
    );

    state.setMiniMode(true);
    await tester.pumpAndSettle();

    // edgeCases traz Claude em 2 superfícies — botão em cada linha com auth.
    expect(find.byKey(const Key('mini-auth-claude')), findsWidgets);
    expect(find.textContaining('login necessário · renovar'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mini vazio distingue erro, nada detectado e tudo desativado', (
    tester,
  ) async {
    // Nada detectado: results vazio, sem erro.
    var state = await _pumpApp(
      tester,
      compact: true,
      size: const Size(380, 500),
      empty: true,
    );
    state.setMiniMode(true);
    await tester.pumpAndSettle();
    expect(find.text('Nenhum provedor detectado.'), findsOneWidget);
    expect(find.byKey(const Key('mini-empty-wizard')), findsOneWidget);
    expect(find.byKey(const Key('mini-empty-retry')), findsNothing);
    expect(find.byKey(const Key('mini-empty-settings')), findsNothing);
    expect(tester.takeException(), isNull);

    // Tudo desativado: snapshots existem, nenhum visível.
    state = await _pumpApp(
      tester,
      compact: true,
      size: const Size(380, 500),
      disableAllProviders: true,
    );
    state.setMiniMode(true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Nenhum provedor visível'), findsOneWidget);
    expect(find.byKey(const Key('mini-empty-settings')), findsOneWidget);
    expect(find.byKey(const Key('mini-empty-wizard')), findsNothing);
    expect(tester.takeException(), isNull);

    // Erro de carga: mensagem do erro + Tentar de novo.
    state = await _pumpApp(
      tester,
      compact: true,
      size: const Size(380, 500),
      scenario: FakeScenario.error,
    );
    state.setMiniMode(true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mini-empty-retry')), findsOneWidget);
    expect(find.byKey(const Key('mini-empty-wizard')), findsNothing);
    expect(find.text('Nenhum provedor detectado.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('faixa de atenção expande e destaca o card ao focar (Ponto 12)', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      compact: false,
      size: const Size(1200, 1600),
      scenario: FakeScenario.statuses,
    );

    final strip = find.byKey(const Key('attention-strip'));
    expect(strip, findsOneWidget);
    // Colapsada: 3 piores + toggle; Codex (warning, o menos grave) fica fora.
    expect(find.byKey(const Key('attention-toggle')), findsOneWidget);
    expect(find.text('+1 mais'), findsOneWidget);
    expect(
      find.descendant(of: strip, matching: find.textContaining('Codex')),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('attention-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('mostrar menos'), findsOneWidget);
    expect(
      find.descendant(of: strip, matching: find.textContaining('Codex')),
      findsOneWidget,
    );

    // Tocar numa linha foca o card com highlight temporário.
    await tester.tap(
      find.descendant(of: strip, matching: find.textContaining('Antigravity')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is ProviderCard &&
            w.snapshot.provider == ProviderId.antigravity &&
            w.highlighted,
      ),
      findsOneWidget,
    );

    // O highlight expira sozinho (~1,4s).
    await tester.pump(const Duration(milliseconds: 1500));
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is ProviderCard &&
            w.snapshot.provider == ProviderId.antigravity &&
            w.highlighted,
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('estados extremos renderizam todos os cards', (tester) async {
    await _pumpApp(
      tester,
      compact: false,
      size: const Size(1200, 1600),
      scenario: FakeScenario.edgeCases,
    );

    expect(find.byKey(const Key('provider-card-claude')), findsWidgets);
    expect(find.byKey(const Key('provider-card-opencode')), findsWidgets);
    expect(find.text('Credencial ausente'), findsWidgets);
    expect(find.text('Não instalado'), findsWidgets);
    expect(find.textContaining('Créditos'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onboarding mostra comandos quando não há provedores', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      compact: false,
      size: const Size(1200, 900),
      empty: true,
    );

    expect(find.byKey(const Key('onboarding-card')), findsOneWidget);
    // Claim de privacidade preciso (Ponto 5): sem telemetria/servidor
    // nosso, credencial só ao provedor, update-check desligável.
    expect(
      find.textContaining('Sem telemetria e sem servidor nosso'),
      findsOneWidget,
    );
    expect(find.text('Nenhum provedor detectado'), findsOneWidget);
    expect(find.text('opencode'), findsOneWidget);
    expect(find.text('codex'), findsOneWidget);
    expect(find.textContaining('sessão do app'), findsOneWidget);
    expect(find.text('Tentar de novo'), findsOneWidget);
    // Ponto 16: um primário só no onboarding (o assistente guia).
    expect(
      find.descendant(
        of: find.byKey(const Key('onboarding-card')),
        matching: find.byType(FilledButton),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings abre a bottom sheet pelo header', (tester) async {
    await _pumpApp(tester, compact: true, size: const Size(420, 900));

    await openHeaderMenu(tester);
    await tester.tap(find.byKey(const Key('header-settings')));
    await tester.pumpAndSettle();

    expect(find.text('Configurações'), findsOneWidget);
    expect(find.byKey(const Key('settings-save')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('primeira execução com tudo conectado abre o resumo', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      compact: true,
      size: const Size(420, 900),
      onboarded: false,
    );

    expect(find.byKey(const Key('provider-wizard')), findsOneWidget);
    expect(find.text('Configurar provedores'), findsOneWidget);
    expect(find.text('Tudo pronto'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('erro de carga não abre o assistente por cima do erro', (
    tester,
  ) async {
    final state = await _pumpApp(
      tester,
      compact: true,
      size: const Size(420, 900),
      onboarded: false,
      scenario: FakeScenario.error,
    );

    expect(find.byKey(const Key('provider-wizard')), findsNothing);
    expect(
      find.textContaining('Falha simulada ao carregar o resumo'),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
    // Falha no carregamento agenda nova tentativa com backoff e o polling;
    // encerra os timers antes da checagem de timers pendentes do teste.
    expect(state.hasPendingInitRetry, isTrue);
    await state.shutdown();
  });

  testWidgets('fechar o assistente marca o onboarding como concluído', (
    tester,
  ) async {
    final state = await _pumpApp(
      tester,
      compact: true,
      size: const Size(420, 900),
      onboarded: false,
    );

    expect(find.byKey(const Key('provider-wizard')), findsOneWidget);
    await tester.tap(find.byKey(const Key('wizard-close')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('provider-wizard')), findsNothing);
    expect(state.config.onboardingCompleted, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'fechar o assistente sem nada ligado não conclui o onboarding (Ponto 16)',
    (tester) async {
      final state = await _pumpApp(
        tester,
        compact: false,
        size: const Size(1200, 900),
        onboarded: true,
        installed: const {},
      );
      // Desliga tudo DEPOIS do pump e reabre o onboarding como pendente.
      // installed:{} evita o auto-enable do detectProviders ao abrir.
      await state.saveSettings(
        state.config.copyWith(
          onboardingCompleted: false,
          providers: {for (final p in ProviderId.values) p.wireName: false},
        ),
      );
      await tester.tap(find.byKey(const Key('header-wizard')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('provider-wizard')), findsOneWidget);
      await tester.tap(find.byKey(const Key('wizard-close')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('provider-wizard')), findsNothing);
      expect(state.config.onboardingCompleted, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('primeira execução sem nada instalado cai no resumo', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      compact: true,
      size: const Size(420, 900),
      empty: true,
      onboarded: false,
      installed: const {},
    );

    expect(find.byKey(const Key('provider-wizard')), findsOneWidget);
    expect(find.text('Nenhuma ferramenta detectada'), findsOneWidget);
    expect(find.byKey(const Key('wizard-redetect')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('assistente abre durante a detecção e atualiza ao concluir', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final gate = Completer<void>();
    final state = AppState(
      FakeQuotaApi(
        config: AppConfig.defaults().copyWith(
          theme: 'dark',
          refreshSeconds: 0,
          onboardingCompleted: true,
        ),
        detectGate: gate,
      ),
    );
    addTearDown(state.dispose);
    await state.initialize();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: QuotaDeckApp(compactOverride: true),
      ),
    );
    await tester.pumpAndSettle();

    await openHeaderMenu(tester);
    await tester.tap(find.byKey(const Key('header-wizard')));
    // Sem pumpAndSettle aqui: com a detecção pendente o wizard mostra um
    // indicador contínuo, que nunca "assenta".
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final wizard = find.byKey(const Key('provider-wizard'));
    expect(wizard, findsOneWidget);
    // Detecção ainda em andamento: resumo vazio, sem travar a abertura.
    expect(find.text('Nenhuma ferramenta detectada'), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: wizard, matching: find.text('OpenCode')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('assistente lista só provedores detectados', (tester) async {
    await _pumpApp(
      tester,
      compact: true,
      size: const Size(420, 900),
      onboarded: false,
      installed: {ProviderId.opencode, ProviderId.claude},
      scenario: FakeScenario.edgeCases,
    );

    expect(find.byKey(const Key('provider-wizard')), findsOneWidget);
    final wizard = find.byKey(const Key('provider-wizard'));
    expect(
      find.descendant(of: wizard, matching: find.text('OpenCode')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: wizard, matching: find.text('Claude')),
      findsNothing,
    );
    expect(
      find.descendant(of: wizard, matching: find.text('Antigravity')),
      findsNothing,
    );

    // opencode -> claude -> resumo
    await tester.tap(find.byKey(const Key('wizard-next')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: wizard, matching: find.text('Claude')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('wizard-next')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('wizard-show-all')), findsOneWidget);
    // Recolhido: não detectados fora das linhas; expandir mostra no lugar
    // sem reiniciar o wizard (pós-P22).
    expect(
      find.descendant(of: wizard, matching: find.text('Antigravity')),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('wizard-show-all')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: wizard, matching: find.text('Antigravity')),
      findsOneWidget,
    );
    expect(find.text('Mostrar menos'), findsOneWidget);
    await tester.tap(find.byKey(const Key('wizard-show-all')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: wizard, matching: find.text('Antigravity')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('assistente percorre provedores e desativa um do painel', (
    tester,
  ) async {
    await _pumpApp(tester, compact: false, size: const Size(1200, 900));

    // Ponto 9: a 1200px o Assistente é botão visível (tier de ícones),
    // sem precisar abrir o menu "…".
    await tester.tap(find.byKey(const Key('header-wizard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('provider-wizard')), findsOneWidget);
    // Etapa do OpenCode já conectado: sem passo a passo de login (pós-P22).
    expect(find.text('COMO CONECTAR'), findsNothing);
    // Coluna do detalhe alinhada entre Desktop/CLI (rótulo de largura fixa).
    final desktopReason = tester.getTopLeft(
      find.text('Superfície sintética para testes de UI.'),
    );
    final cliReason = tester.getTopLeft(find.text('CLI sintética.'));
    expect(cliReason.dx, closeTo(desktopReason.dx, 0.5));

    await tester.tap(find.byKey(const Key('wizard-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wizard-next')));
    await tester.pumpAndSettle();

    // Switch com rótulo visível "No painel" (Ponto 16).
    expect(find.text('No painel'), findsWidgets);
    expect(find.byKey(const Key('wizard-toggle-codex')), findsOneWidget);
    await tester.tap(find.byKey(const Key('wizard-toggle-codex')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('wizard-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wizard-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wizard-next')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('provider-card-codex')), findsNothing);
    expect(find.byKey(const Key('provider-card-opencode')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resets com o mesmo rótulo mostram o grupo', (tester) async {
    await _pumpApp(
      tester,
      compact: false,
      size: const Size(1200, 900),
      scenario: FakeScenario.edgeCases,
    );

    expect(
      find.textContaining('GEMINI MODELS'),
      findsWidgets,
      reason: 'grupo precisa aparecer para desambiguar "5 horas"',
    );
    expect(tester.takeException(), isNull);
  });
}
