// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';

import '../app.dart';
import '../screens/customize_page.dart';
import '../state/app_state.dart';
import '../state/error_codes.dart';
import '../widgets/settings_sheet.dart';
import 'window_mode.dart';

/// Bandeja do sistema + janela compacta.
///
/// Clique esquerdo: mostra/esconde a janela compacta.
/// Clique direito: menu (Abrir, Dashboard, Configurações, Atualizar, Sair).
/// Fechar a janela esconde para a bandeja (com aviso na primeira vez).
class TrayService with TrayListener, WindowListener {
  TrayService(this.state);

  final AppState state;
  bool _initialized = false;
  bool _quitting = false;
  bool _trayReady = false;
  bool _closeHintShown = false;
  QuotaStatus? _iconStatus;
  String? _tooltip;
  Timer? _boundsDebounce;

  Future<void> initialize() async {
    // O fechamento da janela nunca encerra o app: escondemos para a bandeja.
    // Isso vale mesmo que a bandeja falhe, para não sobrar processo invisível.
    windowManager.addListener(this);
    await windowManager.setPreventClose(true);

    try {
      trayManager.addListener(this);
      await trayManager.setIcon(
        Platform.isMacOS
            ? 'assets/tray/tray_template.png'
            : 'assets/tray/tray_ok.png',
        isTemplate: Platform.isMacOS,
        iconSize: 18,
      );
      await _rebuildMenu();
      _trayReady = true;
      await _updateTooltip();
    } catch (error) {
      // Sem bandeja o app continua utilizável como janela; fechar encerra.
      // Isso aparece na janela em vez de só no log: processo invisível sem
      // ícone é armadilha para o usuário.
      debugPrint('Tray indisponível: $error');
      state.setTrayWarning(
        'Ícone da bandeja indisponível: fechar a janela encerra o app.',
      );
    }
    state.addListener(_onState);
    _initialized = true;
  }

  Future<void> _rebuildMenu() async {
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(key: 'show', label: 'Abrir mini'),
          MenuItem(key: 'dashboard', label: 'Dashboard completo'),
          MenuItem(key: 'customize', label: 'Personalizar painel…'),
          MenuItem(key: 'detect', label: 'Detectar provedores'),
          MenuItem(key: 'settings', label: 'Configurações…'),
          MenuItem(key: 'refresh', label: 'Atualizar agora'),
          MenuItem.separator(),
          MenuItem(key: 'quit', label: 'Sair'),
        ],
      ),
    );
  }

  Future<void> _updateTooltip() async {
    if (!_trayReady) return;
    if (!_initialized && !state.hasData) return;
    final snapshots = state.visibleSnapshots;
    final buffer = StringBuffer('QuotaDeck');
    if (snapshots.isEmpty) {
      buffer.write(' · sem provedores');
    } else {
      for (final snapshot in snapshots) {
        final window = _worstWindow(snapshot);
        buffer.write('\n${snapshot.provider.displayName} · ');
        if (window == null) {
          buffer.write(snapshot.hasError ? 'erro' : 'sem dados');
          continue;
        }
        buffer.write('${formatPercent(window.usedPercent)}% (${window.label})');
        if (snapshot.stale || state.refreshFailedFor(snapshot.provider)) {
          buffer.write(' · desatualizado');
        }
        if (hasAuthError(snapshot)) buffer.write(' · login');
      }
    }
    var text = buffer.toString();
    // O tooltip do shell no Windows trunca perto de 128 caracteres.
    if (Platform.isWindows && text.length > 120) {
      final parts = [
        for (final snapshot in snapshots)
          '${_code(snapshot.provider)} '
              '${_worstWindow(snapshot) == null ? '!' : '${formatPercent(_worstWindow(snapshot)!.usedPercent)}%'}',
      ];
      text = 'QuotaDeck · ${parts.join(' · ')}';
    }
    // O AppState notifica a cada mudança (loading, detecção, histórico...);
    // só fala com o shell do sistema quando o texto muda de fato.
    if (text != _tooltip) {
      try {
        await trayManager.setToolTip(text);
        _tooltip = text;
      } catch (_) {}
    }
    await _updateIcon(snapshots);
  }

  static String _code(ProviderId provider) => switch (provider) {
    ProviderId.opencode => 'OC',
    ProviderId.antigravity => 'AG',
    ProviderId.codex => 'CX',
    ProviderId.claude => 'CL',
  };

  Future<void> _updateIcon(List<ProviderSnapshot> snapshots) async {
    // Fonte única (Ponto 17): severidade sobre o conjunto de risco — a
    // mesma do badge/tooltip. Antes: windowsFor (só sempre-visíveis) no
    // ícone e risco no tooltip, divergentes.
    final worst = worstTrayStatus(
      snapshots,
      (snapshot) => state.riskWindowsFor(snapshot),
      authOf: hasAuthError,
    );
    if (Platform.isMacOS) {
      await _updateMacTitle(worst);
      return;
    }
    final status = worst.status;
    if (status == _iconStatus) return;
    final asset = switch (status) {
      QuotaStatus.critical ||
      QuotaStatus.limited => 'assets/tray/tray_crit.png',
      QuotaStatus.warning => 'assets/tray/tray_warn.png',
      _ => 'assets/tray/tray_ok.png',
    };
    try {
      await trayManager.setIcon(asset, isTemplate: false, iconSize: 18);
      _iconStatus = status;
    } catch (_) {}
  }

  String? _macTitle;

  /// macOS: o ícone template não muda de cor — o status vai como texto ao
  /// lado dele na menu bar (pior % quando não-ok; "login" se só auth).
  Future<void> _updateMacTitle(
    ({QuotaStatus status, double? usedPercent}) worst,
  ) async {
    final title = worst.status == QuotaStatus.ok
        ? ''
        : worst.usedPercent != null
        ? '${formatPercent(worst.usedPercent!)}%'
        : 'login';
    if (title == _macTitle) return;
    try {
      await trayManager.setTitle(title);
      _macTitle = title;
    } catch (_) {}
  }

  QuotaWindow? _worstWindow(ProviderSnapshot snapshot) =>
      worstWindowAmong(state.riskWindowsFor(snapshot));

  void _onState() {
    unawaited(_updateTooltip());
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(_toggle());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(trayManager.popUpContextMenu());
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show':
        unawaited(_showMini());
      case 'dashboard':
        unawaited(_showDashboard());
      case 'customize':
        unawaited(_showCustomize());
      case 'detect':
        unawaited(_detectProviders());
      case 'settings':
        unawaited(_showSettings());
      case 'refresh':
        unawaited(_refresh());
      case 'quit':
        unawaited(_quit());
    }
  }

  @override
  void onWindowClose() {
    if (_quitting) return;
    if (!_trayReady) {
      // Sem bandeja não há como reabrir: encerra de forma explícita em vez de
      // deixar um processo invisível.
      unawaited(_quit());
      return;
    }
    unawaited(_hideWithHint());
  }

  // Minimizada conta como oculta: polling lento e notificações ativas.
  @override
  void onWindowMinimize() {
    unawaited(captureWindowBounds(state));
    state.setWindowActive(false);
  }

  // Geometria por modo (Ponto 20): resize/move salvam com debounce — o
  // capture ignora o mini (popover não persiste).
  @override
  void onWindowResized() => _scheduleBoundsSave();

  @override
  void onWindowMoved() => _scheduleBoundsSave();

  void _scheduleBoundsSave() {
    _boundsDebounce?.cancel();
    _boundsDebounce = Timer(const Duration(milliseconds: 300), () {
      unawaited(captureWindowBounds(state));
    });
  }

  @override
  void onWindowRestore() {
    state.setWindowActive(true);
  }

  Future<void> _toggle() async {
    if (await windowManager.isVisible()) {
      state.setWindowActive(false);
      await windowManager.hide();
    } else {
      await _showMini();
    }
  }

  Future<void> _showMini() async {
    await openMiniWindow(state);
  }

  Future<void> _showDashboard() async {
    await openDashboardWindow(state);
  }

  /// Mostra a janela e espera a rota raiz montar de verdade (fim do próximo
  /// frame, com novas tentativas) em vez de um delay fixo de 120 ms — que em
  /// boot frio perdia o clique silenciosamente e fora dele só atrasava.
  Future<BuildContext?> _contextAfterShowingWindow() async {
    await openDashboardWindow(state);
    for (var attempt = 0; attempt < 3; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      final context = rootNavigatorKey.currentContext;
      if (context != null && context.mounted) return context;
    }
    return rootNavigatorKey.currentContext;
  }

  Future<void> _showSettings() async {
    final context = await _contextAfterShowingWindow();
    if (context != null && context.mounted) {
      // ignore: use_build_context_synchronously
      await showSettingsSheet(context);
    }
  }

  Future<void> _showCustomize() async {
    final context = await _contextAfterShowingWindow();
    if (context != null && context.mounted) {
      // ignore: use_build_context_synchronously
      await showCustomizePage(context);
    }
  }

  Future<void> _detectProviders() async {
    // A janela aparece antes (o usuário vê o painel durante a varredura);
    // antes, o diálogo abria numa janela oculta e parecia não acontecer nada.
    final context = await _contextAfterShowingWindow();
    if (context == null) return;
    await state.redetect();
    if (!context.mounted) return;
    final detections = state.detections;
    final installed = detections.where((item) => item.detected).length;
    final detail = detections.isEmpty
        ? 'Nenhuma superfície conhecida foi encontrada.'
        : detections
              .map(
                (item) =>
                    '${item.provider.displayName}: '
                    '${item.detected ? 'instalado' : 'não instalado'}',
              )
              .join('\n');
    // ignore: use_build_context_synchronously
    await showDialog<void>(
      context: context, // ignore: use_build_context_synchronously
      builder: (dialogContext) => AlertDialog(
        title: const Text('Detecção concluída'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Text(
            '$installed de ${detections.length} detectados.\n\n$detail',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> _refresh() async {
    await state.refresh();
    await _updateTooltip();
  }

  Future<void> _hideWithHint() async {
    await captureWindowBounds(state);
    final context = rootNavigatorKey.currentContext;
    if (!_closeHintShown && context != null && context.mounted) {
      _closeHintShown = true;
      try {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Continua na bandeja'),
            content: const Text(
              'O QuotaDeck segue rodando. Clique no ícone da bandeja para abrir; '
              'use "Sair" no menu para encerrar.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Entendi'),
              ),
            ],
          ),
        );
      } catch (_) {}
    }
    state.setWindowActive(false);
    await windowManager.hide();
  }

  Future<void> _quit() async {
    if (_quitting) return;
    _quitting = true;
    await captureWindowBounds(state);
    await windowManager.setPreventClose(false);
    state.removeListener(_onState);
    await state.shutdown();
    if (_trayReady) {
      await trayManager.destroy();
    }
    await windowManager.destroy();
    exit(0);
  }

  void dispose() {
    if (!_initialized) return;
    _boundsDebounce?.cancel();
    state.removeListener(_onState);
    windowManager.removeListener(this);
    if (_trayReady) {
      trayManager.removeListener(this);
      unawaited(trayManager.destroy());
    }
    _initialized = false;
  }
}

/// Pior status pro ícone/título da bandeja (Ponto 17): severidade sobre o
/// conjunto de risco de cada snapshot; auth conta como warning no piso.
/// `usedPercent` é o maior uso entre as piores janelas (p/ o título macOS).
({QuotaStatus status, double? usedPercent}) worstTrayStatus(
  List<ProviderSnapshot> snapshots,
  List<QuotaWindow> Function(ProviderSnapshot) riskWindowsOf, {
  required bool Function(ProviderSnapshot) authOf,
}) {
  var status = QuotaStatus.ok;
  double? worstUsed;
  for (final snapshot in snapshots) {
    final worst = worstWindowAmong(riskWindowsOf(snapshot));
    if (worst != null) {
      if (quotaStatusSeverity(worst.status) > quotaStatusSeverity(status)) {
        status = worst.status;
      }
      if (worstUsed == null || worst.usedPercent > worstUsed) {
        worstUsed = worst.usedPercent;
      }
    }
    if (authOf(snapshot) &&
        quotaStatusSeverity(status) <
            quotaStatusSeverity(QuotaStatus.warning)) {
      status = QuotaStatus.warning;
    }
  }
  return (status: status, usedPercent: worstUsed);
}
