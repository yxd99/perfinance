import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/features/api_keys/api_keys_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fake_api_keys_service.dart';

void main() {
  final calls = <(String, Map<String, dynamic>?)>[];
  setUp(calls.clear);

  SupabaseApiKeysService service(Object? Function() answer) => SupabaseApiKeysService((fn, {params}) async {
        calls.add((fn, params));
        return answer();
      });

  test('list llama list_api_keys y mapea las filas, también con nulos', () async {
    final keys = await service(() => [
          {
            'id': '1',
            'alias': 'WALLET',
            'secret_hint': null,
            'created_at': '2026-12-03T10:00:00+00:00',
            'rotated_at': null,
            'last_used_at': null,
            'is_legacy': true,
          },
          {
            'id': '2',
            'alias': 'CASA',
            'secret_hint': '5678',
            'created_at': '2026-12-03T10:00:00+00:00',
            'rotated_at': '2026-12-18T10:00:00+00:00',
            'last_used_at': '2026-12-22T10:00:00+00:00',
            'is_legacy': false,
          },
        ]).list();

    expect(calls.single.$1, 'list_api_keys');
    expect(calls.single.$2, isNull);
    expect(keys.first.isLegacy, isTrue);
    expect(keys.first.secretHint, isNull);
    expect(keys.first.rotatedAt, isNull);
    expect(keys.first.lastUsedAt, isNull);
    expect(keys.last.alias, 'CASA');
    expect(keys.last.secretHint, '5678');
    expect(keys.last.createdAt, DateTime.utc(2026, 12, 3, 10));
    expect(keys.last.rotatedAt, DateTime.utc(2026, 12, 18, 10));
    expect(keys.last.lastUsedAt, DateTime.utc(2026, 12, 22, 10));
  });

  final created = {'id': '9', 'alias': 'CASA', 'secret': kSecret, 'secret_hint': 'b2c3', 'created_at': '2026-12-25T10:00:00Z'};

  for (final (name, answer) in [('objeto', created), ('lista de una fila', [created])]) {
    test('create envía alias y desfase horario y lee la respuesta como $name', () async {
      final key = await service(() => answer).create('CASA');

      expect(calls.single.$1, 'create_api_key');
      expect(calls.single.$2, {
        'p_alias': 'CASA',
        'p_utc_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
      });
      expect(key.id, '9');
      expect(key.alias, 'CASA');
      expect(key.secret, kSecret);
    });
  }

  for (final (code, error) in [
    ('invalid_alias', ApiKeyError.invalidAlias),
    ('alias_taken', ApiKeyError.aliasTaken),
    ('key_limit_reached', ApiKeyError.keyLimitReached),
    ('key_not_found', ApiKeyError.keyNotFound),
    ('invalid_utc_offset', ApiKeyError.invalidUtcOffset),
    ('otra cosa', ApiKeyError.unknown),
  ]) {
    test('el código «$code» se vuelve $error', () async {
      final s = service(() => throw PostgrestException(message: code));
      await expectLater(s.create('CASA'), throwsA(isA<ApiKeyException>().having((e) => e.error, 'error', error)));
    });
  }

  test('una respuesta ilegible no arrastra el secreto al error que se reporta', () async {
    final s = service(() => {...created, 'alias': null});
    try {
      await s.create('CASA');
      fail('debió fallar');
    } on ApiKeyException catch (e) {
      expect(e.error, ApiKeyError.unknown);
      expect(e.toString(), isNot(contains(kSecret)));
    }
  });

  test('un error del servidor no arrastra su cuerpo al error que se reporta', () async {
    final s = service(() => throw PostgrestException(message: 'fila $kSecret', details: kSecret));
    try {
      await s.create('CASA');
      fail('debió fallar');
    } on ApiKeyException catch (e) {
      expect(e.toString(), isNot(contains(kSecret)));
    }
  });

  test('rename envía id y alias y devuelve el alias del servidor', () async {
    final alias = await service(() => {'id': '1', 'alias': 'CASA DOS'}).rename('1', 'casa dos');
    expect(calls.single.$1, 'rename_api_key');
    expect(calls.single.$2, {'p_id': '1', 'p_alias': 'casa dos'});
    expect(alias, 'CASA DOS');
  });

  test('rotate envía id y desfase horario y devuelve el secreto', () async {
    final secret = await service(() => [
          {'id': '1', 'secret': kSecret, 'secret_hint': 'c3d4', 'rotated_at': '2026-12-25T10:00:00Z'}
        ]).rotate('1');
    expect(calls.single.$1, 'rotate_api_key');
    expect(calls.single.$2, {'p_id': '1', 'p_utc_offset_minutes': DateTime.now().timeZoneOffset.inMinutes});
    expect(secret, kSecret);
  });

  test('delete envía el id y no espera respuesta', () async {
    await service(() => null).delete('1');
    expect(calls.single.$1, 'delete_api_key');
    expect(calls.single.$2, {'p_id': '1'});
  });

  for (final (name, call) in <(String, Future<Object?> Function(ApiKeysService))>[
    ('rename', (s) => s.rename('1', 'CASA')),
    ('rotate', (s) => s.rotate('1')),
    ('delete', (s) => s.delete('1')),
  ]) {
    test('$name traduce el código y no arrastra el cuerpo del error', () async {
      final s = service(() => throw PostgrestException(message: 'key_not_found', details: kSecret));
      try {
        await call(s);
        fail('debió fallar');
      } on ApiKeyException catch (e) {
        expect(e.error, ApiKeyError.keyNotFound);
        expect(e.toString(), isNot(contains(kSecret)));
      }
    });
  }

  test('una rotación ilegible no arrastra el secreto', () async {
    try {
      await service(() => {'secret': kSecret.codeUnits}).rotate('1');
      fail('debió fallar');
    } on ApiKeyException catch (e) {
      expect(e.toString(), isNot(contains(kSecret)));
    }
  });

  testWidgets('cada llamada se corta a los 10 segundos', (tester) async {
    final s = SupabaseApiKeysService((fn, {params}) => Completer<Object?>().future);
    final errors = <Object>[];
    unawaited(s.list().then((_) {}, onError: errors.add));
    unawaited(s.create('CASA').then((_) {}, onError: errors.add));

    await tester.pump(const Duration(seconds: 9));
    expect(errors, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(errors.map((e) => (e as ApiKeyException).error), [ApiKeyError.timeout, ApiKeyError.timeout]);
  });
}
