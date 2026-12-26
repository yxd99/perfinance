import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/features/api_keys/api_key.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum ApiKeyError { invalidAlias, aliasTaken, keyLimitReached, keyNotFound, invalidUtcOffset, timeout, unknown }

/// Error ya depurado: no conserva mensajes ni cuerpos de la respuesta, que
/// podrían traer el secreto y terminar en un reporte.
class ApiKeyException implements Exception {
  const ApiKeyException(this.error, {this.cause});

  final ApiKeyError error;

  /// Solo el tipo y el código del error original.
  final String? cause;

  @override
  String toString() => 'ApiKeyException(${error.name}${cause == null ? '' : ', $cause'})';
}

/// API keys: viven solo en la nube, por eso no pasan por SQLite.
abstract class ApiKeysService {
  Future<List<ApiKey>> list();
  Future<NewApiKey> create(String alias);

  /// Devuelve el alias como quedó guardado.
  Future<String> rename(String id, String alias);

  /// Devuelve el secreto nuevo.
  Future<String> rotate(String id);

  Future<void> delete(String id);
}

typedef ApiKeysRpc = Future<Object?> Function(String function, {Map<String, dynamic>? params});

const _codes = {
  'invalid_alias': ApiKeyError.invalidAlias,
  'alias_taken': ApiKeyError.aliasTaken,
  'key_limit_reached': ApiKeyError.keyLimitReached,
  'key_not_found': ApiKeyError.keyNotFound,
  'invalid_utc_offset': ApiKeyError.invalidUtcOffset,
};

class SupabaseApiKeysService implements ApiKeysService {
  SupabaseApiKeysService(this._rpc);

  static const _timeout = Duration(seconds: 10);

  final ApiKeysRpc _rpc;

  @override
  Future<List<ApiKey>> list() => _call(
        'list_api_keys',
        null,
        (data) => [for (final row in data as List) ApiKey.fromJson(row as Map<String, dynamic>)],
      );

  static int get _utcOffset => DateTime.now().timeZoneOffset.inMinutes;

  static Map<String, dynamic> _row(Object? data) => (data is List ? data.single : data) as Map<String, dynamic>;

  @override
  Future<String> rename(String id, String alias) => _call(
        'rename_api_key',
        {'p_id': id, 'p_alias': alias},
        (data) => _row(data)['alias'] as String,
      );

  @override
  Future<String> rotate(String id) => _call(
        'rotate_api_key',
        {'p_id': id, 'p_utc_offset_minutes': _utcOffset},
        (data) => _row(data)['secret'] as String,
      );

  @override
  Future<void> delete(String id) => _call('delete_api_key', {'p_id': id}, (_) {});

  @override
  Future<NewApiKey> create(String alias) => _call(
        'create_api_key',
        {'p_alias': alias, 'p_utc_offset_minutes': _utcOffset},
        (data) {
          final row = _row(data);
          return NewApiKey(id: row['id'] as String, alias: row['alias'] as String, secret: row['secret'] as String);
        },
      );

  Future<T> _call<T>(String function, Map<String, dynamic>? params, T Function(Object? data) parse) async {
    try {
      return parse(await _rpc(function, params: params).timeout(_timeout));
    } on PostgrestException catch (e, st) {
      Error.throwWithStackTrace(
        ApiKeyException(_codes[e.message] ?? ApiKeyError.unknown, cause: 'PostgrestException ${e.code}'),
        st,
      );
    } on TimeoutException catch (_, st) {
      Error.throwWithStackTrace(const ApiKeyException(ApiKeyError.timeout), st);
    } catch (e, st) {
      Error.throwWithStackTrace(ApiKeyException(ApiKeyError.unknown, cause: '${e.runtimeType}'), st);
    }
  }
}

final apiKeysServiceProvider = Provider<ApiKeysService>(
  (ref) => SupabaseApiKeysService(
    (function, {params}) async => await Supabase.instance.client.rpc(function, params: params),
  ),
);

/// Un fallo lo reporta `ErrorReporterProviderObserver`.
final apiKeysProvider = FutureProvider.autoDispose<List<ApiKey>>((ref) => ref.watch(apiKeysServiceProvider).list());
