import 'package:flutter_test/flutter_test.dart';
import 'package:quota_deck/src/desktop/tray_service.dart';
import 'package:quota_deck_models/quota_deck_models.dart';

import 'support/fixtures.dart';

void main() {
  group('worstTrayStatus (Ponto 17)', () {
    test('ok quando todas as janelas estão ok', () {
      final result = worstTrayStatus(
        [
          testSnapshot(windows: [testWindow(used: 42)]),
        ],
        (s) => s.windows,
        authOf: (_) => false,
      );
      expect(result.status, QuotaStatus.ok);
      expect(result.usedPercent, 42);
    });

    test(
      'limited vence critical; usedPercent é o da pior janela do conjunto',
      () {
        final result = worstTrayStatus(
          [
            testSnapshot(
              provider: ProviderId.opencode,
              windows: [testWindow(used: 96)], // critical
            ),
            testSnapshot(
              provider: ProviderId.claude,
              windows: [
                testWindow(used: 30),
                testWindow(
                  id: 'seven-day',
                  used: 100,
                  status: QuotaStatus.limited,
                ),
              ],
            ),
          ],
          (s) => s.windows,
          authOf: (_) => false,
        );
        expect(result.status, QuotaStatus.limited);
        expect(result.usedPercent, 100);
      },
    );

    test('auth sobe o piso para warning mesmo com janela ok', () {
      final result = worstTrayStatus(
        [
          testSnapshot(windows: [testWindow(used: 10)]),
        ],
        (s) => s.windows,
        authOf: (_) => true,
      );
      expect(result.status, QuotaStatus.warning);
    });

    test('auth não rebaixa critical existente', () {
      final result = worstTrayStatus(
        [
          testSnapshot(windows: [testWindow(used: 97)]),
        ],
        (s) => s.windows,
        authOf: (_) => true,
      );
      expect(result.status, QuotaStatus.critical);
    });

    test('sem snapshots: ok e usedPercent nulo', () {
      final result = worstTrayStatus(
        const [],
        (s) => s.windows,
        authOf: (_) => false,
      );
      expect(result.status, QuotaStatus.ok);
      expect(result.usedPercent, isNull);
    });
  });
}
