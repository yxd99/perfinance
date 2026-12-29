import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/services/pending_changes.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _insertCard(dynamic db, String id, String syncStatus) async {
  await db.insert(tableCreditCards, {
    'id': id,
    'user_id': 'user-1',
    'alias': 'Visa',
    'cut_off_day': 10,
    'management_fee': 0,
    'is_active': 1,
    columnSyncStatus: syncStatus,
  });
}

Future<void> _insertDebt(dynamic db, String id, String syncStatus) async {
  await db.insert(tableDebts, {
    'id': id,
    'user_id': 'user-1',
    'name': 'Préstamo',
    'total_amount': 1000,
    'number_of_installments': 1,
    'due_date': '2026-12-31',
    'status': 'active',
    columnSyncStatus: syncStatus,
  });
}

void main() {
  late Database db;
  late Directory dir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  // Schema real de la app (no la copia de db_helper) para detectar drift.
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('perfinance_test');
    db = await openAppDatabase(dir.path);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test('es 0 cuando todo está sincronizado', () async {
    await _insertCard(db, 'card-1', 'synced');
    await _insertDebt(db, 'debt-1', 'synced');

    expect(await countPendingChanges(db), 0);
  });

  test('suma los pendientes de todas las tablas y todos los estados', () async {
    await _insertCard(db, 'card-1', 'synced');
    await _insertCard(db, 'card-2', 'pending_update');
    await _insertDebt(db, 'debt-1', 'pending_insert');
    await _insertDebt(db, 'debt-2', 'pending_delete');

    expect(await countPendingChanges(db), 3);
  });

  group('isReceivableSynced', () {
    Future<void> insertReceivable(String id, String syncStatus) => db.insert(tableReceivables, {
          'id': id,
          'user_id': 'user-1',
          'debtor_name': 'Ana',
          'total_amount': 1000,
          columnSyncStatus: syncStatus,
        });
    Future<void> insertPayment(String id, String receivableId, String syncStatus) =>
        db.insert(tableReceivablePayments, {
          'id': id,
          'receivable_id': receivableId,
          'amount': 100,
          'date': '2026-12-19',
          columnSyncStatus: syncStatus,
        });

    test('es true con la deuda y sus cobros subidos, aunque falten otros datos', () async {
      await insertReceivable('r1', 'synced');
      await insertPayment('p1', 'r1', 'synced');
      await insertReceivable('r2', 'pending_insert');
      await insertPayment('p2', 'r2', 'pending_insert');
      await _insertCard(db, 'card-1', 'pending_update');

      expect(await isReceivableSynced(db, 'r1'), isTrue);
    });

    test('es false si la deuda no subió', () async {
      await insertReceivable('r1', 'pending_update');
      expect(await isReceivableSynced(db, 'r1'), isFalse);
    });

    for (final status in ['pending_insert', 'pending_update', 'pending_delete']) {
      test('es false con un cobro en $status', () async {
        await insertReceivable('r1', 'synced');
        await insertPayment('p1', 'r1', 'synced');
        await insertPayment('p2', 'r1', status);
        expect(await isReceivableSynced(db, 'r1'), isFalse);
      });
    }
  });

  test('pendingIdsAmong devuelve solo los ids pedidos que siguen sin subir', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        singleInstance: false,
        onCreate: createAppSchema,
      ),
    );
    addTearDown(db.close);
    await _insertCard(db, 'subida', 'synced');
    await _insertCard(db, 'editada', 'pending_update');
    await _insertCard(db, 'borrada', 'pending_delete');
    await _insertCard(db, 'otra', 'pending_insert');

    expect(
      await pendingIdsAmong(db, tableCreditCards, ['subida', 'editada', 'borrada', 'no-existe']),
      {'editada', 'borrada'},
    );
    expect(await pendingIdsAmong(db, tableCreditCards, []), isEmpty);
  });
}
