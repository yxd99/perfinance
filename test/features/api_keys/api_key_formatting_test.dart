import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/features/api_keys/api_key.dart';
import 'package:perfinance/features/api_keys/api_key_formatting.dart';

import 'fake_api_keys_service.dart';

void main() {
  group('mayúsculas al escribir', () {
    test('convierte y deja el cursor donde estaba', () {
      final out = const UpperCaseFormatter().formatEditUpdate(
        TextEditingValue.empty,
        const TextEditingValue(text: 'caxsa', selection: TextSelection.collapsed(offset: 3)),
      );
      expect(out.text, 'CAXSA');
      expect(out.selection, const TextSelection.collapsed(offset: 3));
    });
  });

  group('validateAlias', () {
    String? check(String v) => validateAlias(v, existing: ['WALLET', 'CASA DOS']);

    test('acepta 1 y 24 caracteres', () {
      expect(check('A'), isNull);
      expect(check('Ñ' * 24), isNull);
    });

    test('rechaza vacío y solo espacios', () {
      expect(check(''), 'Escribe un alias para esta API key.');
      expect(check('   '), 'Escribe un alias para esta API key.');
    });

    test('rechaza 25 caracteres', () {
      expect(check('A' * 25), 'Usa máximo 24 caracteres.');
    });

    test('rechaza corchetes y caracteres de control', () {
      for (final v in ['[CASA', 'CASA]', 'CA\u0001SA', 'CASA\t', 'CA\u007fSA']) {
        expect(check(v), 'No se permiten corchetes [ ] ni caracteres de control.', reason: v);
      }
    });

    test('rechaza los mismos caracteres invisibles que el servidor', () {
      for (final code in [
        0x01, 0x1f, 0x7f, 0x85, 0x9f, 0x200b, 0x200e, 0x200f, 0x2028, 0x202e, 0x2060, 0x2069, 0xfeff, //
      ]) {
        final alias = 'CA${String.fromCharCode(code)}SA';
        expect(check(alias), 'No se permiten corchetes [ ] ni caracteres de control.', reason: code.toRadixString(16));
      }
    });

    test('junta en un solo espacio los mismos separadores que el servidor', () {
      for (final code in [0x20, 0xa0, 0x1680, 0x2000, 0x200a, 0x202f, 0x205f, 0x3000]) {
        final space = String.fromCharCode(code);
        final reason = code.toRadixString(16);
        expect(normalizeAlias('${space}casa$space${space}dos$space'), 'CASA DOS', reason: reason);
        expect(check('casa${space}dos'), 'Ya tienes una API key llamada CASA DOS.', reason: reason);
      }
    });

    test('deja el ZWJ de los emojis', () {
      const family = '\u{1F468}\u200d\u{1F469}';
      expect(check(family), isNull);
      expect(normalizeAlias(family), family);
    });

    test('rechaza un alias repetido, sin importar mayúsculas ni espacios', () {
      expect(check(' casa   dos '), 'Ya tienes una API key llamada CASA DOS.');
      expect(check('wallet'), 'Ya tienes una API key llamada WALLET.');
    });
  });

  test('el límite de 10 no cuenta la API key heredada', () {
    final nine = [for (var i = 0; i < 9; i++) key('K$i')];
    expect(reachedKeyLimit([...nine, key('WALLET', legacy: true)]), isFalse);
    expect(reachedKeyLimit([...nine, key('K9')]), isTrue);
  });

  group('textos de cada fila', () {
    final now = DateTime(2026, 12, 25, 15);
    ApiKey make({DateTime? rotated, DateTime? used, String? hint, DateTime? created}) => ApiKey(
          id: '1',
          alias: 'CASA',
          secretHint: hint,
          createdAt: created ?? DateTime(2026, 12, 3),
          rotatedAt: rotated,
          lastUsedAt: used,
          isLegacy: false,
        );

    test('creada, con y sin rotación, y con año si es de otro año', () {
      expect(keyCreatedLine(make(), now: now), 'Creada 3 dic');
      expect(keyCreatedLine(make(rotated: DateTime(2026, 12, 18)), now: now), 'Creada 3 dic · Rotada 18 dic');
      expect(keyCreatedLine(make(created: DateTime(2025, 11, 3)), now: now), 'Creada 3 nov 2025');
    });

    test('último uso: hoy, otra fecha o sin usar', () {
      expect(keyUsageText(make(used: DateTime(2026, 12, 25, 1)), now: now), 'Usada hoy');
      expect(keyUsageText(make(used: DateTime(2026, 12, 22)), now: now), 'Usada 22 dic');
      expect(keyUsageText(make(), now: now), 'Sin usar');
    });

    test('pista del secreto solo si la hay', () {
      expect(keyHintText(make(hint: '5678')), '••••5678');
      expect(keyHintText(make()), isNull);
    });
  });
}
