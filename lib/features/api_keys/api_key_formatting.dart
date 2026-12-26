import 'package:flutter/services.dart';
import 'package:perfinance/features/api_keys/api_key.dart';
import 'package:perfinance/features/expenses/expense_list_formatting.dart';

const kMaxAliasLength = 24;
const kMaxApiKeys = 10;

/// Escribe en mayúsculas sin mover el cursor.
class UpperCaseFormatter extends TextInputFormatter {
  const UpperCaseFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final upper = newValue.text.toUpperCase();
    if (upper.length == newValue.text.length) return newValue.copyWith(text: upper);
    return TextEditingValue(text: upper, selection: TextSelection.collapsed(offset: upper.length));
  }
}

/// El alias como lo guarda el servidor: mayúsculas y espacios simples.
String normalizeAlias(String value) => value.replaceAll(_spaces, ' ').trim().toUpperCase();

// Las dos listas son las de `normalize_api_key_alias` (migración 029). El ZWJ
// (U+200D) se permite porque une emojis.
final _spaces = RegExp(r'[\u0020\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]+');
final _forbidden = RegExp(r'[\[\]\x00-\x1f\x7f-\x9f\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]');

String repeatedAliasMessage(String alias) => 'Ya tienes una API key llamada $alias.';

/// Mensaje de error del alias, o null si es válido. El servidor vuelve a validar.
String? validateAlias(String value, {required Iterable<String> existing}) {
  if (_forbidden.hasMatch(value)) return 'No se permiten corchetes [ ] ni caracteres de control.';
  final alias = normalizeAlias(value);
  if (alias.isEmpty) return 'Escribe un alias para esta API key.';
  if (alias.runes.length > kMaxAliasLength) return 'Usa máximo $kMaxAliasLength caracteres.';
  if (existing.any((e) => normalizeAlias(e) == alias)) return repeatedAliasMessage(alias);
  return null;
}

bool reachedKeyLimit(List<ApiKey> keys) => keys.where((k) => !k.isLegacy).length >= kMaxApiKeys;

String keyCreatedLine(ApiKey key, {required DateTime now}) {
  final created = 'Creada ${expenseShortDate(key.createdAt.toLocal(), now: now)}';
  final rotated = key.rotatedAt;
  return rotated == null ? created : '$created · Rotada ${expenseShortDate(rotated.toLocal(), now: now)}';
}

String keyUsageText(ApiKey key, {required DateTime now}) {
  final used = key.lastUsedAt?.toLocal();
  if (used == null) return 'Sin usar';
  if (used.year == now.year && used.month == now.month && used.day == now.day) return 'Usada hoy';
  return 'Usada ${expenseShortDate(used, now: now)}';
}

String? keyHintText(ApiKey key) => key.secretHint == null ? null : '••••${key.secretHint}';
