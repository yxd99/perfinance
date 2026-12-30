import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

final automaticPaymentRepositoryProvider = Provider<AutomaticPaymentRepository>((ref) {
  return AutomaticPaymentRepository(ref);
});

/// Id calculado del egreso de un pago sin servicio: mismo pago y misma fecha dan
/// el mismo egreso, también en un reintento o en otro teléfono.
String automaticExpenseId(String paymentId, DateTime date) => const Uuid().v5(
      Uuid.NAMESPACE_OID,
      '$paymentId:${DateTime(date.year, date.month, date.day).toIso8601String()}',
    );

class AutomaticPaymentRepository {
  AutomaticPaymentRepository(this._ref, {dynamic dbOverride}) : _dbOverride = dbOverride;
  final Ref? _ref;
  final dynamic _dbOverride;

  Future<Database> get _db async {
    if (_dbOverride != null) return _dbOverride as Database;
    return _ref!.read(databaseProvider.future);
  }

  Future<List<AutomaticPayment>> getAll(String userId) async {
    final db = await _db;
    final rows = await db.query(
      tableAutomaticPayments,
      where: 'user_id = ? AND sync_status != ?',
      whereArgs: [userId, 'pending_delete'],
      orderBy: 'next_run_date ASC',
    );
    return rows.map(fromRow).toList();
  }

  /// Pagos cuya próxima fecha de ejecución es hoy o ya pasó.
  Future<List<AutomaticPayment>> getDue(String userId, DateTime onOrBefore) async {
    final db = await _db;
    final dateStr = '${onOrBefore.year.toString().padLeft(4, '0')}-${onOrBefore.month.toString().padLeft(2, '0')}-${onOrBefore.day.toString().padLeft(2, '0')}';
    final rows = await db.query(
      tableAutomaticPayments,
      // Mientras su servicio esté en pausa, el auto-pago no cobra.
      where: "user_id = ? AND sync_status != ? AND status = 'active' AND substr(next_run_date, 1, 10) <= ? "
          'AND NOT EXISTS (SELECT 1 FROM $tableHouseholdServices s '
          "WHERE s.automatic_payment_id = $tableAutomaticPayments.id AND s.deleted_at IS NULL AND s.status = 'paused')",
      whereArgs: [userId, 'pending_delete', dateStr],
      orderBy: 'next_run_date ASC',
    );
    return rows.map(fromRow).toList();
  }

  Future<List<AutomaticPayment>> getPendingForPush(String userId) async {
    final db = await _db;
    final rows = await db.query(
      tableAutomaticPayments,
      where: 'user_id = ? AND sync_status != ?',
      whereArgs: [userId, 'synced'],
    );
    return rows.map(fromRow).toList();
  }

  Future<void> insert(AutomaticPayment p) async {
    final db = await _db;
    await db.insert(tableAutomaticPayments, newRow(p));
  }

  /// Fila de un pago automático nuevo, pendiente de subir.
  static Map<String, Object?> newRow(AutomaticPayment p) {
    final now = DateTime.now().toIso8601String();
    return {
      'id': p.id,
      'user_id': p.userId,
      'payment_type': p.paymentType,
      'payment_ref': p.paymentRef,
      'amount': p.amount,
      'description': p.description,
      'next_run_date': p.nextRunDate.toIso8601String(),
      'payment_day_of_month': p.paymentDayOfMonth,
      'frequency': p.frequency,
      'status': p.status,
      columnSyncStatus: 'pending_insert',
      columnUpdatedAt: now,
      'created_at': now,
    };
  }

  /// Registra el cobro de un periodo y avanza la fecha en una sola operación.
  /// Si el egreso ya existe (reintento u otro teléfono), solo avanza la fecha.
  /// Si un servicio del hogar usa el pago, el egreso es el de ese servicio y no
  /// se crea cuando su periodo ya está pagado. Devuelve true si creó el egreso.
  Future<bool> recordCharge(AutomaticPayment p, Expense expense, DateTime nextRun) async {
    final db = await _db;
    return db.transaction((txn) async {
      final service = await _linkedService(txn, p.id);
      final charge = service == null ? expense : _serviceCharge(service, expense);
      final existing = await txn.query(
        tableExpenses,
        columns: ['id'],
        where: 'id = ? OR (service_id = ? AND service_due_date = ?)',
        whereArgs: [charge.id, charge.serviceId ?? '', dateKey(expense.date)],
      );
      if (existing.isEmpty) await txn.insert(tableExpenses, ExpenseRepository.newRow(charge));
      await txn.update(
        tableAutomaticPayments,
        {
          'next_run_date': nextRun.toIso8601String(),
          columnSyncStatus: 'pending_update',
          columnUpdatedAt: DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [p.id],
      );
      return existing.isEmpty;
    });
  }

  static Future<HouseholdService?> _linkedService(DatabaseExecutor db, String id) async {
    final rows = await db.query(
      tableHouseholdServices,
      where: 'automatic_payment_id = ? AND deleted_at IS NULL',
      whereArgs: [id],
      orderBy: 'created_at, id',
      limit: 1,
    );
    return rows.isEmpty ? null : HouseholdService.fromJson(rows.first);
  }

  /// El cobro queda por validar, salvo que la persona pidiera que no le pregunten.
  static Expense _serviceCharge(HouseholdService service, Expense e) => Expense(
        id: serviceExpenseId(service.id, e.date),
        userId: e.userId,
        amount: e.amount,
        date: e.date,
        paymentType: e.paymentType,
        paymentRef: e.paymentRef,
        description: service.name,
        serviceId: service.id,
        serviceDueDate: e.date,
        serviceValidatedAt:
            service.validationEnabled ? null : DateTime.now().toUtc().toIso8601String(),
        autoGenerated: e.autoGenerated,
      );

  Future<void> updateNextRunDate(String id, DateTime nextRunDate) async {
    final db = await _db;
    await db.update(
      tableAutomaticPayments,
      {
        'next_run_date': nextRunDate.toIso8601String(),
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> update(AutomaticPayment p) async {
    final db = await _db;
    await db.update(
      tableAutomaticPayments,
      {
        'payment_type': p.paymentType,
        'payment_ref': p.paymentRef,
        'amount': p.amount,
        'description': p.description,
        'next_run_date': p.nextRunDate.toIso8601String(),
        'payment_day_of_month': p.paymentDayOfMonth,
        'frequency': p.frequency,
        'status': p.status,
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [p.id],
    );
  }

  Future<void> delete(String id) async => deleteWith(await _db, id);

  /// Igual que [delete], dentro de la transacción de otro repositorio.
  static Future<void> deleteWith(DatabaseExecutor db, String id) async {
    final row = await db.query(tableAutomaticPayments, where: 'id = ?', whereArgs: [id]);
    if (row.isEmpty) return;
    if (row.first[columnSyncStatus] == 'pending_insert') {
      await db.delete(tableAutomaticPayments, where: 'id = ?', whereArgs: [id]);
    } else {
      await db.update(
        tableAutomaticPayments,
        {columnSyncStatus: 'pending_delete', columnUpdatedAt: DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }

  /// Marca como subido solo si no cambió mientras subía: un valor corregido o un
  /// cobro generado entretanto queda pendiente.
  Future<void> markSynced(AutomaticPayment pushed) async {
    final db = await _db;
    await db.update(
      tableAutomaticPayments,
      {columnSyncStatus: 'synced'},
      where: 'id = ? AND $columnUpdatedAt IS ?',
      whereArgs: [pushed.id, pushed.updatedAt],
    );
  }

  Future<void> deleteLocal(String id) async {
    final db = await _db;
    await db.delete(tableAutomaticPayments, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> upsertFromRemote(AutomaticPayment p) async {
    final db = await _db;
    final existing = await db.query(tableAutomaticPayments, where: 'id = ?', whereArgs: [p.id]);
    if (existing.isNotEmpty && (existing.first[columnSyncStatus] as String?) != 'synced') {
      return;
    }
    final now = DateTime.now().toIso8601String();
    await db.insert(
      tableAutomaticPayments,
      {
        'id': p.id,
        'user_id': p.userId,
        'payment_type': p.paymentType,
        'payment_ref': p.paymentRef,
        'amount': p.amount,
        'description': p.description,
        'next_run_date': p.nextRunDate.toIso8601String(),
        'payment_day_of_month': p.paymentDayOfMonth,
        'frequency': p.frequency,
        'status': p.status,
        columnSyncStatus: 'synced',
        columnUpdatedAt: p.updatedAt ?? now,
        'created_at': p.createdAt ?? now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Pausa (status='paused') todos los pagos automáticos activos ligados a la tarjeta [cardId].
  /// Idempotente: solo afecta filas con status='active'; no reactiva pausados existentes.
  Future<void> pauseAllForCard(String cardId) async {
    final db = await _db;
    await db.update(
      tableAutomaticPayments,
      {
        'status': 'paused',
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: DateTime.now().toIso8601String(),
      },
      where: 'payment_type = ? AND payment_ref = ? AND status = ?',
      whereArgs: ['credit_card', cardId, 'active'],
    );
  }

  static AutomaticPayment fromRow(Map<String, dynamic> r) {
    return AutomaticPayment.fromMap({
      ...r,
      'sync_status': r[columnSyncStatus],
      'updated_at': r[columnUpdatedAt],
    });
  }
}
