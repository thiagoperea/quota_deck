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
import '../widgets/sparkline.dart';
import 'customize_page.dart';
import 'mini_page.dart';
import '../state/error_codes.dart';

part 'home/header.dart';
part 'home/summary.dart';
part 'home/content.dart';
part 'home/resets_panel.dart';
part 'home/trend_panel.dart';
part 'home/auth_dialog.dart';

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

  GlobalKey _keyFor(int index, ProviderSnapshot snapshot) =>
      _cardKeys.putIfAbsent(
        '$index|${snapshot.provider.name}|${snapshot.surface?.name ?? ''}|'
        '${snapshot.sourceId ?? snapshot.source}',
        () => GlobalKey(),
      );

  void _focusSnapshot(ProviderSnapshot snapshot) {
    final index = context.read<AppState>().visibleSnapshots.indexOf(snapshot);
    if (index < 0) return;
    final target = _keyFor(index, snapshot).currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: QdMotion.of(context, const Duration(milliseconds: 220)),
      alignment: 0.06,
    );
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
    final compact = widget.compact || viewportWidth < 600;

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
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      compact ? 12 : 24,
                      compact ? 10 : 22,
                      compact ? 12 : 24,
                      compact ? 16 : 24,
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
                        SizedBox(height: compact ? 12 : 18),
                        if (state.loading && !state.hasData)
                          _LoadingState(compact: compact)
                        else if (state.error != null && !state.hasData)
                          ErrorCard(
                            message: state.error!,
                            onRetry: () => unawaited(_retryAndMaybeOnboard()),
                          )
                        else if (state.isEmpty)
                          OnboardingCard(
                            noProvidersEnabled: !state.hasProvidersEnabled,
                            onRetry: () => unawaited(_retryAndMaybeOnboard()),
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
                                _showAuthInstructions(context, snapshot),
                            keyFor: _keyFor,
                          ),
                        ],
                        SizedBox(height: compact ? 14 : 20),
                        _Footer(state: state),
                      ],
                    ),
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

String _formatResetValue(DateTime value) {
  final local = value.toLocal();
  final now = DateTime.now();
  if (_sameDay(local, now)) {
    return DateFormat('HH:mm').format(local);
  }
  return DateFormat('dd/MM HH:mm').format(local);
}

String _formatWhen(DateTime value) {
  final local = value.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final difference = day.difference(today).inDays;
  final time = DateFormat('HH:mm').format(local);
  if (difference == 0) return 'hoje $time';
  if (difference == 1) return 'amanhã $time';
  return DateFormat('dd/MM HH:mm').format(local);
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _formatEta(double? hours) {
  if (hours == null) return '—';
  if (hours < 1) return '${(hours * 60).round()} min';
  if (hours < 24) return '${_decimal(hours)} h';
  return '${_decimal(hours / 24)} d';
}
