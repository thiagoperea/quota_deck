import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:quota_deck_core/quota_deck_core.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

import '../state/app_state.dart';
import '../theme.dart';
import '../version.dart';
import '../widgets/error_card.dart';
import '../widgets/onboarding_card.dart';
import '../widgets/provider_card.dart';
import '../widgets/provider_wizard.dart';
import '../widgets/quota_bar.dart';
import '../widgets/settings_sheet.dart';
import 'customize_page.dart';
import 'mini_page.dart';
import '../state/error_codes.dart';

part 'home/header.dart';
part 'home/summary.dart';
part 'home/content.dart';
part 'home/resets_panel.dart';
part 'home/auth_dialog.dart';

/// Breakpoints únicos do layout (Ponto 20): abaixo de 600 o painel vira
/// compacto; aos 760 o painel lateral aparece ao lado dos cards.
const _compactBreakpoint = 600;
const _widePanelBreakpoint = 760;

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.compact = false});

  final bool compact;

  @override
  State<HomePage> createState() => _HomePageState();
}

/// Aviso de que a bandeja não subiu: sem ele, fechar encerra o app sem o
/// usuário saber que não há como reabrir pela bandeja.
class _TrayWarningBanner extends StatelessWidget {
  const _TrayWarningBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Container(
      key: const Key('tray-warning-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: palette.panel2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 16, color: palette.yellow),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: palette.muted, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _HomePageState extends State<HomePage> {
  bool _wizardShown = false;
  final Map<String, GlobalKey> _cardKeys = {};

  /// Card focado pela faixa de atenção (Ponto 12): id + timer do highlight.
  String? _highlightId;
  Timer? _highlightTimer;

  /// Controller da rolagem da home (scrollbar visível, Ponto 22).
  final ScrollController _scrollController = ScrollController();

  String _cardId(int index, ProviderSnapshot snapshot) =>
      '$index|${snapshot.provider.name}|${snapshot.surface?.name ?? ''}|'
      '${snapshot.sourceId ?? snapshot.source}';

  GlobalKey _keyFor(int index, ProviderSnapshot snapshot) =>
      _cardKeys.putIfAbsent(_cardId(index, snapshot), () => GlobalKey());

  bool _isHighlighted(int index, ProviderSnapshot snapshot) =>
      _highlightId == _cardId(index, snapshot);

  void _focusSnapshot(ProviderSnapshot snapshot) {
    final index = context.read<AppState>().visibleSnapshots.indexOf(snapshot);
    if (index < 0) return;
    final target = _keyFor(index, snapshot).currentContext;
    if (target == null) return;
    // Highlight junto da rolagem (Ponto 12): sem ele o olho pousa no card
    // errado em lista longa. Dura ~1,4s; novo foco substitui o anterior.
    setState(() => _highlightId = _cardId(index, snapshot));
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _highlightId = null);
    });
    Scrollable.ensureVisible(
      target,
      duration: QdMotion.of(context, const Duration(milliseconds: 220)),
      alignment: 0.06,
    );
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_bootstrap());
    });
  }

  Future<void> _bootstrap() async {
    final state = context.read<AppState>();
    await state.initialize();
    // Com erro de carga não há dados para o assistente mostrar: o ErrorCard
    // tem prioridade e o wizard abre depois de um retry bem-sucedido.
    await _maybeShowFirstRunWizard(state);
  }

  Future<void> _retryAndMaybeOnboard() async {
    final state = context.read<AppState>();
    await state.retry();
    // Retry é ação nova do usuário (Ponto 16): pode reabrir a orientação
    // se o onboarding ainda não foi concluído de verdade.
    _wizardShown = false;
    await _maybeShowFirstRunWizard(state);
  }

  Future<void> _maybeShowFirstRunWizard(AppState state) async {
    if (!mounted) return;
    if (state.error != null) return;
    if (state.config.onboardingCompleted || _wizardShown) return;
    _wizardShown = true;
    await showProviderWizard(context, firstRun: true);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    if (state.miniMode) return MiniPage(state: state);
    final palette = QdPalette.of(context);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final compact = widget.compact || viewportWidth < _compactBreakpoint;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyR): () {
          unawaited(state.refresh());
        },
        const SingleActivator(LogicalKeyboardKey.keyS): () {
          unawaited(showSettingsSheet(context));
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.75, -0.95),
                radius: 1.35,
                colors: [
                  palette.panel2.withValues(
                    alpha: palette.bg.computeLuminance() < 0.2 ? 0.9 : 0.7,
                  ),
                  palette.bg,
                ],
              ),
            ),
            child: SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  key: Key(compact ? 'quota-deck-compact' : 'quota-deck-full'),
                  constraints: BoxConstraints(
                    maxWidth: widget.compact ? 420 : 1180,
                  ),
                  // Header + banners fixos fora do scroll (Ponto 9, como
                  // no mini): rola só o conteúdo.
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          compact ? 12 : 24,
                          compact ? 10 : 22,
                          compact ? 12 : 24,
                          0,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _Header(
                              state: state,
                              compact: compact,
                              onRefresh: () => unawaited(state.refresh()),
                              onWizard: () =>
                                  unawaited(showProviderWizard(context)),
                              onCustomize: () =>
                                  unawaited(showCustomizePage(context)),
                              onSettings: () =>
                                  unawaited(showSettingsSheet(context)),
                            ),
                            if (state.update != null) ...[
                              const SizedBox(height: 10),
                              _UpdateBanner(state: state),
                            ],
                            if (state.trayWarning != null) ...[
                              const SizedBox(height: 10),
                              _TrayWarningBanner(message: state.trayWarning!),
                            ],
                            if (state.error != null && state.hasData) ...[
                              const SizedBox(height: 12),
                              ErrorCard(
                                dense: true,
                                message: state.error!,
                                onRetry: () => unawaited(state.refresh()),
                              ),
                            ] else if (state.globalErrors.isNotEmpty &&
                                state.visibleSnapshots.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              ErrorCard(
                                dense: true,
                                message: state.globalErrors.first.message,
                                onRetry: () => unawaited(state.refresh()),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // Separação visual da seção fixa: sem ela, o
                      // conteúdo rolado clipa flush contra os botões.
                      const SizedBox(height: 8),
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: compact ? 12 : 24,
                        endIndent: compact ? 12 : 24,
                        color: palette.border,
                      ),
                      Expanded(
                        // Scrollbar só no scroll/hover (ajuste pós-P22 a
                        // pedido do usuário): thumb persistente incomodava.
                        child: Scrollbar(
                          controller: _scrollController,
                          thumbVisibility: false,
                          child: SingleChildScrollView(
                            controller: _scrollController,
                            padding: EdgeInsets.fromLTRB(
                              compact ? 12 : 24,
                              compact ? 12 : 18,
                              compact ? 12 : 24,
                              compact ? 16 : 24,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (state.loading && !state.hasData)
                                  _LoadingState(compact: compact, state: state)
                                else if (state.error != null && !state.hasData)
                                  ErrorCard(
                                    message: state.error!,
                                    onRetry: () =>
                                        unawaited(_retryAndMaybeOnboard()),
                                  )
                                else if (state.isEmpty)
                                  OnboardingCard(
                                    noProvidersEnabled:
                                        !state.hasProvidersEnabled,
                                    onRetry: () =>
                                        unawaited(_retryAndMaybeOnboard()),
                                    onOpenWizard: () =>
                                        unawaited(showProviderWizard(context)),
                                    onOpenSettings: () =>
                                        unawaited(showSettingsSheet(context)),
                                  )
                                else ...[
                                  _SummaryStats(state: state, compact: compact),
                                  if (state.attentionProviders.isNotEmpty) ...[
                                    SizedBox(height: compact ? 8 : 10),
                                    _AttentionStrip(
                                      state: state,
                                      compact: compact,
                                      onFocus: _focusSnapshot,
                                    ),
                                  ],
                                  SizedBox(height: compact ? 12 : 16),
                                  _Content(
                                    state: state,
                                    compact: compact,
                                    onAuthAction: (snapshot) =>
                                        _showAuthInstructions(
                                          context,
                                          snapshot,
                                        ),
                                    keyFor: _keyFor,
                                    isHighlighted: _isHighlighted,
                                  ),
                                ],
                                SizedBox(height: compact ? 14 : 20),
                                _Footer(state: state),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _resetTitle(UpcomingReset reset) {
  final window = reset.window;
  final group = window.group?.trim();
  final base = '${reset.snapshot.provider.displayName} · ${window.label}';
  if (group == null || group.isEmpty) return base;
  // O Antigravity tem "5 horas" em grupos diferentes; sem o grupo os dois
  // resets ficam idênticos na lista.
  // Mantém o rótulo como no card (GEMINI MODELS), sem "Title Case" que
  // transformava "Claude and GPT models" em "Claude And Gpt Models".
  return '$base · ${group.toUpperCase()}';
}

// Formato único de "quando" (models.formatWhen), usado por KPI e painel.
String _formatWhen(DateTime value) => formatWhen(value);
