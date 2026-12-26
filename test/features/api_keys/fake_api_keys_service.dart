import 'dart:async';

import 'package:perfinance/features/api_keys/api_key.dart';
import 'package:perfinance/features/api_keys/api_keys_service.dart';

final kSecret = 'a1b2c3d4' * 8;
final kRotatedSecret = 'f9e8d7c6' * 8;

ApiKey key(String alias, {String? id, bool legacy = false, String? hint}) => ApiKey(
      id: id ?? alias,
      alias: alias,
      secretHint: hint,
      createdAt: DateTime(2020, 12, 3),
      isLegacy: legacy,
    );

class FakeApiKeysService implements ApiKeysService {
  FakeApiKeysService([List<ApiKey>? keys]) : keys = [...?keys];

  List<ApiKey> keys;
  Object? listError;

  /// Si no es null, `list` espera hasta que se complete.
  Completer<void>? listGate;
  Object? createError;

  /// Con [createError], si el servidor alcanzó a crear la API key.
  bool createdBeforeError = false;

  /// Si no es null, `create` espera hasta que se complete.
  Completer<void>? gate;

  /// Alias que devuelve el servidor; por defecto, el enviado.
  String? serverAlias;

  /// Fallo de renombrar, rotar o eliminar.
  Object? actionError;

  final createCalls = <String>[];
  final renameCalls = <(String, String)>[];
  final rotateCalls = <String>[];
  final deleteCalls = <String>[];
  int listCalls = 0;

  @override
  Future<List<ApiKey>> list() async {
    listCalls++;
    await listGate?.future;
    if (listError != null) throw listError!;
    return [...keys];
  }

  @override
  Future<NewApiKey> create(String alias) async {
    createCalls.add(alias);
    await gate?.future;
    final saved = serverAlias ?? alias;
    if (createError == null || createdBeforeError) keys = [...keys, key(saved, id: 'new')];
    if (createError != null) throw createError!;
    return NewApiKey(id: 'new', alias: saved, secret: kSecret);
  }

  @override
  Future<String> rename(String id, String alias) async {
    renameCalls.add((id, alias));
    await _action();
    final saved = serverAlias ?? alias;
    keys = [for (final k in keys) k.id == id ? key(saved, id: id, legacy: k.isLegacy) : k];
    return saved;
  }

  @override
  Future<String> rotate(String id) async {
    rotateCalls.add(id);
    await _action();
    return kRotatedSecret;
  }

  @override
  Future<void> delete(String id) async {
    deleteCalls.add(id);
    await _action();
    keys = [...keys.where((k) => k.id != id)];
  }

  Future<void> _action() async {
    await gate?.future;
    if (actionError != null) throw actionError!;
  }
}
