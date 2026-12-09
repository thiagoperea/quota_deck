import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

import '../app.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'provider_card.dart';
import 'surface_chip.dart';
import '../state/error_codes.dart';

part 'wizard/step_view.dart';
part 'wizard/summary_view.dart';
part 'wizard/guides.dart';

/// Assistente dirigido por detecção: mostra só o que está instalado,
/// com uma linha por superfície (desktop/CLI) e instruções específicas.
Future<void> showProviderWizard(
  BuildContext context, {
  bool firstRun = false,
}) async {
  final state = context.read<AppState>();
  if (!state.tryClaimWizard()) return;
  try {
    // Abre já, sem esperar a varredura: o assistente escuta o AppState e
    // mostra a detecção concluindo (antes, uma detecção travada atrasava a
    // abertura até o timeout do worker, sem feedback nenhum).
    unawaited(state.detectProviders());
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: !firstRun,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => _ProviderWizard(state: state, firstRun: firstRun),
    );
  } finally {
    state.releaseWizard();
  }
}

class _ProviderWizard extends StatefulWidget {
  const _ProviderWizard({required this.state, required this.firstRun});

  final AppState state;
  final bool firstRun;

  @override
  State<_ProviderWizard> createState() => _ProviderWizardState();
}

class _ProviderWizardState extends State<_ProviderWizard> {
  late Map<String, bool> _providers = {...widget.state.config.providers};
  final Set<ProviderId> _checking = <ProviderId>{};
  int _index = 0;
  bool _showAll = false;
  bool _saving = false;
  String? _error;

  /// Etapas congeladas na abertura (Ponto 16): detecção de fundo atualiza
  /// status DENTRO de cada etapa, mas não troca a lista sob os pés do
  /// usuário ("Etapa X de Y" não muda sozinho). O "mostrar não detectados"
  /// explícito (_showAll) continua valendo.
  List<ProviderId> _frozenSteps = const [];

  List<ProviderId> _detectInstalled() {
    final installed = widget.state.installedProviders.toSet();
    return [
      for (final provider in ProviderId.values)
        if (installed.contains(provider)) provider,
    ];
  }

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
    _frozenSteps = _detectInstalled();
    if (!widget.firstRun) return;
    final installed = widget.state.installedProviders;
    final allAuthenticated =
        installed.isNotEmpty &&
        installed.every(
          (provider) =>
              widget.state.detectionFor(provider)?.authenticated == true,
        );
    if (allAuthenticated) _index = _steps.length;
  }

  /// Detecção/refresh de fundo atualiza status sem o usuário precisar
  /// interagir para "acordar" a tela — mas a lista de etapas só é adotada
  /// enquanto ainda está vazia (detecção tardia da primeira abertura).
  void _onStateChanged() {
    if (!mounted) return;
    if (_frozenSteps.isEmpty && !_showAll) {
      final detected = _detectInstalled();
      if (detected.isNotEmpty) _frozenSteps = detected;
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    super.dispose();
  }

  List<ProviderId> get _steps {
    if (_showAll) return ProviderId.values;
    return _frozenSteps;
  }

  int get _totalSteps => _steps.isEmpty ? 1 : _steps.length + 1;

  bool get _isSummary => _steps.isEmpty || _index >= _steps.length;

  ProviderId get _current =>
      _steps[_index < _steps.length ? _index : _steps.length - 1];

  bool _isEnabled(ProviderId provider) => _providers[provider.wireName] ?? true;

  void _setEnabled(ProviderId provider, bool value) {
    setState(() {
      _providers = {..._providers, provider.wireName: value};
    });
  }

  ProviderSnapshot? _snapshotFor(ProviderId provider) {
    final results = widget.state.envelope?.results;
    if (results == null) return null;
    for (final snapshot in results) {
      if (snapshot.provider == provider) return snapshot;
    }
    return null;
  }

  _ProviderStatus _statusFor(ProviderId provider) {
    final snapshot = _snapshotFor(provider);
    final authError = snapshot == null ? null : hasNotConnectedError(snapshot);
    if (snapshot != null && snapshot.windows.isNotEmpty && authError != true) {
      return _ProviderStatus.connected;
    }
    final detection = widget.state.detectionFor(provider);
    if (detection != null) {
      if (detection.authenticated) return _ProviderStatus.credentialFound;
      if (detection.detected) return _ProviderStatus.signInNeeded;
      return _ProviderStatus.notDetected;
    }
    if (snapshot != null && snapshot.windows.isNotEmpty) {
      return _ProviderStatus.connected;
    }
    return _ProviderStatus.notDetected;
  }

  Future<void> _verify(ProviderId provider) async {
    if (_checking.contains(provider)) return;
    setState(() => _checking.add(provider));
    // `redetect` força a varredura; `detectProviders` devolveria o cache e o
    // usuário veria "conectado" sem nada ter sido verificado.
    await Future.wait([
      widget.state.redetect(),
      widget.state.refresh(provider: provider),
    ]);
    if (!mounted) return;
    setState(() => _checking.remove(provider));
  }

  void _copy(String value) {
    unawaited(Clipboard.setData(ClipboardData(text: value)));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text('Comando copiado: $value'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _finish() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final next = widget.state.config.copyWith(
      providers: {..._providers},
      onboardingCompleted: true,
    );
    final saved = await widget.state.saveSettings(next);
    if (!mounted) return;
    if (!saved) {
      setState(() {
        _saving = false;
        _error =
            widget.state.error ??
            'Não foi possível salvar as configurações. Tente novamente.';
      });
      return;
    }
    setState(() => _saving = false);
    unawaited(widget.state.refresh());
    Navigator.of(context).maybePop();
  }

  void _next() {
    if (_index >= _totalSteps - 1) {
      unawaited(_finish());
      return;
    }
    setState(() => _index += 1);
  }

  void _back() {
    if (_index == 0) return;
    setState(() => _index -= 1);
  }

  bool get _dirty => ProviderId.values.any(
    (provider) =>
        _isEnabled(provider) != widget.state.config.isEnabled(provider),
  );

  Future<void> _close() async {
    if (_saving) return;
    var discarded = false;
    if (_dirty) {
      final palette = QdPalette.of(context);
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Descartar ajustes?'),
          content: const Text(
            'Os provedores ligados ou desligados aqui não serão salvos.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Continuar'),
            ),
            TextButton(
              key: const Key('wizard-discard'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: palette.red),
              child: const Text('Descartar'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
      discarded = true;
    }
    // "Concluir depois" honesto (Ponto 16): só marca onboardingCompleted
    // se houver provedor ligado de verdade — rascunho quando nada foi
    // descartado, config salva quando foi. Sem nada ligado, o assistente
    // reabre no próximo launch em vez de sumir para sempre em silêncio.
    // Se o save falhar, avisar aqui em vez de fechar como se tivesse salvo.
    final state = widget.state;
    final anyEnabled = discarded
        ? ProviderId.values.any(state.config.isEnabled)
        : ProviderId.values.any(_isEnabled);
    if (!state.config.onboardingCompleted && anyEnabled) {
      final saved = await state.saveSettings(
        state.config.copyWith(onboardingCompleted: true),
      );
      if (!saved) {
        if (!mounted) return;
        setState(
          () => _error = state.error ?? 'Não foi possível salvar. O assistente pode reabrir na próxima vez.',
        );
        return;
      }
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    // O contexto do wizard morre no pop; a ação usa o contexto da raiz.
    final host = rootNavigatorKey.currentContext;
    messenger?.showSnackBar(
      SnackBar(
        content: const Text('Assistente fechado.'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: 'Abrir',
          onPressed: () {
            if (host != null && host.mounted) {
              unawaited(showProviderWizard(host));
            }
          },
        ),
      ),
    );
    Navigator.of(context).maybePop();
  }

  /// Usado pelas views em `wizard/` (extensões não podem chamar o
  /// `setState` protegido diretamente).
  void _rebuild(VoidCallback fn) => setState(fn);

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 470, maxHeight: maxHeight),
        child: Container(
          key: const Key('provider-wizard'),
          decoration: BoxDecoration(
            color: palette.panel,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 36,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _header(palette),
              _progress(palette),
              if (widget.state.detecting)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.green,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          'Procurando apps e credenciais instalados…',
                          key: const Key('wizard-detecting'),
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: QdType.micro,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
                  child: _isSummary
                      ? _summary(palette)
                      : _providerStep(palette, _current),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline, size: 14, color: palette.red),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: palette.red,
                            fontSize: QdType.small,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              _footer(palette),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(QdPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 10, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: palette.green.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: palette.green.withValues(alpha: 0.3)),
            ),
            child: Icon(Icons.checklist_rtl, size: 17, color: palette.green),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Configurar provedores',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.firstRun
                      ? 'Detectamos o que está instalado. Um provedor por vez.'
                      : 'Revise o que aparece no painel e como renovar o login.',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: QdType.small,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            key: const Key('wizard-close'),
            onPressed: _saving ? null : _close,
            tooltip: 'Fechar assistente',
            icon: const Icon(Icons.close, size: 17),
          ),
        ],
      ),
    );
  }

  Widget _progress(QdPalette palette) {
    final stepLabel = _isSummary
        ? 'Resumo · etapa ${_index + 1} de $_totalSteps'
        : 'Etapa ${_index + 1} de $_totalSteps';
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  stepLabel,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: QdType.meta,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (widget.state.detecting)
                Icon(Icons.radar, size: 11, color: palette.dim)
              else
                Text(
                  '${((_index + 1) / _totalSteps * 100).round()}%',
                  style: TextStyle(color: palette.dim, fontSize: QdType.micro),
                ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: (_index + 1) / _totalSteps,
              minHeight: 4,
              backgroundColor: palette.panel2,
              valueColor: AlwaysStoppedAnimation<Color>(palette.green),
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer(QdPalette palette) {
    final isLast = _index == _totalSteps - 1;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          if (_index > 0)
            TextButton.icon(
              key: const Key('wizard-back'),
              onPressed: _saving ? null : _back,
              icon: const Icon(Icons.arrow_back, size: 14),
              label: const Text('Voltar'),
              style: TextButton.styleFrom(
                foregroundColor: palette.muted,
                textStyle: const TextStyle(fontSize: 11),
              ),
            )
          else
            TextButton(
              key: const Key('wizard-skip'),
              onPressed: _saving ? null : () => unawaited(_close()),
              style: TextButton.styleFrom(
                foregroundColor: palette.dim,
                textStyle: const TextStyle(fontSize: QdType.small),
              ),
              child: const Text('Concluir depois'),
            ),
          const Spacer(),
          FilledButton(
            key: const Key('wizard-next'),
            onPressed: _saving ? null : _next,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              textStyle: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            child: _saving
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Theme.of(context).colorScheme.onPrimary,
                    ),
                  )
                : Text(isLast ? 'Concluir' : 'Próximo'),
          ),
        ],
      ),
    );
  }
}

enum _ProviderStatus {
  connected,
  credentialFound,
  signInNeeded,
  noData,
  notDetected,
}
