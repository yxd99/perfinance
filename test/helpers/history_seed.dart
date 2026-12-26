import 'package:perfinance/data/database/app_database.dart';

/// Una tarjeta, una deuda y un deudor, cada uno con dos pagos, más un egreso
/// hecho con la tarjeta. Solo usa columnas que ya existían en la v16.
Future<void> seedHistory(dynamic db, {String syncStatus = 'synced'}) async {
  const date = '2026-10-05T00:00:00.000';
  Map<String, Object?> meta(String status) => {
        columnSyncStatus: status,
        columnUpdatedAt: date,
        'created_at': date,
      };
  await db.insert(tableCreditCards, {
    'id': 'card',
    'user_id': 'u',
    'alias': 'Visa',
    'cut_off_day': 15,
    ...meta(syncStatus),
  });
  await db.insert(tableDebts, {
    'id': 'debt',
    'user_id': 'u',
    'name': 'Moto',
    'total_amount': 1000.0,
    'number_of_installments': 10,
    'due_date': date,
    ...meta(syncStatus),
  });
  await db.insert(tableReceivables, {
    'id': 'recv',
    'user_id': 'u',
    'debtor_name': 'Ana',
    'total_amount': 1000.0,
    ...meta(syncStatus),
  });
  for (final n in [1, 2]) {
    await db.insert(tableCardPayments, {
      'id': 'cp$n',
      'card_id': 'card',
      'amount': 100.0 * n,
      'date': date,
      ...meta(syncStatus),
    });
    await db.insert(tableDebtPayments, {
      'id': 'dp$n',
      'debt_id': 'debt',
      'amount': 100.0 * n,
      'date': date,
      ...meta(syncStatus),
    });
    await db.insert(tableReceivablePayments, {
      'id': 'rp$n',
      'receivable_id': 'recv',
      'amount': 100.0 * n,
      'date': date,
      ...meta(syncStatus),
    });
  }
  await db.insert(tableExpenses, {
    'id': 'exp',
    'user_id': 'u',
    'amount': 50.0,
    'date': date,
    'payment_type': 'credit_card',
    'payment_ref': 'card',
    ...meta(syncStatus),
  });
}

Future<List<String>> idsIn(dynamic db, String table) async =>
    [for (final r in await db.query(table, orderBy: 'id') as List) r['id'] as String];

Future<Map<String, Object?>> rowById(dynamic db, String table, String id) async =>
    ((await db.query(table, where: 'id = ?', whereArgs: [id]) as List).single as Map).cast<String, Object?>();
