import 'package:quota_deck_models/quota_deck_models.dart';
import 'package:test/test.dart';

void main() {
  group('parseDate', () {
    test('string numérica é epoch (segundos ou ms)', () {
      final expected = DateTime.fromMillisecondsSinceEpoch(
        1794163949000,
        isUtc: true,
      );
      expect(parseDate('1794163949'), expected);
      expect(parseDate('1794163949000'), expected);
      expect(parseDate(' 1794163949.0 '), expected);
    });

    test('ISO sem fuso é UTC, não hora local', () {
      expect(parseDate('2026-11-08T12:00:00'), DateTime.utc(2026, 11, 8, 12));
      expect(
        parseDate('2026-11-08 12:00:00.500'),
        DateTime.utc(2026, 11, 8, 12, 0, 0, 500),
      );
    });

    test('ISO com fuso continua respeitando o offset', () {
      expect(
        parseDate('2026-11-08T12:00:00-03:00'),
        DateTime.utc(2026, 11, 8, 15),
      );
      expect(parseDate('2026-11-08T12:00:00Z'), DateTime.utc(2026, 11, 8, 12));
    });

    test('lixo continua null', () {
      expect(parseDate('amanhã'), isNull);
      expect(parseDate(''), isNull);
    });
  });

  group('redact', () {
    test('chaves JSON sensíveis via isSensitiveKey', () {
      final out = redact(
        '{"token":"abc123","access":"acc-1","refresh":"ref-2",'
        '"csrfToken":"csrf-3","email":"a@b.com","label":"ok"}',
      );
      expect(out, isNot(contains('abc123')));
      expect(out, isNot(contains('acc-1')));
      expect(out, isNot(contains('ref-2')));
      expect(out, isNot(contains('csrf-3')));
      expect(out, contains('"label":"ok"'));
      expect(out, contains('"token":"<redacted>"'));
    });

    test('chaves antigas continuam cobertas', () {
      final out = redact(
        '{"access_token": "x1", "refreshToken":"x2", "api_key":"x3"}',
      );
      expect(out, isNot(contains('x1')));
      expect(out, isNot(contains('x2')));
      expect(out, isNot(contains('x3')));
    });

    test('Bearer cobre base64 com + / =', () {
      final out = redact('Authorization: Bearer ab+cd/ef==');
      expect(out, isNot(contains('ab+cd')));
      expect(out, isNot(contains('ef==')));
      expect(out, contains('<redacted>'));
    });

    test('isSensitiveKey', () {
      expect(isSensitiveKey('access'), isTrue);
      expect(isSensitiveKey('refresh'), isTrue);
      expect(isSensitiveKey('csrfToken'), isTrue);
      expect(isSensitiveKey('label'), isFalse);
      expect(isSensitiveKey('accessibility'), isFalse);
    });
  });
}
