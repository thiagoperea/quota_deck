import 'package:flutter_test/flutter_test.dart';
import 'package:quota_deck/src/desktop/startup_service.dart';

void main() {
  group('Exec= do autostart Linux', () {
    test('caminho simples só ganha aspas', () {
      expect(
        StartupService.desktopExecArgument('/opt/quota deck/quota_deck'),
        '"/opt/quota deck/quota_deck"',
      );
    });

    test(r'escapa \ ` $ " e % conforme a especificação', () {
      expect(StartupService.desktopExecArgument(r'/a\b'), r'"/a\\\\b"');
      expect(StartupService.desktopExecArgument(r'/a$HOME'), r'"/a\\$HOME"');
      expect(StartupService.desktopExecArgument('/a`id`'), r'"/a\\`id\\`"');
      expect(StartupService.desktopExecArgument('/a"b'), r'"/a\\"b"');
      expect(StartupService.desktopExecArgument('/100%/x'), '"/100%%/x"');
    });
  });

  group('LaunchAgent do macOS', () {
    final desired = StartupService.macLaunchAgentPlist('/Applications/Q.app');

    test('plist escapa XML e passa --startup', () {
      final plist = StartupService.macLaunchAgentPlist('/A&B/<Q>.app');
      expect(plist, contains('<string>/A&amp;B/&lt;Q&gt;.app</string>'));
      expect(plist, contains('<string>--startup</string>'));
    });

    test('reaplicar o mesmo estado não roda launchctl', () {
      expect(
        StartupService.planMacLaunchAgent(
          enabled: true,
          existingContent: desired,
          desiredContent: desired,
        ),
        MacLaunchAgentPlan.nothing,
      );
      expect(
        StartupService.planMacLaunchAgent(
          enabled: false,
          existingContent: null,
          desiredContent: desired,
        ),
        MacLaunchAgentPlan.nothing,
      );
    });

    test('só carrega/descarrega quando o estado muda', () {
      expect(
        StartupService.planMacLaunchAgent(
          enabled: true,
          existingContent: null,
          desiredContent: desired,
        ),
        MacLaunchAgentPlan.writeAndLoad,
      );
      expect(
        StartupService.planMacLaunchAgent(
          enabled: true,
          existingContent: 'antigo',
          desiredContent: desired,
        ),
        MacLaunchAgentPlan.rewriteAndReload,
      );
      expect(
        StartupService.planMacLaunchAgent(
          enabled: false,
          existingContent: desired,
          desiredContent: desired,
        ),
        MacLaunchAgentPlan.unloadAndDelete,
      );
    });
  });
}
