import 'package:perfinance/data/database/app_database.dart';
import 'package:sqflite/sqflite.dart';

/// Tablas cuyos cambios locales se suben a Supabase (las espejo son solo de bajada).
const List<String> pushedTables = [
  tableCreditCards,
  tablePaymentMethods,
  tableExpenses,
  tableCardPayments,
  tableMinPaymentConfigs,
  tableDebts,
  tableDebtPayments,
  tableAutomaticPayments,
  tableReceivables,
  tableReceivablePayments,
  tableHouseholdServices,
];

/// Cantidad de filas locales que todavía no llegaron a Supabase.
Future<int> countPendingChanges(DatabaseExecutor db) async {
  var total = 0;
  for (final table in pushedTables) {
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM $table WHERE $columnSyncStatus != ?',
      ['synced'],
    );
    total += (rows.first['n'] as int?) ?? 0;
  }
  return total;
}

/// True si la deuda [receivableId] y todos sus cobros ya subieron a Supabase.
Future<bool> isReceivableSynced(DatabaseExecutor db, String receivableId) async {
  final rows = await db.rawQuery(
    'SELECT (SELECT COUNT(*) FROM $tableReceivables WHERE id = ? AND $columnSyncStatus != ?) + '
    '(SELECT COUNT(*) FROM $tableReceivablePayments WHERE receivable_id = ? AND $columnSyncStatus != ?) AS n',
    [receivableId, 'synced', receivableId, 'synced'],
  );
  return rows.first['n'] == 0;
}

/// De [ids], los que en [table] tienen cambios sin subir.
Future<Set<String>> pendingIdsAmong(Database db, String table, List<String> ids) async {
  if (ids.isEmpty) return const {};
  final rows = await db.query(
    table,
    columns: ['id'],
    where: "$columnSyncStatus != 'synced' AND id IN (${List.filled(ids.length, '?').join(', ')})",
    whereArgs: ids,
  );
  return {for (final r in rows) r['id'] as String};
}
