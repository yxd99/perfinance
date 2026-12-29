import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/models/debt.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:sqflite/sqflite.dart';

final debtRepositoryProvider = Provider<DebtRepository>((ref) {
  return DebtRepository(ref);
});

class DebtRepository {
  DebtRepository(this._ref, {Database? dbOverride}) : _dbOverride = dbOverride;
  final Ref? _ref;
  final Database? _dbOverride;

  Future<Database> get _db async {
    if (_dbOverride != null) return _dbOverride;
    return _ref!.read(databaseProvider.future);
  }

  Future<List<Debt>> getAll(String userId) async {
    final db = await _db;
    final rows = await db.query(
      tableDebts,
      where: 'user_id = ? AND sync_status != ? AND deleted_at IS NULL',
      whereArgs: [userId, 'pending_delete'],
      orderBy: 'due_date ASC',
    );
    return rows.map(_rowToDebt).toList();
  }

  /// Nombre por id, incluidos los borrados: su historial sigue visible.
  Future<Map<String, String>> getNames(String userId) async {
    final db = await _db;
    final rows = await db.query(
      tableDebts,
      columns: ['id', 'name'],
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    return {for (final r in rows) r['id'] as String: r['name'] as String};
  }

  Future<Debt?> getById(String id) async {
    final db = await _db;
    final rows = await db.query(tableDebts, where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return _rowToDebt(rows.first);
  }

  Future<List<Debt>> getPendingForPush(String userId) async {
    final db = await _db;
    final rows = await db.query(
      tableDebts,
      where: 'user_id = ? AND sync_status != ?',
      whereArgs: [userId, 'synced'],
    );
    return rows.map(_rowToDebt).toList();
  }

  Future<void> insert(Debt d) async {
    final db = await _db;
    final now = DateTime.now().toIso8601String();
    await db.insert(
      tableDebts,
      {
        'id': d.id,
        'user_id': d.userId,
        'name': d.name,
        'total_amount': d.totalAmount,
        'number_of_installments': d.numberOfInstallments,
        'due_date': d.dueDate.toIso8601String(),
        'status': d.status.wire,
        columnSyncStatus: 'pending_insert',
        columnUpdatedAt: now,
        'created_at': now,
      },
    );
  }

  Future<void> update(Debt d) async {
    final db = await _db;
    await db.update(
      tableDebts,
      {
        'name': d.name,
        'total_amount': d.totalAmount,
        'number_of_installments': d.numberOfInstallments,
        'due_date': d.dueDate.toIso8601String(),
        'status': d.status.wire,
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [d.id],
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
      tableDebts,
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
      'CASE WHEN EXISTS (SELECT 1 FROM $tableDebtPayments '
      'WHERE debt_id = $tableDebts.id AND $columnSyncStatus $unsent) '
      "THEN 'pending_insert' ELSE 'synced' END",
    );
  }

  Future<void> _softDelete(String id, String syncStatusSql) async {
    final db = await _db;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.rawUpdate(
      'UPDATE $tableDebts SET deleted_at = COALESCE(deleted_at, ?), status = \'hidden\', '
      '$columnSyncStatus = $syncStatusSql, $columnUpdatedAt = ? WHERE id = ?',
      [now, now, id],
    );
  }

  Future<void> upsertFromRemote(Debt d) async {
    final db = await _db;
    final existing = await db.query(tableDebts, where: 'id = ?', whereArgs: [d.id]);
    if (existing.isNotEmpty && (existing.first[columnSyncStatus] as String?) != 'synced') {
      return;
    }
    final now = DateTime.now().toIso8601String();
    await upsertRowById(
      db,
      tableDebts,
      {
        'id': d.id,
        'user_id': d.userId,
        'name': d.name,
        'total_amount': d.totalAmount,
        'number_of_installments': d.numberOfInstallments,
        'due_date': d.dueDate.toIso8601String(),
        'status': d.status.wire,
        'deleted_at': d.deletedAt,
        columnSyncStatus: 'synced',
        columnUpdatedAt: d.updatedAt ?? now,
        'created_at': d.createdAt ?? now,
      },
      );
  }

  /// Registra lo que falta (si falta algo) y marca la deuda pagada, todo o nada.
  /// Devuelve el pago creado; en una deuda ya pagada no hace nada.
  Future<DebtPayment?> payRemaining(
    String debtId, {
    required String paymentId,
    String? paymentMethodId,
  }) async {
    final db = await _db;
    return db.transaction((txn) async {
      final rows = await txn.query(tableDebts, where: 'id = ? AND deleted_at IS NULL', whereArgs: [debtId]);
      if (rows.isEmpty) throw StateError('Debt not found');
      final debt = _rowToDebt(rows.first);
      if (debt.status == DebtStatus.paid) return null;

      final paid = await txn.rawQuery(
        'SELECT COALESCE(SUM(amount), 0) AS total FROM $tableDebtPayments '
        'WHERE debt_id = ? AND $columnSyncStatus != ?',
        [debtId, 'pending_delete'],
      );
      final cents = ((debt.totalAmount - (paid.first['total'] as num)) * 100).round();
      final now = DateTime.now();
      final stamp = now.toIso8601String();

      DebtPayment? payment;
      if (cents > 0) {
        payment = DebtPayment(
          id: paymentId,
          debtId: debtId,
          amount: cents / 100,
          date: now,
          paymentMethodId: paymentMethodId,
          syncStatus: 'pending_insert',
          updatedAt: stamp,
          createdAt: stamp,
        );
        await txn.insert(tableDebtPayments, {
          'id': payment.id,
          'debt_id': payment.debtId,
          'amount': payment.amount,
          'date': stamp,
          'payment_method_id': paymentMethodId,
          columnSyncStatus: 'pending_insert',
          columnUpdatedAt: stamp,
          'created_at': stamp,
        });
      }
      await txn.rawUpdate(
        'UPDATE $tableDebts SET status = ?, '
        "$columnSyncStatus = CASE $columnSyncStatus WHEN 'pending_insert' THEN 'pending_insert' ELSE 'pending_update' END, "
        '$columnUpdatedAt = ? WHERE id = ?',
        [DebtStatus.paid.wire, stamp, debtId],
      );
      return payment;
    });
  }

  Future<void> payDebt(String id) async {
    final db = await _db;
    await db.update(
      tableDebts,
      {
        'status': DebtStatus.paid.wire,
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> reactivateDebt(String id) async {
    final db = await _db;
    await db.update(
      tableDebts,
      {
        'status': DebtStatus.active.wire,
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> hideDebt(String id) async {
    final db = await _db;
    await db.update(
      tableDebts,
      {
        'status': DebtStatus.hidden.wire,
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Debt _rowToDebt(Map<String, dynamic> r) {
    return Debt(
      id: r['id'] as String,
      userId: r['user_id'] as String,
      name: r['name'] as String,
      totalAmount: (r['total_amount'] as num).toDouble(),
      numberOfInstallments: r['number_of_installments'] as int,
      dueDate: DateTime.parse(r['due_date'] as String),
      deletedAt: r['deleted_at'] as String?,
      syncStatus: r[columnSyncStatus] as String? ?? 'synced',
      updatedAt: r[columnUpdatedAt] as String?,
      createdAt: r['created_at'] as String?,
      status: DebtStatusX.fromWire(r['status'] as String?),
    );
  }
}
