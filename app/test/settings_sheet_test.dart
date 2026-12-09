import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/fake_api.dart';

import 'package:quota_deck/src/state/app_state.dart';
import 'package:quota_deck/src/theme.dart';
import 'package:quota_deck/src/widgets/settings_sheet.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

Future<AppState> _state({
  bool failSettings = false,
  Set<ProviderId>? installed,
}) async {
  final state = AppState(
    FakeQuotaApi(
      failSettings: failSettings,
      installedProviders: installed,
      config: AppConfig.defaults().copyWith(theme: 'dark', refreshSeconds: 0),
    ),
  );
  await state.initialize();
  await state.detectProviders();
  return state;
}

Future<void> _pumpSheet(WidgetTester tester, AppState state) async {
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const Key('open-settings'),
                onPressed: () => showSettingsSheet(context),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('open-settings')));
  await tester.pumpAndSettle();
}

/// Refresh que só termina quando o teste manda.
class _SlowRefreshApi extends FakeQuotaApi {
  _SlowRefreshApi()
    : super(
        config: AppConfig.defaults().copyWith(theme: 'dark', refreshSeconds: 0),
      );

  Completer<void>? gate;

  @override
  Future<SnapshotEnvelope> refresh({
    ProviderId? provider,
    bool forceDetect = false,
  }) async {
    final pending = gate;
    if (pending != null) await pending.future;
    return super.refresh(provider: provider, forceDetect: forceDetect);
  }
}

void main() {
  testWidgets('salvar fecha o sheet sem esperar o refresh completo', (
    tester,
  ) async {
    final api = _SlowRefreshApi();
    final state = AppState(api);
    await state.initialize();
    await state.detectProviders();
    await _pumpSheet(tester, state);

    api.gate = Completer<void>();
    await tester.ensureVisible(find.byKey(const Key('settings-refresh-120')));
    await tester.tap(find.byKey(const Key('settings-refresh-120')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('settings-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-save')), findsNothing);
    expect(state.refreshing, isTrue, reason: 'refresh segue em segundo plano');
    expect(state.config.refreshSeconds, 120);

    api.gate!.complete();
    await tester.pumpAndSettle();
    expect(state.refreshing, isFalse);
    state.dispose();
  });

  testWidgets('preview de tema descartado volta ao tema salvo', (tester) async {
    final state = await _state();
    await _pumpSheet(tester, state);

    await tester.ensureVisible(find.byKey(const Key('settings-theme-light')));
    await tester.tap(find.byKey(const Key('settings-theme-light')));
    await tester.pump();
    expect(state.themeMode, ThemeMode.light);
    expect(state.config.theme, 'dark', reason: 'preview não toca no config');

    await tester.tap(find.byKey(const Key('settings-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-discard')));
    await tester.pumpAndSettle();
    expect(state.themeMode, ThemeMode.dark);
    state.dispose();
  });

  testWidgets('SettingsSheet alterna provedor, refresh e salva', (
    tester,
  ) async {
    final state = await _state();
    await _pumpSheet(tester, state);

    expect(find.text('Configurações'), findsOneWidget);
    expect(find.text('OpenCode'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-provider-opencode')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('settings-refresh-120')));
    await tester.tap(find.byKey(const Key('settings-refresh-120')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('settings-theme-light')));
    await tester.tap(find.byKey(const Key('settings-theme-light')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('settings-save')));
    await tester.pumpAndSettle();

    expect(find.text('Descartar alterações?'), findsNothing);
    expect(find.byKey(const Key('settings-save')), findsNothing);
    expect(state.config.refreshSeconds, 120);
    expect(state.config.theme, 'light');
    expect(state.config.isEnabled(ProviderId.opencode), isFalse);
    expect(state.error, isNull);

    // Evita timer periódico pendente no fim do teste.
    state.dispose();
  });

  testWidgets('SettingsSheet descarta mudanças ao fechar', (tester) async {
    final state = await _state();
    await _pumpSheet(tester, state);

    await tester.tap(find.byKey(const Key('settings-provider-opencode')));
    await tester.pump();
    expect(state.config.isEnabled(ProviderId.opencode), isTrue);

    await tester.tap(find.byKey(const Key('settings-close')));
    await tester.pumpAndSettle();
    expect(find.text('Descartar alterações?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings-discard')));
    await tester.pumpAndSettle();

    expect(state.config.isEnabled(ProviderId.opencode), isTrue);
    state.dispose();
  });

  testWidgets('SettingsSheet mostra erro ao falhar o salvamento', (
    tester,
  ) async {
    final state = await _state(failSettings: true);
    await _pumpSheet(tester, state);

    await tester.tap(find.byKey(const Key('settings-provider-opencode')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('settings-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Falha simulada ao salvar'), findsOneWidget);
    expect(find.byKey(const Key('settings-save')), findsOneWidget);

    state.dispose();
  });

  testWidgets('lista só provedores detectados e resume em uma linha', (
    tester,
  ) async {
    final state = await _state(installed: {ProviderId.opencode});
    await state.saveSettings(
      state.config.copyWith(providers: {'codex': false, 'claude': false}),
    );
    await _pumpSheet(tester, state);

    expect(find.byKey(const Key('settings-provider-opencode')), findsOneWidget);
    expect(find.byKey(const Key('settings-provider-codex')), findsNothing);
    expect(find.byKey(const Key('settings-provider-claude')), findsNothing);
    expect(
      find.textContaining('Não detectado:'),
      findsOneWidget,
      reason: 'não detectados aparecem só como nota (Ponto 16)',
    );
    expect(find.textContaining('conectado'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  Future<void> toggleProvider(WidgetTester tester, ProviderId provider) async {
    final tile = find.byKey(Key('settings-provider-${provider.name}'));
    await tester.tap(find.descendant(of: tile, matching: find.byType(Switch)));
    await tester.pumpAndSettle();
  }

  testWidgets('Cancelar com alterações pede confirmação (Ponto 18)', (
    tester,
  ) async {
    final state = await _state();
    addTearDown(state.dispose);
    await _pumpSheet(tester, state);

    await toggleProvider(tester, ProviderId.opencode);
    await tester.tap(find.byKey(const Key('settings-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-discard')), findsOneWidget);

    await tester.tap(find.text('Continuar editando'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-save')), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-discard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-save')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Personalizar abre por cima e volta ao settings (Ponto 18)', (
    tester,
  ) async {
    final state = await _state();
    addTearDown(state.dispose);
    await _pumpSheet(tester, state);

    await toggleProvider(tester, ProviderId.opencode);
    await tester.tap(find.byKey(const Key('settings-customize')));
    await tester.pumpAndSettle();

    expect(find.text('Personalizar painel'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Sheet de volta embaixo, rascunho (opencode desligado) preservado.
    expect(find.byKey(const Key('settings-save')), findsOneWidget);
    expect(find.text('Alterações não salvas'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
