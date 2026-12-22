// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quota_deck_core/quota_deck_core.dart'
    show AppPaths, RemotePublisher;
import 'package:window_manager/legacy.dart';

import 'src/api/local_quota_api.dart';
import 'src/api/quota_api.dart';
import 'src/app.dart';
import 'src/desktop/notification_service.dart';
import 'src/desktop/single_instance.dart';
import 'src/desktop/startup_args.dart';
import 'src/desktop/startup_service.dart';
import 'src/desktop/tray_service.dart';
import 'src/desktop/update_service.dart';
import 'src/desktop/window_bounds.dart';
import 'src/desktop/window_mode.dart';
import 'src/state/app_state.dart';

void main(List<String> args) {
  // Erros fora do frame (timers, handlers `unawaited` da bandeja) não têm
  // quem os escute: sem zona, viram exceção não tratada do isolate.
  runZonedGuarded(
    () => _main(args),
    (error, stack) =>
        unawaited(_appendErrorLog('Erro não tratado:', error, stack)),
  );
}

File? _errorLogFile;

/// Grava erro não tratado no log local (sem telemetria): em release,
/// `debugPrint` some — sem isto a falha é invisível para diagnóstico.
Future<void> _appendErrorLog(
  String label,
  Object error,
  StackTrace stack,
) async {
  debugPrint('$label $error\n$stack');
  try {
    final file = _errorLogFile ??= AppPaths.forPlatform().logFile;
    await file.writeAsString(
      '${DateTime.now().toUtc().toIso8601String()} $label $error\n$stack\n\n',
      mode: FileMode.append,
    );
  } catch (_) {
    // Log de erro nunca pode derrubar o app.
  }
}

void _installErrorHandlers() {
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    unawaited(
      _appendErrorLog(
        'Erro Flutter:',
        details.exception,
        details.stack ?? StackTrace.current,
      ),
    );
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(_appendErrorLog('Erro não tratado (plataforma):', error, stack));
    return true;
  };
}

Future<void> _main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  _installErrorHandlers();
  await windowManager.ensureInitialized();
  final startHidden = launchedAtStartup(args);

  // A segunda instância pode chegar antes do AppState existir.
  AppState? stateRef;
  final single = SingleInstance(
    port: 47831,
    onShow: () async {
      final current = stateRef;
      if (current == null) {
        await ensureWindowOnScreen();
        await windowManager.show();
        await windowManager.focus();
        return;
      }
      // Mesmo caminho do menu da bandeja: marca a janela como ativa (volta o
      // polling normal) e desfaz o modo mini e as travas de tamanho.
      await showFromSecondInstance(current);
    },
  );
  final isFirst = await single.acquire();
  if (!isFirst) {
    // `--startup` (login do sistema / `launchctl load`) não deve abrir a
    // janela da instância que já roda: só confirma que ela existe e sai.
    final ours = await single.notifyExisting(show: !startHidden);
    if (ours) exit(0);
    // A porta é de outro programa (ou de outro usuário): segue sem a
    // garantia de instância única em vez de encerrar em silêncio.
    debugPrint('Instância única indisponível; iniciando normalmente.');
  }

  final QuotaApi api = LocalQuotaApi();
  final paths = AppPaths.forPlatform();
  final notifications = LocalNotificationService();
  await notifications.initialize();
  // Geometria por modo (Ponto 20): carrega antes do primeiro show.
  final windowBoundsStore = WindowBoundsStore(paths.windowFile);
  await windowBoundsStore.load();
  final remote = RemotePublisher(paths.remoteFile);
  await remote.load();
  final state = AppState(
    api,
    remote: remote,
    windowBoundsStore: windowBoundsStore,
    onLaunchAtLoginChanged: StartupService.setEnabled,
    isLaunchAtLoginEnabled: StartupService.isEnabled,
    notifier: notifications,
    notificationStore: NotificationStateStore(paths.notificationsFile),
    updateService: UpdateService(),
    updateDismissalStore: UpdateDismissalStore(
      File(
        '${paths.dataDir.path}${Platform.pathSeparator}update_dismissed.json',
      ),
    ),
    onRequestNotificationPermission: notifications.requestPermission,
  );
  stateRef = state;
  notifications.onTap = () async {
    // Ponto 11: tap vai sempre p/ o dashboard (contexto + renovação de
    // login vivem lá); o mini era um beco sem saída. Se o dashboard já
    // está visível, só traz para frente — não redimensiona nem recentraliza.
    var visible = false;
    try {
      visible = await windowManager.isVisible();
    } catch (_) {}
    switch (notificationTapFor(miniMode: state.miniMode, visible: visible)) {
      case NotificationTapAction.raise:
        state.setWindowActive(true);
        await windowManager.show();
        await windowManager.focus();
      case NotificationTapAction.openDashboard:
        await openDashboardWindow(state);
    }
  };

  final tray = TrayService(state);
  try {
    await tray.initialize();
  } catch (error) {
    debugPrint('Tray indisponível: $error');
    state.setTrayWarning(
      'Ícone da bandeja indisponível: fechar a janela encerra o app.',
    );
  }

  runApp(
    ChangeNotifierProvider.value(value: state, child: const QuotaDeckApp()),
  );

  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      size: Size(420, 760),
      minimumSize: Size(320, 400),
      center: true,
      title: 'QuotaDeck',
      backgroundColor: Color(0xFF0F1115),
    ),
    () async {
      if (startHidden) {
        state.setWindowActive(false);
        await windowManager.hide();
        return;
      }
      const miniFlag = String.fromEnvironment('QDECK_MINI', defaultValue: '');
      if (miniFlag == '1') {
        await openMiniWindow(state);
        return;
      }
      await windowManager.show();
      // Restaura a geometria compacta da última sessão (Ponto 20), se houver.
      final saved = state.savedWindowBounds(WindowLayoutMode.compact);
      if (saved != null) {
        await windowManager.setSize(saved.size);
        await windowManager.setPosition(saved.position);
        await ensureWindowOnScreen();
      }
      await windowManager.focus();
    },
  );
}
