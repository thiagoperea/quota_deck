import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:quota_deck_core/quota_deck_core.dart' show systemExecutable;

/// Registra/remove o QuotaDeck da inicialização automática do sistema.
///
/// Windows: `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`
/// macOS: LaunchAgent em `~/Library/LaunchAgents`
/// Linux: `.desktop` em `~/.config/autostart`
///
/// O app é iniciado com `--startup` para abrir só na bandeja.
class StartupService {
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _valueName = 'QuotaDeck';
  static const _launchAgentLabel = 'com.quotaDeck.app';
  static const _launchAgent = '$_launchAgentLabel.plist';
  static const _linuxDesktop = 'quota-deck.desktop';

  static Future<bool> setEnabled(bool enabled) async {
    try {
      if (Platform.isWindows) return await _setWindows(enabled);
      if (Platform.isMacOS) return await _setMacOs(enabled);
      if (Platform.isLinux) return await _setLinux(enabled);
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isEnabled() async {
    try {
      if (Platform.isWindows) {
        final result = await Process.run(systemExecutable('reg'), [
          'query',
          _runKey,
          '/v',
          _valueName,
        ]);
        return result.exitCode == 0;
      }
      if (Platform.isMacOS) {
        return _macPlist.existsSync();
      }
      if (Platform.isLinux) {
        return _linuxAutostart.existsSync();
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _setWindows(bool enabled) async {
    if (!enabled) {
      final result = await Process.run(systemExecutable('reg'), [
        'delete',
        _runKey,
        '/v',
        _valueName,
        '/f',
      ]);
      if (result.exitCode == 0) return true;
      // `reg delete` também falha quando o valor já não existe: isso é
      // sucesso. Qualquer outra falha (permissão, política) não é.
      final query = await Process.run(systemExecutable('reg'), [
        'query',
        _runKey,
        '/v',
        _valueName,
      ]);
      return query.exitCode != 0;
    }
    final command = '"${Platform.resolvedExecutable}" --startup';
    final result = await Process.run(systemExecutable('reg'), [
      'add',
      _runKey,
      '/v',
      _valueName,
      '/t',
      'REG_SZ',
      '/d',
      command,
      '/f',
    ]);
    return result.exitCode == 0;
  }

  static File get _macPlist {
    final home = Platform.environment['HOME'] ?? '';
    return File('$home/Library/LaunchAgents/$_launchAgent');
  }

  /// Conteúdo do LaunchAgent para [executable].
  @visibleForTesting
  static String macLaunchAgentPlist(String executable) {
    final exe = _xmlEscape(executable);
    return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$_launchAgentLabel</string>
  <key>ProgramArguments</key>
  <array>
    <string>$exe</string>
    <string>--startup</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
''';
  }

  /// O que fazer no macOS para chegar ao estado [enabled].
  ///
  /// O app reaplica a preferência a cada abertura. Antes isso rodava
  /// `launchctl load` toda vez — e, com `RunAtLoad`, cada load inicia outra
  /// cópia do app. Agora só há load quando o plist muda de fato, e unload só
  /// quando havia algo instalado.
  @visibleForTesting
  static MacLaunchAgentPlan planMacLaunchAgent({
    required bool enabled,
    required String? existingContent,
    required String desiredContent,
  }) {
    if (!enabled) {
      return existingContent == null
          ? MacLaunchAgentPlan.nothing
          : MacLaunchAgentPlan.unloadAndDelete;
    }
    if (existingContent == desiredContent) return MacLaunchAgentPlan.nothing;
    return existingContent == null
        ? MacLaunchAgentPlan.writeAndLoad
        : MacLaunchAgentPlan.rewriteAndReload;
  }

  static Future<bool> _setMacOs(bool enabled) async {
    final file = _macPlist;
    String? existing;
    if (await file.exists()) {
      try {
        existing = await file.readAsString();
      } catch (_) {
        existing = '';
      }
    }
    final desired = macLaunchAgentPlist(Platform.resolvedExecutable);
    switch (planMacLaunchAgent(
      enabled: enabled,
      existingContent: existing,
      desiredContent: desired,
    )) {
      case MacLaunchAgentPlan.nothing:
        return true;
      case MacLaunchAgentPlan.unloadAndDelete:
        final unload = await Process.run('launchctl', [
          'unload',
          '-w',
          file.path,
        ]);
        if (unload.exitCode != 0) return false;
        if (await file.exists()) await file.delete();
        return !await file.exists();
      case MacLaunchAgentPlan.rewriteAndReload:
        // Unload pode falhar se não estava carregado: aí tanto faz.
        await Process.run('launchctl', ['unload', file.path]);
        await file.writeAsString(desired, flush: true);
        // A cópia iniciada pelo `RunAtLoad` chega com `--startup`, encontra
        // esta instância e sai sem abrir janela (ver main.dart).
        final reload = await Process.run('launchctl', [
          'load',
          '-w',
          file.path,
        ]);
        return reload.exitCode == 0;
      case MacLaunchAgentPlan.writeAndLoad:
        await file.parent.create(recursive: true);
        await file.writeAsString(desired, flush: true);
        final load = await Process.run('launchctl', ['load', '-w', file.path]);
        return load.exitCode == 0;
    }
  }

  static File get _linuxAutostart {
    final home = Platform.environment['HOME'] ?? '';
    return File('$home/.config/autostart/$_linuxDesktop');
  }

  /// Argumento `Exec=` entre aspas conforme a Desktop Entry Specification.
  ///
  /// Dentro de aspas, `"`, `` ` ``, `$` e `\` precisam de `\`; depois disso a
  /// regra geral de strings do arquivo dobra cada `\` (um `\` literal vira
  /// `\\\\`). `%` é field code e vira `%%`.
  @visibleForTesting
  static String desktopExecArgument(String value) {
    final quoted = value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('`', r'\`')
        .replaceAll(r'$', r'\$');
    final stringEscaped = quoted.replaceAll(r'\', r'\\');
    return '"${stringEscaped.replaceAll('%', '%%')}"';
  }

  static Future<bool> _setLinux(bool enabled) async {
    final file = _linuxAutostart;
    if (!enabled) {
      if (await file.exists()) await file.delete();
      return true;
    }
    await file.parent.create(recursive: true);
    final exe = desktopExecArgument(Platform.resolvedExecutable);
    await file.writeAsString('''[Desktop Entry]
Type=Application
Name=QuotaDeck
Comment=Painel local de quotas dos provedores de IA
Exec=$exe --startup
Terminal=false
X-GNOME-Autostart-enabled=true
''');
    return true;
  }

  static String _xmlEscape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}

/// Ação necessária no LaunchAgent do macOS.
enum MacLaunchAgentPlan {
  nothing,
  writeAndLoad,
  rewriteAndReload,
  unloadAndDelete,
}
