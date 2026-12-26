import 'dart:async';

import 'package:perfinance/features/api_keys/api_key.dart';
import 'package:perfinance/features/api_keys/api_keys_service.dart';

final kSecret = 'a1b2c3d4' * 8;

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
  Object? createError;

  /// Con [createError], si el servidor alcanzó a crear la API key.
  bool createdBeforeError = false;

  /// Si no es null, `create` espera hasta que se complete.
  Completer<void>? gate;

  /// Alias que devuelve el servidor; por defecto, el enviado.
  String? serverAlias;

  final createCalls = <String>[];
  int listCalls = 0;

  @override
  Future<List<ApiKey>> list() async {
    listCalls++;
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
}
