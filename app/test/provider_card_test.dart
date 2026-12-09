import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quota_deck/src/theme.dart';
import 'package:quota_deck/src/widgets/provider_card.dart';
import 'package:quota_deck/src/widgets/quota_bar.dart';
import 'package:quota_deck/src/widgets/status_badge.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

import 'support/fixtures.dart';

Future<void> _pumpCard(
  WidgetTester tester,
  ProviderSnapshot snapshot, {
  VoidCallback? onAuthAction,
  List<QuotaWindow>? windows,
  List<QuotaWindow> onDemandWindows = const [],
  bool forceStale = false,
  VoidCallback? onRetry,
  bool refreshing = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: 380,
            child: ProviderCard(
              snapshot: snapshot,
              onRetry: onRetry ?? () {},
              onAuthAction: onAuthAction,
              windows: windows,
              onDemandWindows: onDemandWindows,
              forceStale: forceStale,
              refreshing: refreshing,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('ProviderCard renderiza nome, plano, janelas e barras', (
    tester,
  ) async {
    final snapshot = testSnapshot(
      // Confiança média: rodapé condicional aparece (faxina pós-P4).
      confidence: Confidence.medium,
      windows: [
        testWindow(id: 'rolling-5h', label: 'Rolling 5h', used: 4),
        testWindow(id: 'weekly', label: 'Semanal (7d)', used: 21),
      ],
    );
    await _pumpCard(tester, snapshot);

    expect(find.text('OpenCode'), findsOneWidget);
    expect(find.text('Go'), findsOneWidget);
    expect(find.text('Rolling 5h'), findsOneWidget);
    expect(find.text('Semanal (7d)'), findsOneWidget);
    // Ponto 1: restante é o número principal; usado fica visível abaixo.
    expect(find.text('79% restantes'), findsOneWidget);
    expect(find.textContaining('21% usado'), findsOneWidget);
    // Ponto 3: rodapé de frescor sempre visível, mesmo com dado fresco.
    expect(find.textContaining('atualizado agora'), findsOneWidget);
    expect(find.byType(QuotaBar), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'número "% restantes" segue a cor do status, igual ao mini (Ponto 13)',
    (tester) async {
      await _pumpCard(tester, testSnapshot(windows: [testWindow(used: 96)]));
      final critical = tester.widget<Text>(find.text('4% restantes'));
      expect(critical.style!.color, QdPalette.dark.red);

      await _pumpCard(tester, testSnapshot(windows: [testWindow(used: 10)]));
      final ok = tester.widget<Text>(find.text('90% restantes'));
      expect(ok.style!.color, QdPalette.dark.green);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('fonte do OpenCode é a API, não o banco local (Ponto 14)', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      testSnapshot(
        confidence: Confidence.medium,
        sourceId: 'opencode-db',
        windows: [testWindow(used: 10)],
      ),
    );
    expect(find.textContaining('API do OpenCode · atualizado'), findsOneWidget);
    expect(find.textContaining('banco local'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('badge anuncia dado desatualizado ao leitor de tela (Ponto 15)', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpCard(
      tester,
      testSnapshot(windows: [testWindow(used: 10)]),
      forceStale: true,
    );
    final node = tester.getSemantics(find.byType(StatusBadge));
    expect(node.label, contains('dado desatualizado'));
    handle.dispose();
  });

  testWidgets('alvo dos botões do painel de auth é ≥40px (Ponto 15)', (
    tester,
  ) async {
    final snapshot = testSnapshot(
      provider: ProviderId.claude,
      windows: const [],
      errors: const [
        QdeckErrorInfo(code: 'AUTH_EXPIRED', message: 'Token expirado.'),
      ],
    );
    await _pumpCard(tester, snapshot, onAuthAction: () {});
    final button = find.widgetWithText(TextButton, 'Como renovar');
    expect(tester.getSize(button).height, greaterThanOrEqualTo(40));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'créditos: saldo 0 aparece e moeda nula não vira BRL (Ponto 22)',
    (tester) async {
      await _pumpCard(
        tester,
        testSnapshot(
          windows: [testWindow(used: 10)],
          credits: const CreditsInfo(
            hasCredits: true,
            unlimited: false,
            balance: 0,
          ),
        ),
      );
      expect(find.text('Saldo: 0,00'), findsOneWidget);
      expect(find.textContaining('R\$'), findsNothing);

      await _pumpCard(
        tester,
        testSnapshot(
          windows: [testWindow(used: 10)],
          credits: const CreditsInfo(
            hasCredits: true,
            unlimited: false,
            balance: 12.5,
            currency: 'USD',
          ),
        ),
      );
      expect(find.textContaining('12,50'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('botão de refresh do card chama onRetry e trava em busy', (
    tester,
  ) async {
    var taps = 0;
    await _pumpCard(
      tester,
      testSnapshot(windows: [testWindow(used: 10)]),
      onRetry: () => taps++,
    );

    final button = find.byKey(const Key('card-refresh-opencode'));
    expect(button, findsOneWidget);
    expect(find.byTooltip('Atualizar OpenCode'), findsOneWidget);
    await tester.tap(button);
    expect(taps, 1);

    // Em andamento: botão desabilitado (sem segundo disparo).
    await _pumpCard(
      tester,
      testSnapshot(windows: [testWindow(used: 10)]),
      onRetry: () => taps++,
      refreshing: true,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('card-refresh-opencode')))
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('restante exibido é 100 − usado, não o remainingPercent cru', (
    tester,
  ) async {
    final window = testWindow(
      id: 'weekly',
      label: 'Semanal (7d)',
      used: 58.5,
    ).copyWith(remainingPercent: 99);
    await _pumpCard(tester, testSnapshot(windows: [window]));

    expect(find.text('41,5% restantes'), findsOneWidget);
    expect(find.textContaining('58,5% usado'), findsOneWidget);
    expect(find.text('99% restantes'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reset mostra absoluto+relativo; vencido e não informado', (
    tester,
  ) async {
    final now = DateTime.now();
    await _pumpCard(
      tester,
      testSnapshot(
        windows: [
          testWindow(
            id: 'future',
            label: 'Futura',
            used: 4,
            resetsAt: now.add(const Duration(hours: 2, minutes: 13)),
          ),
          testWindow(
            id: 'past',
            label: 'Vencida',
            used: 10,
            resetsAt: now.subtract(const Duration(minutes: 25)),
          ),
          const QuotaWindow(
            id: 'none',
            label: 'Sem fonte de reset',
            kind: WindowKind.weekly,
            usedPercent: 0,
            remainingPercent: 100,
            resetsAt: null,
            status: QuotaStatus.ok,
            source: SourceKind.api,
          ),
        ],
      ),
    );

    // Faxina pós-P4: visível só o absoluto; relativo fica em semantics.
    expect(find.textContaining('renova '), findsWidgets);
    expect(find.textContaining('reset era '), findsOneWidget);
    expect(find.textContaining('renovação não informada'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('badge elege a pior por severidade, não por maior %', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      testSnapshot(
        windows: [
          testWindow(id: 'weekly', label: 'Semanal (7d)', used: 62),
          testWindow(
            id: 'five',
            label: '5 horas',
            used: 20,
            status: QuotaStatus.limited,
          ),
        ],
      ),
    );

    expect(find.text('limite'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('badge ignora janela fora das visíveis (oculta)', (tester) async {
    final visible = testWindow(id: 'weekly', label: 'Semanal (7d)', used: 10);
    await _pumpCard(
      tester,
      testSnapshot(
        windows: [
          visible,
          testWindow(
            id: 'hidden-crit',
            label: 'Oculta crítica',
            used: 97,
            status: QuotaStatus.critical,
          ),
        ],
      ),
      // AppState já filtra ocultas: o card só recebe as de risco.
      windows: [visible],
    );

    expect(find.text('ok'), findsOneWidget);
    expect(find.text('crítico'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('badge de auth cobre PERMISSION_DENIED (hasAuthError)', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      testSnapshot(
        windows: [testWindow(used: 10)],
        errors: const [
          QdeckErrorInfo(
            code: 'PERMISSION_DENIED',
            message: 'O sistema negou acesso à credencial.',
            retryable: false,
          ),
        ],
      ),
    );

    expect(find.text('renovar login'), findsOneWidget);
    // Ponto 8: painel de auth por código — permissão negada não é
    // "sessão expirada" e não oferece "Já renovei".
    expect(find.text('Acesso negado à credencial'), findsOneWidget);
    expect(find.text('Sessão expirada'), findsNothing);
    expect(find.text('Já renovei'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('erro sem assinatura não oferece Tentar inútil (Ponto 8)', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      testSnapshot(
        windows: const [],
        errors: const [
          QdeckErrorInfo(
            code: 'NO_SUBSCRIPTION',
            message: 'Conta sem assinatura ativa.',
            retryable: false,
          ),
        ],
      ),
    );

    expect(find.text('Sem assinatura'), findsOneWidget);
    expect(find.text('Tentar'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProviderCard agrupa janelas do Antigravity', (tester) async {
    final snapshot = testSnapshot(
      provider: ProviderId.antigravity,
      plan: 'Pro',
      windows: [
        testWindow(
          id: 'gemini-5h',
          label: '5 horas',
          group: 'Gemini Models',
          used: 12,
        ),
        testWindow(
          id: 'gemini-weekly',
          label: 'Semanal (7d)',
          group: 'Gemini Models',
          used: 4,
        ),
        testWindow(
          id: '3p-weekly',
          label: 'Semanal (7d)',
          group: 'Claude Models',
          used: 0,
        ),
      ],
    );
    await _pumpCard(tester, snapshot);

    expect(find.text('GEMINI MODELS'), findsOneWidget);
    expect(find.text('CLAUDE MODELS'), findsOneWidget);
    expect(find.byType(QuotaBar), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProviderCard mostra painel de auth e botão do Claude', (
    tester,
  ) async {
    var tapped = false;
    final snapshot = testSnapshot(
      provider: ProviderId.claude,
      plan: 'pro',
      windows: const [],
      stale: true,
      confidence: Confidence.low,
      errors: const [
        QdeckErrorInfo(
          code: 'AUTH_EXPIRED',
          message: 'Token do Claude Code expirado.',
          retryable: false,
        ),
      ],
    );
    await _pumpCard(tester, snapshot, onAuthAction: () => tapped = true);

    expect(find.text('Sessão expirada'), findsOneWidget);
    expect(find.text('Como renovar'), findsOneWidget);
    expect(find.byKey(const Key('auth-panel-claude')), findsOneWidget);
    expect(find.text('desatualizado'), findsOneWidget);

    await tester.tap(find.text('Como renovar'));
    await tester.pump();
    expect(tapped, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProviderCard mostra "não instalado" com CTA do assistente', (
    tester,
  ) async {
    var wizard = false;
    final snapshot = testSnapshot(
      provider: ProviderId.codex,
      windows: const [],
      errors: const [
        QdeckErrorInfo(
          code: 'NOT_INSTALLED',
          message: 'Codex não encontrado nesta máquina.',
          retryable: false,
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: 380,
              child: ProviderCard(
                snapshot: snapshot,
                onOpenWizard: () => wizard = true,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Não instalado'), findsOneWidget);
    expect(find.text('Abrir assistente'), findsOneWidget);
    await tester.tap(find.text('Abrir assistente'));
    expect(wizard, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProviderCard mostra erro comum sem quebrar', (tester) async {
    final snapshot = testSnapshot(
      provider: ProviderId.codex,
      windows: const [],
      errors: const [
        QdeckErrorInfo(
          code: 'NETWORK',
          message: 'Falha de rede ao consultar o Codex.',
          retryable: true,
        ),
      ],
    );
    await _pumpCard(tester, snapshot);

    // Faxina visual pós-teste do usuário: título por código, badge
    // "erro" único (sem "ok" verde do cache) e botão rotulado por inteiro.
    expect(find.text('Sem conexão'), findsOneWidget);
    expect(find.text('erro'), findsOneWidget);
    expect(find.text('Tentar de novo'), findsOneWidget);
    expect(
      find.textContaining('Falha de rede ao consultar o Codex.'),
      findsOneWidget,
    );
    expect(find.byType(QuotaBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProviderCard mostra janelas sob demanda atrás do botão', (
    tester,
  ) async {
    final always = testWindow(id: 'rolling-5h', label: '5 horas', used: 4);
    final onDemand = testWindow(id: 'weekly', label: 'Semanal (7d)', used: 21);
    final snapshot = testSnapshot(windows: [always, onDemand]);
    await _pumpCard(
      tester,
      snapshot,
      windows: [always],
      onDemandWindows: [onDemand],
    );

    expect(find.text('5 horas'), findsOneWidget);
    expect(find.text('Semanal (7d)'), findsNothing);
    expect(find.text('Mostrar mais (1)'), findsOneWidget);

    await tester.tap(find.text('Mostrar mais (1)'));
    await tester.pump();

    expect(find.text('Semanal (7d)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProviderCard avisa quando todas as janelas estão ocultas', (
    tester,
  ) async {
    final snapshot = testSnapshot(
      windows: [testWindow(id: 'rolling-5h', label: '5 horas', used: 4)],
    );
    await _pumpCard(tester, snapshot, windows: const []);

    expect(
      find.textContaining('Todas as janelas estão ocultas'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('falha de atualização marca o card como desatualizado', (
    tester,
  ) async {
    final snapshot = testSnapshot(
      windows: [testWindow(id: 'rolling-5h', label: 'Rolling 5h', used: 4)],
    );
    await _pumpCard(tester, snapshot, forceStale: true);

    expect(find.text('desatualizado'), findsOneWidget);
    // Ponto 3: rodapé stale diz desde quando o dado é.
    expect(find.textContaining('desatualizado agora'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
