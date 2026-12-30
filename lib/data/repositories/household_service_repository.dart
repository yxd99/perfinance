import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

final householdServiceRepositoryProvider = Provider<HouseholdServiceRepository>((ref) {
  return HouseholdServiceRepository(ref);
});

/// Servicios que la app deja creados la primera vez, en el orden de la lista.
const basicHouseholdServices = [
  (kind: 'energia', name: 'Energía'),
  (kind: 'agua', name: 'Agua'),
  (kind: 'gas', name: 'Gas natural'),
  (kind: 'internet', name: 'Internet'),
];

/// Id calculado: el mismo básico es la misma fila en todos los teléfonos.
String basicServiceId(String userId, String kind) =>
    const Uuid().v5(Uuid.NAMESPACE_OID, '$userId:$kind');

/// Fecha como la guardan las columnas de solo día.
String dateKey(DateTime d) => d.toIso8601String().substring(0, 10);

/// Un servicio y una fecha límite dan siempre el mismo egreso, se pague a mano
/// o lo cobre el pago automático vinculado, y en cualquier teléfono.
String serviceExpenseId(String serviceId, DateTime dueDate) =>
    const Uuid().v5(Uuid.NAMESPACE_OID, '$serviceId:${dateKey(dueDate)}');

class HouseholdServiceRepository {
  HouseholdServiceRepository(this._ref, {dynamic dbOverride}) : _dbOverride = dbOverride;
  final Ref? _ref;
  final dynamic _dbOverride;

  Future<Database> get _db async {
    if (_dbOverride != null) return _dbOverride as Database;
    return _ref!.read(databaseProvider.future);
  }

  /// Servicios vigentes. Los eliminados se piden con [includeDeleted], para
  /// nombrar los pagos que quedaron en Egresos.
  Future<List<HouseholdService>> getAll(String userId, {bool includeDeleted = false}) async {
    final db = await _db;
    final rows = await db.query(
      tableHouseholdServices,
      where: includeDeleted ? 'user_id = ?' : 'user_id = ? AND deleted_at IS NULL',
      whereArgs: [userId],
      orderBy: 'created_at, rowid',
    );
    return rows.map(HouseholdService.fromJson).toList();
  }

  Future<HouseholdService?> getById(String id) async {
    final db = await _db;
    final rows = await db.query(tableHouseholdServices, where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : HouseholdService.fromJson(rows.first);
  }

  /// El servicio vigente que ya usa ese pago automático, si hay.
  Future<HouseholdService?> getByAutomaticPayment(String automaticPaymentId) async {
    final db = await _db;
    final rows = await db.query(
      tableHouseholdServices,
      where: 'automatic_payment_id = ? AND deleted_at IS NULL',
      whereArgs: [automaticPaymentId],
      orderBy: 'created_at, id',
      limit: 1,
    );
    return rows.isEmpty ? null : HouseholdService.fromJson(rows.first);
  }

  Future<List<HouseholdService>> getPendingForPush(String userId) async {
    final db = await _db;
    final rows = await db.query(
      tableHouseholdServices,
      where: 'user_id = ? AND $columnSyncStatus != ?',
      whereArgs: [userId, 'synced'],
    );
    return rows.map(HouseholdService.fromJson).toList();
  }

  Future<void> insert(HouseholdService s) async {
    final db = await _db;
    await db.insert(tableHouseholdServices, _newRow(s));
  }

  /// Guarda lo que la persona edita. No toca `deleted_at` ni la marca de
  /// restauración: solo los cambian [delete] y [restoreBasics].
  Future<void> update(HouseholdService s) async => updateWith(await _db, s);

  /// Igual que [update], dentro de la transacción de otro repositorio.
  static Future<void> updateWith(DatabaseExecutor db, HouseholdService s) async {
    final row = _toRow(s)
      ..remove('id')
      ..remove('user_id')
      ..remove('deleted_at');
    await db.update(
      tableHouseholdServices,
      {...row, columnSyncStatus: 'pending_update', columnUpdatedAt: _now()},
      where: 'id = ?',
      whereArgs: [s.id],
    );
  }

  /// Borrado blando: los pagos se quedan en Egresos. El servidor no permite
  /// borrar la fila, así que nunca pasa por `pending_delete`.
  Future<void> delete(String id) async => deleteWith(await _db, id);

  /// Igual que [delete], dentro de la transacción de otro repositorio.
  static Future<void> deleteWith(DatabaseExecutor db, String id) async {
    final now = _now();
    await db.update(
      tableHouseholdServices,
      {
        'deleted_at': now,
        'restore_pending': 0,
        'automatic_payment_id': null,
        columnSyncStatus: 'pending_update',
        columnUpdatedAt: now,
      },
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [id],
    );
  }

  /// Crea los básicos que nunca han existido en este teléfono. Uno eliminado
  /// sigue siendo una fila, así que no vuelve solo. Devuelve si agregó alguno.
  Future<bool> ensureBasics(String userId) async {
    final db = await _db;
    return db.transaction((txn) async {
      var added = false;
      for (final basic in basicHouseholdServices) {
        final service = _basic(userId, basic);
        final existing = await txn.query(
          tableHouseholdServices,
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [service.id],
        );
        if (existing.isNotEmpty) continue;
        await txn.insert(tableHouseholdServices, _newRow(service));
        added = true;
      }
      return added;
    });
  }

  /// "Volver a poner los básicos": restaura solo los eliminados, como la primera
  /// vez y sin fecha. La marca sobrevive al cierre de la app y le dice al push
  /// que debe vaciar `deleted_at` en la nube.
  Future<void> restoreBasics(String userId) async {
    await ensureBasics(userId);
    final db = await _db;
    await db.transaction((txn) async {
      for (final basic in basicHouseholdServices) {
        final service = _basic(userId, basic);
        await txn.update(
          tableHouseholdServices,
          {
            ..._toRow(service)
              ..remove('id')
              ..remove('user_id'),
            'restore_pending': 1,
            columnSyncStatus: 'pending_update',
            columnUpdatedAt: _now(),
          },
          where: 'id = ? AND deleted_at IS NOT NULL',
          whereArgs: [service.id],
        );
      }
    });
  }

  /// La nube aceptó [pushed]. Si la fila cambió durante la subida sigue
  /// pendiente, con su marca, hasta que suba la versión nueva.
  Future<void> markSynced(HouseholdService pushed) async {
    final db = await _db;
    await db.update(
      tableHouseholdServices,
      {columnSyncStatus: 'synced', 'restore_pending': 0},
      where: 'id = ? AND $columnUpdatedAt IS ?',
      whereArgs: [pushed.id, pushed.updatedAt],
    );
  }

  Future<void> upsertFromRemote(HouseholdService s) async {
    final db = await _db;
    final existing = await db.query(tableHouseholdServices, where: 'id = ?', whereArgs: [s.id]);
    if (existing.isNotEmpty &&
        (existing.first[columnSyncStatus] != 'synced' || existing.first['restore_pending'] == 1)) {
      return;
    }
    final now = _now();
    await upsertRowById(db, tableHouseholdServices, {
      ..._toRow(s),
      'restore_pending': 0,
      columnSyncStatus: 'synced',
      columnUpdatedAt: s.updatedAt ?? now,
      'created_at': s.createdAt ?? now,
    });
  }

  static String _now() => DateTime.now().toUtc().toIso8601String();

  static HouseholdService _basic(String userId, ({String kind, String name}) basic) =>
      HouseholdService(
        id: basicServiceId(userId, basic.kind),
        userId: userId,
        name: basic.name,
        kind: basic.kind,
      );

  static Map<String, Object?> _newRow(HouseholdService s) {
    final now = _now();
    return {
      ..._toRow(s),
      columnSyncStatus: 'pending_insert',
      columnUpdatedAt: now,
      'created_at': now,
    };
  }

  static Map<String, Object?> _toRow(HouseholdService s) => {
        ...s.toJson(),
        'reminders_enabled': s.remindersEnabled ? 1 : 0,
        'validation_enabled': s.validationEnabled ? 1 : 0,
      }
        ..remove(columnSyncStatus)
        ..remove(columnUpdatedAt)
        ..remove('created_at');
}
