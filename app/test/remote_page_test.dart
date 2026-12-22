import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quota_deck/src/screens/remote_page.dart';
import 'package:quota_deck/src/state/app_state.dart';
import 'package:quota_deck/src/theme.dart';
import 'package:quota_deck_core/quota_deck_core.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('ligar mostra o QR code e desligar apaga a chave', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('qdeck-remote-ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/remote.json');
    final remote = RemotePublisher(
      file,
      client: MockClient((_) async => http.Response('', 200)),
    );
    final state = AppState(FakeQuotaApi(), remote: remote);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: RemotePage(state: state),
      ),
    );
    expect(find.byType(QrView), findsNothing);

    Future<void> toggle() async {
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('remote-enabled')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
    }

    await toggle();
    expect(find.byType(QrView), findsOneWidget);
    expect(file.existsSync(), isTrue);

    await toggle();
    expect(find.byType(QrView), findsNothing);
    expect(file.existsSync(), isFalse);
  });
}
