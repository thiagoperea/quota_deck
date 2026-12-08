// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quota_deck_core/quota_deck_core.dart' show AppPaths;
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
import 'src/desktop/window_mode.dart';
import 'src/state/app_state.dart';

void main(List<String> args) {
  // Erros fora do frame (timers, handlers `unawaited` da bandeja) não têm
  // quem os escute: sem zona, viram exceção não tratada do isolate.
  runZonedGuarded(
    () => _main(args),
    (error, stack) => debugPrint('Erro não tratado: $error\n$stack'),
  );
}

void _installErrorHandlers() {
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('Erro Flutter: ${details.exceptionAsString()}');
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Erro não tratado (plataforma): $error\n$stack');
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
  final state = AppState(
    api,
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
    // Não encolhe o dashboard aberto: só abre o mini se a janela estiver oculta.
    if (await windowManager.isVisible()) {
      state.setWindowActive(true);
      await windowManager.show();
      await windowManager.focus();
      return;
    }
    await openMiniWindow(state);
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
      await windowManager.focus();
    },
  );
}
