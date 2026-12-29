/// API key tal como la lista el servidor. Nunca trae el secreto.
class ApiKey {
  const ApiKey({
    required this.id,
    required this.alias,
    required this.createdAt,
    required this.isLegacy,
    this.secretHint,
    this.rotatedAt,
    this.lastUsedAt,
  });

  factory ApiKey.fromJson(Map<String, dynamic> json) => ApiKey(
        id: json['id'] as String,
        alias: json['alias'] as String,
        secretHint: json['secret_hint'] as String?,
        createdAt: DateTime.parse(json['created_at'] as String),
        rotatedAt: _date(json['rotated_at']),
        lastUsedAt: _date(json['last_used_at']),
        isLegacy: json['is_legacy'] as bool,
      );

  static DateTime? _date(Object? value) => value == null ? null : DateTime.parse(value as String);

  final String id;
  final String alias;
  final String? secretHint;
  final DateTime createdAt;
  final DateTime? rotatedAt;
  final DateTime? lastUsedAt;

  /// La que ya existía para Apple Wallet: no cuenta para el límite.
  final bool isLegacy;
}

/// API key recién creada. El [secret] solo vive en memoria mientras se muestra:
/// no va a providers, rutas, registros ni reportes.
class NewApiKey {
  const NewApiKey({required this.id, required this.alias, required this.secret});

  final String id;
  final String alias;
  final String secret;
}
