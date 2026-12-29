import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../helpers/db_helper.dart';
import '../../helpers/history_seed.dart';

Future<Set<String>> _columns(dynamic db, String table) async {
  final rows = await db.rawQuery('PRAGMA table_info($table)') as List;
  return {for (final r in rows) r['name'] as String};
}

Future<void> _expectNewColumns(dynamic db) async {
  expect(await _columns(db, tableCardPayments), containsAll(['payment_method_id', 'is_adjustment']));
  expect(await _columns(db, tableDebtPayments), contains('payment_method_id'));
  for (final t in [tableCreditCards, tableDebts, tableReceivables]) {
    expect(await _columns(db, t), contains('deleted_at'), reason: t);
  }
}

/// El candado de SQLite: borrar de verdad un padre con pagos aborta.
Future<void> _expectParentsGuarded(dynamic db) async {
  const parents = {
    tableCreditCards: ('card', tableCardPayments),
    tableDebts: ('debt', tableDebtPayments),
    tableReceivables: ('recv', tableReceivablePayments),
  };
  for (final e in parents.entries) {
    await expectLater(
      db.delete(e.key, where: 'id = ?', whereArgs: [e.value.$1]),
      throwsA(isA<DatabaseException>()),
      reason: e.key,
    );
    expect(await idsIn(db, e.value.$2), hasLength(2), reason: e.key);
  }
}

void main() {
  test('instalación nueva: columnas nuevas y padres con pagos protegidos', () async {
    final db = await openTestDatabase();
    addTearDown(() => db.close());
    await _expectNewColumns(db);
    await seedHistory(db);
    await _expectParentsGuarded(db);
  });

  test('un padre sin pagos sí se puede borrar de verdad', () async {
    final db = await openTestDatabase();
    addTearDown(() => db.close());
    await db.insert(tableCreditCards, {'id': 'c', 'user_id': 'u', 'alias': 'a', 'cut_off_day': 1});
    expect(await db.delete(tableCreditCards, where: 'id = ?', whereArgs: ['c']), 1);
  });

  test('upgrade desde v16 conserva las filas y protege los padres', () async {
    final db = await openTestDatabase(fromVersion: 16, seed: seedHistory);
    addTearDown(() => db.close());

    await _expectNewColumns(db);
    expect(await idsIn(db, tableCardPayments), ['cp1', 'cp2']);
    expect(await idsIn(db, tableDebtPayments), ['dp1', 'dp2']);
    expect(await idsIn(db, tableReceivablePayments), ['rp1', 'rp2']);
    expect(await idsIn(db, tableExpenses), ['exp']);
    final cardPayment = await rowById(db, tableCardPayments, 'cp2');
    expect(cardPayment['amount'], 200.0);
    expect(cardPayment['payment_method_id'], isNull);
    expect(cardPayment['is_adjustment'], 0);
    expect(cardPayment[columnSyncStatus], 'synced');
    final card = await rowById(db, tableCreditCards, 'card');
    expect(card['deleted_at'], isNull);
    expect(card['is_active'], 1);
    expect(card[columnSyncStatus], 'synced');
    await _expectParentsGuarded(db);
  });

  test('upgrade desde v16 vuelve a bajar solo las cinco tablas cambiadas', () async {
    const changed = [tableCreditCards, tableDebts, tableReceivables, tableCardPayments, tableDebtPayments];
    final db = await openTestDatabase(
      fromVersion: 16,
      seed: (db) async {
        for (final t in [...changed, tableExpenses, 'deleted_records']) {
          await db.insert(tableSyncCursors, {'table_name': t, 'cursor': '2026-11-01T00:00:00Z'});
        }
      },
    );
    addTearDown(() => db.close());

    final cursors = {for (final r in await db.query(tableSyncCursors)) r['table_name']};
    // La migración a v18 también suelta el de egresos.
    expect(cursors, {'deleted_records'});
  });

  test('upgrade con padres en pending_delete los marca borrados y conserva sus pagos', () async {
    final db = await openTestDatabase(
      fromVersion: 16,
      seed: (db) async {
        await seedHistory(db);
        for (final t in [tableCreditCards, tableDebts, tableReceivables]) {
          await db.update(t, {columnSyncStatus: 'pending_delete'});
        }
      },
    );
    addTearDown(() => db.close());

    final card = await rowById(db, tableCreditCards, 'card');
    final debt = await rowById(db, tableDebts, 'debt');
    final receivable = await rowById(db, tableReceivables, 'recv');
    for (final row in [card, debt, receivable]) {
      expect(row['deleted_at'], isNotNull);
      expect(row[columnSyncStatus], 'pending_update');
    }
    expect(card['is_active'], 0);
    expect(debt['status'], 'hidden');
    expect(receivable['status'], 'hidden');
    expect(await idsIn(db, tableCardPayments), ['cp1', 'cp2']);
    expect(await idsIn(db, tableDebtPayments), ['dp1', 'dp2']);
    expect(await idsIn(db, tableReceivablePayments), ['rp1', 'rp2']);
  });
}
