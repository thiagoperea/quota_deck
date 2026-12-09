import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/fake_api.dart';

import 'package:quota_deck/src/api/quota_api.dart';
import 'package:quota_deck/src/screens/customize_page.dart';
import 'package:quota_deck/src/state/app_state.dart';
import 'package:quota_deck/src/theme.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

void main() {
  testWidgets('CustomizePage altera a visibilidade de uma janela', (
    tester,
  ) async {
    final state = AppState(
      FakeQuotaApi(config: AppConfig.defaults().copyWith(refreshSeconds: 0)),
    );
    addTearDown(state.dispose);
    await state.initialize();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildDarkTheme(),
          home: CustomizePage(state: state),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Personalizar painel'), findsOneWidget);
    expect(find.text('OpenCode'), findsOneWidget);

    final provider = state.visibleSnapshots.first;
    final windowId = provider.windows.first.id;

    await tester.tap(find.byTooltip('Editar janelas').first);
    await tester.pumpAndSettle();

    expect(find.text('GEMINI MODELS'), findsOneWidget);
    expect(find.text('CLAUDE MODELS'), findsOneWidget);

    final selector = find.byKey(Key('window-visibility-$windowId'));
    expect(selector, findsOneWidget);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oculta').last);
    await tester.pumpAndSettle();

    expect(
      state.config.visibilityFor(provider.provider, windowId),
      WindowVisibility.hidden,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('setas movem provedor e desabilitam nas pontas (Ponto 7)', (
    tester,
  ) async {
    final state = AppState(
      FakeQuotaApi(config: AppConfig.defaults().copyWith(refreshSeconds: 0)),
    );
    addTearDown(state.dispose);
    await state.initialize();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildDarkTheme(),
          home: CustomizePage(state: state),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final sorted = [...state.visibleSnapshots]
      ..sort(
        (a, b) => state.config
            .providerRank(a.provider)
            .compareTo(state.config.providerRank(b.provider)),
      );
    final first = sorted.first;
    final second = sorted[1];
    final last = sorted.last;

    // Pontas desabilitadas; meio habilitado com tooltip nomeado.
    expect(
      tester
          .widget<IconButton>(find.byKey(Key('move-up-${first.provider.name}')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(Key('move-down-${last.provider.name}')),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.byTooltip('Mover ${first.provider.displayName} para baixo'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(Key('move-down-${first.provider.name}')));
    await tester.pumpAndSettle();

    expect(state.config.providerOrder.first, second.provider.wireName);
    expect(state.visibleSnapshots.first.provider, second.provider);
    expect(tester.takeException(), isNull);
  });

  testWidgets('falha ao salvar reverte a tela e retry reaplica (Ponto 18)', (
    tester,
  ) async {
    final api = _FlakySaveApi();
    final state = AppState(api);
    addTearDown(state.dispose);
    await state.initialize();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildDarkTheme(),
          home: CustomizePage(state: state),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final provider = state.visibleSnapshots.first;
    final windowId = provider.windows.first.id;
    await tester.tap(find.byTooltip('Editar janelas').first);
    await tester.pumpAndSettle();

    final selector = find.byKey(Key('window-visibility-$windowId'));
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oculta').last);
    await tester.pumpAndSettle();

    // Save falhou: nada persistiu e a UI voltou pro último estado salvo.
    expect(
      state.config.visibilityFor(provider.provider, windowId),
      WindowVisibility.always,
    );
    expect(
      find.descendant(of: selector, matching: find.text('Sempre')),
      findsOneWidget,
    );
    expect(find.text('Tentar de novo'), findsOneWidget);

    api.fail = false;
    await tester.tap(find.text('Tentar de novo'));
    await tester.pumpAndSettle();
    expect(
      state.config.visibilityFor(provider.provider, windowId),
      WindowVisibility.hidden,
    );
    expect(tester.takeException(), isNull);
  });
}

class _FlakySaveApi extends FakeQuotaApi {
  _FlakySaveApi()
    : super(config: AppConfig.defaults().copyWith(refreshSeconds: 0));

  bool fail = true;

  @override
  Future<AppConfig> saveSettings(AppConfig config) async {
    if (fail) throw const ApiException('Falha simulada ao salvar.');
    return super.saveSettings(config);
  }
}
