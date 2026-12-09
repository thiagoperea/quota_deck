// ignore_for_file: deprecated_member_use

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:nativeapi_flutter/nativeapi_flutter.dart'
    show PointToOffset, RectangleToRect, NativeSizeToSize;
import 'package:tray_manager/legacy.dart' show trayManager;
import 'package:window_manager/legacy.dart';

import '../state/app_state.dart';
import 'window_bounds.dart';

/// Tamanhos da janela única do app.
const miniWindowSize = Size(380, 500);
const dashboardWindowSize = Size(1100, 800);
const compactWindowSize = Size(420, 760);

const _compactMinSize = Size(320, 400);

/// Mínimo do dashboard alinhado aos breakpoints (Ponto 20): acima do
/// compacto (600) e abaixo do painel lateral (760) — janela válida em
/// qualquer faixa, sem brigar com o clamp à área útil em telas pequenas.
const _dashboardMinSize = Size(640, 560);

/// Canto da janela mini na área útil do monitor do cursor.
const _miniAlignment = Alignment(0.985, 0.985);

/// Salva a geometria corrente no modo vigente (Ponto 20) antes de trocar
/// de tamanho — sem isto, dashboard→mini apagaria o tamanho do dashboard.
/// No mini (popover) não há o que persistir.
Future<void> captureWindowBounds(AppState state) async {
  if (state.miniMode) return;
  try {
    final bounds = await windowManager.getBounds();
    await state.persistWindowBounds(state.windowLayoutMode, bounds);
  } catch (_) {}
}

/// Restaura a geometria salva do modo (clampada à tela atual) ou cai pro
/// tamanho padrão centralizado da primeira vez.
Future<void> _restoreOrFit(
  AppState state,
  WindowLayoutMode mode,
  Size fallback,
) async {
  final saved = state.savedWindowBounds(mode);
  if (saved != null) {
    await windowManager.setSize(saved.size);
    await windowManager.setPosition(saved.position);
    await ensureWindowOnScreen();
  } else {
    await _fitWindow(fallback);
  }
}

/// Popover pequeno aberto pelo clique no ícone da bandeja.
Future<void> openMiniWindow(AppState state) async {
  await captureWindowBounds(state);
  state.setMiniMode(true);
  state.setWindowActive(true);
  await _lockToMiniSize();
  await windowManager.setSize(miniWindowSize);
  await _placeMini();
  await windowManager.show();
  await windowManager.focus();
}

/// Mini é um popover: tamanho fixo, sem alças de redimensionamento.
Future<void> _lockToMiniSize() async {
  await windowManager.setMaximumSize(const Size(10000, 10000));
  await windowManager.setMinimumSize(miniWindowSize);
  await windowManager.setMaximumSize(miniWindowSize);
  await windowManager.setResizable(false);
}

/// Devolve o redimensionamento livre para dashboard e modo compacto.
Future<void> _unlockSize(Size minimum) async {
  await windowManager.setMaximumSize(const Size(10000, 10000));
  await windowManager.setMinimumSize(minimum);
  await windowManager.setResizable(true);
}

/// Janela completa, com todos os cards, histórico e resets.
Future<void> openDashboardWindow(AppState state) async {
  await captureWindowBounds(state);
  state.windowLayoutMode = WindowLayoutMode.dashboard;
  state.setMiniMode(false);
  state.setWindowActive(true);
  await _unlockSize(_dashboardMinSize);
  await _restoreOrFit(state, WindowLayoutMode.dashboard, dashboardWindowSize);
  await _raise();
}

/// Traz a janela para frente, inclusive sobre janelas em tela cheia.
Future<void> _raise() async {
  try {
    await windowManager.setAlwaysOnTop(true);
    await windowManager.show();
    await windowManager.focus();
    await windowManager.setAlwaysOnTop(false);
  } catch (_) {
    await windowManager.show();
    await windowManager.focus();
  }
}

/// Layout compacto de 420px (usado em telas pequenas e no primeiro start).
Future<void> openCompactWindow(AppState state) async {
  await captureWindowBounds(state);
  state.windowLayoutMode = WindowLayoutMode.compact;
  state.setMiniMode(false);
  state.setWindowActive(true);
  await _unlockSize(_compactMinSize);
  await _restoreOrFit(state, WindowLayoutMode.compact, compactWindowSize);
  await _raise();
}

/// O que fazer quando outra execução do app pede para mostrar a janela.
enum MainWindowRestore {
  /// Janela completa já aberta: só traz para frente, sem redimensionar.
  raise,

  /// Oculta, minimizada para a bandeja ou no modo mini: abre o layout
  /// compacto padrão (o mesmo do primeiro start).
  openCompact,
}

/// Decisão pura (testável) para [showFromSecondInstance].
MainWindowRestore mainWindowRestoreFor({
  required bool miniMode,
  required bool visible,
}) => !miniMode && visible
    ? MainWindowRestore.raise
    : MainWindowRestore.openCompact;

/// O que fazer ao clicar numa notificação (Ponto 11): o destino é sempre o
/// dashboard — onde vivem contexto (reset/KPI) e o fluxo de renovar login.
/// O mini fica como popover rápido da bandeja.
enum NotificationTapAction { raise, openDashboard }

/// Decisão pura (testável) para tap em notificação: só reutiliza a janela
/// quando ela já é o dashboard visível; mini ou oculta abre o dashboard.
NotificationTapAction notificationTapFor({
  required bool miniMode,
  required bool visible,
}) => !miniMode && visible
    ? NotificationTapAction.raise
    : NotificationTapAction.openDashboard;

/// Segunda execução do app pediu foco. Passa pelo mesmo caminho do menu da
/// bandeja: `setWindowActive(true)` e saída do modo mini/travas de tamanho.
Future<void> showFromSecondInstance(AppState state) async {
  var visible = false;
  try {
    if (await windowManager.isMinimized()) await windowManager.restore();
    visible = await windowManager.isVisible();
  } catch (_) {}
  switch (mainWindowRestoreFor(miniMode: state.miniMode, visible: visible)) {
    case MainWindowRestore.raise:
      state.setWindowActive(true);
      await ensureWindowOnScreen();
      await _raise();
    case MainWindowRestore.openCompact:
      await openCompactWindow(state);
  }
}

Future<void> hideToTray(AppState state) async {
  state.setWindowActive(false);
  await windowManager.hide();
}

/// Posição do mini junto ao ícone da bandeja (Ponto 17): decisão pura —
/// tray no topo da área útil (menu bar do macOS) → mini logo abaixo dele,
/// alinhado à borda direita do ícone; tray embaixo (taskbar) → acima.
/// Sempre clampado dentro da área útil.
Offset miniPositionNearTray({
  required Rect trayBounds,
  required Size windowSize,
  required Rect workArea,
}) {
  final maxX = math.max(workArea.left, workArea.right - windowSize.width);
  final maxY = math.max(workArea.top, workArea.bottom - windowSize.height);
  final x = (trayBounds.right - windowSize.width).clamp(workArea.left, maxX);
  final below = trayBounds.center.dy < workArea.center.dy;
  final y =
      (below ? trayBounds.bottom + 6 : trayBounds.top - windowSize.height - 6)
          .clamp(workArea.top, maxY);
  return Offset(x, y);
}

/// Bounds do ícone da bandeja, se a plataforma expuser (try/catch: método
/// pode não existir ou a bandeja não ter subido).
Future<Rect?> _trayBounds() async {
  try {
    final bounds = await trayManager.getBounds();
    if (bounds == null || bounds.width <= 0 || bounds.height <= 0) return null;
    return bounds;
  } catch (_) {
    return null;
  }
}

/// Posiciona o mini junto ao ícone da bandeja; sem bounds legíveis, cai
/// para o canto inferior direito da área útil (comportamento anterior).
///
/// `calcWindowPosition` devolve coordenadas inválidas quando o plugin de
/// displays ainda não respondeu (área útil 0x0), o que jogava a janela para
/// fora da tela. Aqui validamos o resultado e caímos no centro como último
/// recurso.
Future<void> _placeMini() async {
  final tray = await _trayBounds();
  if (tray != null) {
    final workArea = await _workAreaAt(tray.center);
    if (workArea != null) {
      await windowManager.setPosition(
        miniPositionNearTray(
          trayBounds: tray,
          windowSize: miniWindowSize,
          workArea: workArea,
        ),
      );
      await ensureWindowOnScreen();
      return;
    }
  }
  final position = await _miniPosition(miniWindowSize);
  if (position != null) {
    await windowManager.setPosition(position);
    return;
  }
  await windowManager.center();
  await ensureWindowOnScreen();
}

/// Área útil retangular do monitor que contém [point] (o do tray), se houver.
Future<Rect?> _workAreaAt(Offset point) async {
  try {
    final manager = nativeapi.DisplayManager.instance;
    final displays = manager.getAll();
    for (final display in displays) {
      final bounds = display.position.toOffset() & display.size.toSize();
      if (bounds.contains(point)) return _workArea(display);
    }
    final primary = manager.getPrimary();
    return primary == null ? null : _workArea(primary);
  } catch (_) {
    return null;
  }
}

Future<Offset?> _miniPosition(Size windowSize) async {
  try {
    final manager = nativeapi.DisplayManager.instance;
    final displays = manager.getAll();
    final cursor = manager.getCursorPosition().toOffset();
    nativeapi.Display? target;
    for (final display in displays) {
      final bounds = display.position.toOffset() & display.size.toSize();
      if (bounds.contains(cursor)) {
        target = display;
        break;
      }
    }
    target ??= manager.getPrimary();
    if (target == null) return null;

    var work = target.workArea.toRect();
    if (work.width <= 0 || work.height <= 0) {
      work = target.position.toOffset() & target.size.toSize();
    }
    if (work.width <= 0 || work.height <= 0) return null;

    double place(double start, double extent, double size, double alignment) {
      final raw = start + (extent - size) * (alignment + 1) / 2;
      final maxStart = start + (extent - size);
      final minEdge = start < maxStart ? start : maxStart;
      final maxEdge = start < maxStart ? maxStart : start;
      return raw.clamp(minEdge, maxEdge);
    }

    return Offset(
      place(work.left, work.width, windowSize.width, _miniAlignment.x),
      place(work.top, work.height, windowSize.height, _miniAlignment.y),
    );
  } catch (_) {
    return null;
  }
}

/// Se a janela ficou fora de todos os monitores, traz para o centro.
Future<void> ensureWindowOnScreen() async {
  try {
    final bounds = await windowManager.getBounds();
    final displays = nativeapi.DisplayManager.instance.getAll();
    for (final display in displays) {
      final work = _workArea(display);
      if (work.width <= 0 || work.height <= 0) continue;
      if (!work.overlaps(bounds)) continue;
      // Além de caber na tela, a janela precisa caber na área útil: em
      // 1366×768 o dashboard de 1100×800 nascia com o rodapé fora da tela.
      final size = Size(
        bounds.width.clamp(320.0, work.width),
        bounds.height.clamp(320.0, work.height),
      );
      final maxLeft = work.left + (work.width - size.width);
      final maxTop = work.top + (work.height - size.height);
      final left = bounds.left.clamp(work.left, maxLeft);
      final top = bounds.top.clamp(work.top, maxTop);
      if (size.width != bounds.width || size.height != bounds.height) {
        await windowManager.setSize(size);
      }
      if (left != bounds.left || top != bounds.top) {
        await windowManager.setPosition(Offset(left, top));
      }
      return;
    }
    await windowManager.center();
  } catch (_) {
    // Sem displays ou sem plugin: mantém onde está.
  }
}

Rect _workArea(nativeapi.Display display) {
  var work = display.workArea.toRect();
  if (work.width <= 0 || work.height <= 0) {
    work = display.position.toOffset() & display.size.toSize();
  }
  return work;
}

/// Abre a janela com o tamanho desejado, preso à área útil do monitor
/// principal e centralizado nela.
Future<void> _fitWindow(Size desired) async {
  try {
    final manager = nativeapi.DisplayManager.instance;
    final display = manager.getPrimary();
    if (display == null) return;
    final work = _workArea(display);
    if (work.width <= 0 || work.height <= 0) return;
    final size = Size(
      desired.width.clamp(320.0, work.width),
      desired.height.clamp(320.0, work.height),
    );
    await windowManager.setSize(size);
    await windowManager.setPosition(
      Offset(
        work.left + (work.width - size.width) / 2,
        work.top + (work.height - size.height) / 2,
      ),
    );
  } catch (_) {
    await windowManager.setSize(desired);
    await windowManager.center();
  }
}
