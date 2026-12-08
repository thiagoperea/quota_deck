import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Detecta `--startup` (inicialização automática com o sistema).
///
/// Os runners de Linux e macOS repassam os argumentos do processo para
/// `main(args)` (`dartEntrypointArguments`). No Windows o runner do Flutter
/// não repassa, então a linha de comando real é lida com `GetCommandLineW`.
///
/// `Platform.executableArguments` NÃO serve de fallback: são as flags da VM
/// do Dart, não os argumentos do app.
bool launchedAtStartup([List<String> args = const []]) {
  if (args.contains('--startup')) return true;
  if (Platform.isWindows) {
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final getCommandLine = kernel32
          .lookupFunction<Pointer<Utf16> Function(), Pointer<Utf16> Function()>(
            'GetCommandLineW',
          );
      return commandLineHasStartupFlag(getCommandLine().toDartString());
    } catch (_) {
      return false;
    }
  }
  return false;
}

/// `--startup` como argumento próprio (não como pedaço de um caminho).
bool commandLineHasStartupFlag(String commandLine) =>
    RegExp(r'(^|\s)"?--startup"?(\s|$)').hasMatch(commandLine);
