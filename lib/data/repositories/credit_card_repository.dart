import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:sqflite/sqflite.dart';

final creditCardRepositoryProvider = Provider<CreditCardRepository>((ref) {
  return CreditCardRepository(ref);
});

class CreditCardRepository {
  CreditCardRepository(this._ref, {dynamic dbOverride}) : _dbOverride = dbOverride;
  final Ref? _ref;
  final dynamic _dbOverride;

  Future<Database> get _db async {
    if (_dbOverride != null) return _dbOverride as Database;
    return _ref!.read(databaseProvider.future);
  }

  Future<List<CreditCard>> getAll(String userId, {bool includeInactive = false}) async {
    final db = await _db;
    final where = includeInactive
        ? 'user_id = ? AND sync_status != ? AND deleted_at IS NULL'
        : 'user_id = ? AND sync_status != ? AND deleted_at IS NULL AND is_active = 1';
    final rows = await db.query(
      tableCreditCards,
      where: where,
      whereArgs: [userId, 'pending_delete'],
    );
    return rows.map((r) => _rowToCard(r)).toList();
  }

  Future<List<CreditCard>> getPendingForPush(String userId) async {
    final db = await _db;
    final rows = await db.query(
      tableCreditCards,
      where: 'user_id = ? AND sync_status != ?',
      whereArgs: [userId, 'synced'],
    );
    return rows.map((r) => _rowToCard(r)).toList();
  }

  /// Nombre por id, incluidos los borrados: su historial sigue visible.
  Future<Map<String, String>> getNames(String userId) async {
    final db = await _db;
    final rows = await db.query(
      tableCreditCards,
      columns: ['id', 'alias'],
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    return {for (final r in rows) r['id'] as String: r['alias'] as String};
  }

  Future<CreditCard?> getById(String id) async {
    final db = await _db;
    final rows = await db.query(tableCreditCards, where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return _rowToCard(rows.first);
  }

  Future<void> insert(CreditCard card) async {
    final db = await _db;
    final now = DateTime.now().toIso8601String();
    await db.insert(
      tableCreditCards,
      {
        'id': card.id,
        'user_id': card.userId,
        'alias': card.alias,
        'cut_off_day': card.cutOffDay,
        'management_fee': card.managementFee,
        'is_active': card.isActive ? 1 : 0,
        'color_slot': card.colorSlot,
        columnSyncStatus: 'pending_insert',
        columnUpdatedAt: now,
        'created_at': now,
      },
    );
  }

  Future<void> update(CreditCard card) async {
    final db = await _db;
    final now = DateTime.now().toIso8601String();
    await db.update(
      tableCreditCards,
      {
        'alias': card.alias,
        'cut_off_day': card.cutOffDay,
        'management_fee': card.managementFee,
        'color_slot': card.colorSlot,
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: now,
      },
      where: 'id = ?',
      whereArgs: [card.id],
    );
  }

  /// Cambia el estado activo/inactivo de la tarjeta. Único punto de escritura para is_active.
  Future<void> setActive(String cardId, bool isActive) async {
    final db = await _db;
    await db.update(
      tableCreditCards,
      {
        'is_active': isActive ? 1 : 0,
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [cardId],
    );
  }

  /// Borrado blando, tenga pagos o no: otro dispositivo puede tener pagos que
  /// este no ha visto. Uno nunca subido sigue `pending_insert`.
  Future<void> delete(String id) => _softDelete(
        id,
        "CASE $columnSyncStatus WHEN 'pending_insert' THEN 'pending_insert' ELSE 'pending_update' END",
      );

  Future<void> markSynced(String id) async {
    final db = await _db;
    await db.update(
      tableCreditCards,
      {columnSyncStatus: 'synced', columnUpdatedAt: DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Aplica un borrado que la nube ya no tiene (lápidas antiguas). Si quedan
  /// hijas sin subir, el padre vuelve a subir (ya borrado) para que puedan entrar.
  Future<void> deleteLocal(String id) {
    const unsent = "IN ('pending_insert', 'pending_update')";
    return _softDelete(
      id,
      'CASE WHEN EXISTS (SELECT 1 FROM $tableCardPayments '
      'WHERE card_id = $tableCreditCards.id AND $columnSyncStatus $unsent) '
      'OR EXISTS (SELECT 1 FROM $tableMinPaymentConfigs '
      'WHERE card_id = $tableCreditCards.id AND $columnSyncStatus $unsent) '
      "THEN 'pending_insert' ELSE 'synced' END",
    );
  }

  Future<void> _softDelete(String id, String syncStatusSql) async {
    final db = await _db;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.rawUpdate(
      'UPDATE $tableCreditCards SET deleted_at = COALESCE(deleted_at, ?), is_active = 0, '
      '$columnSyncStatus = $syncStatusSql, $columnUpdatedAt = ? WHERE id = ?',
      [now, now, id],
    );
  }

  Future<void> upsertFromRemote(CreditCard card) async {
    final db = await _db;
    final existing = await db.query(tableCreditCards, where: 'id = ?', whereArgs: [card.id]);
    if (existing.isNotEmpty && (existing.first[columnSyncStatus] as String?) != 'synced') {
      return;
    }
    final now = DateTime.now().toIso8601String();
    await upsertRowById(
      db,
      tableCreditCards,
      {
        'id': card.id,
        'user_id': card.userId,
        'alias': card.alias,
        'cut_off_day': card.cutOffDay,
        'management_fee': card.managementFee,
        'is_active': card.isActive ? 1 : 0,
        'color_slot': card.colorSlot,
        'deleted_at': card.deletedAt,
        columnSyncStatus: 'synced',
        columnUpdatedAt: card.updatedAt ?? now,
        'created_at': card.createdAt ?? now,
      },
      );
  }

  static CreditCard _rowToCard(Map<String, dynamic> r) {
    return CreditCard(
      id: r['id'] as String,
      userId: r['user_id'] as String,
      alias: r['alias'] as String,
      cutOffDay: r['cut_off_day'] as int,
      managementFee: (r['management_fee'] as num).toDouble(),
      isActive: (r['is_active'] as int? ?? 1) == 1,
      colorSlot: r['color_slot'] as int?,
      deletedAt: r['deleted_at'] as String?,
      syncStatus: r[columnSyncStatus] as String? ?? 'synced',
      updatedAt: r[columnUpdatedAt] as String?,
      createdAt: r['created_at'] as String?,
    );
  }
}
