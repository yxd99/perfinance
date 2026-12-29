import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/repositories/card_payment_repository.dart';
import 'package:perfinance/data/repositories/credit_card_repository.dart';
import 'package:perfinance/data/repositories/debt_payment_repository.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/data/repositories/receivable_repository.dart';
import 'package:perfinance/services/pending_changes.dart';

import '../../helpers/db_helper.dart';
import '../../helpers/history_seed.dart';

/// Borrar una tarjeta, deuda o deudor nunca borra egresos ni pagos.
class _Parent {
  const _Parent({
    required this.table,
    required this.id,
    required this.name,
    required this.children,
    required this.delete,
    required this.deleteLocal,
    required this.visibleIds,
    required this.pendingIds,
    required this.names,
    required this.byId,
  });

  final String table;
  final String id;
  final String name;
  final Map<String, List<String>> children;
  final Future<void> Function(dynamic db) delete;
  final Future<void> Function(dynamic db) deleteLocal;
  final Future<List<String>> Function(dynamic db) visibleIds;
  final Future<List<String>> Function(dynamic db) pendingIds;
  final Future<Map<String, String>> Function(dynamic db) names;
  final Future<Object?> Function(dynamic db) byId;
}

CreditCardRepository _cards(dynamic db) => CreditCardRepository(null, dbOverride: db);
DebtRepository _debts(dynamic db) => DebtRepository(null, dbOverride: db);
ReceivableRepository _receivables(dynamic db) => ReceivableRepository(null, dbOverride: db);

final _parents = [
  _Parent(
    table: tableCreditCards,
    id: 'card',
    name: 'Visa',
    children: const {
      tableCardPayments: ['cp1', 'cp2'],
      tableExpenses: ['exp'],
    },
    delete: (db) => _cards(db).delete('card'),
    deleteLocal: (db) => _cards(db).deleteLocal('card'),
    visibleIds: (db) async => [for (final c in await _cards(db).getAll('u', includeInactive: true)) c.id],
    pendingIds: (db) async => [for (final c in await _cards(db).getPendingForPush('u')) c.id],
    names: (db) => _cards(db).getNames('u'),
    byId: (db) => _cards(db).getById('card'),
  ),
  _Parent(
    table: tableDebts,
    id: 'debt',
    name: 'Moto',
    children: const {
      tableDebtPayments: ['dp1', 'dp2'],
    },
    delete: (db) => _debts(db).delete('debt'),
    deleteLocal: (db) => _debts(db).deleteLocal('debt'),
    visibleIds: (db) async => [for (final d in await _debts(db).getAll('u')) d.id],
    pendingIds: (db) async => [for (final d in await _debts(db).getPendingForPush('u')) d.id],
    names: (db) => _debts(db).getNames('u'),
    byId: (db) => _debts(db).getById('debt'),
  ),
  _Parent(
    table: tableReceivables,
    id: 'recv',
    name: 'Ana',
    children: const {
      tableReceivablePayments: ['rp1', 'rp2'],
    },
    delete: (db) => _receivables(db).delete('recv'),
    deleteLocal: (db) => _receivables(db).deleteLocal('recv'),
    visibleIds: (db) async => [for (final r in await _receivables(db).getAll('u')) r.id],
    pendingIds: (db) async => [for (final r in await _receivables(db).getPendingForPush('u')) r.id],
    names: (db) => _receivables(db).getNames('u'),
    byId: (db) => _receivables(db).getById('recv'),
  ),
];

void main() {
  late dynamic db;

  setUp(() async => db = await openTestDatabase());
  tearDown(() async => db.close());

  Future<void> expectChildrenIntact(_Parent p) async {
    for (final e in p.children.entries) {
      expect(await idsIn(db, e.key), e.value, reason: e.key);
    }
  }

  Future<void> expectSoftDeleted(_Parent p, {required String syncStatus}) async {
    final row = await rowById(db, p.table, p.id);
    expect(row['deleted_at'], isNotNull);
    if (p.table == tableCreditCards) {
      expect(row['is_active'], 0);
    } else {
      expect(row['status'], 'hidden');
    }
    expect(row[columnSyncStatus], syncStatus);
    expect(await p.visibleIds(db), isEmpty);
    expect(await p.byId(db), isNull);
    expect(await p.names(db), {p.id: p.name});
    await expectChildrenIntact(p);
  }

  for (final p in _parents) {
    group(p.table, () {
      test('borrar uno ya sincronizado lo marca y conserva egresos y pagos', () async {
        await seedHistory(db);
        await p.delete(db);
        await expectSoftDeleted(p, syncStatus: 'pending_update');
        expect(await p.pendingIds(db), [p.id]);
        expect(await countPendingChanges(db), 1);
      });

      test('borrar uno nunca subido lo deja pending_insert para que suba antes que sus pagos', () async {
        await seedHistory(db, syncStatus: 'pending_insert');
        await p.delete(db);
        await expectSoftDeleted(p, syncStatus: 'pending_insert');
        expect(await p.pendingIds(db), [p.id]);
      });

      test('una lápida vieja lo marca sin nada que subir', () async {
        await seedHistory(db);
        await p.deleteLocal(db);
        await expectSoftDeleted(p, syncStatus: 'synced');
        expect(await countPendingChanges(db), 0);
      });

      test('una lápida con pagos sin subir vuelve a subir el padre como borrado', () async {
        await seedHistory(db);
        final childTable = p.children.keys.first;
        await db.update(childTable, {columnSyncStatus: 'pending_insert'},
            where: 'id = ?', whereArgs: [p.children[childTable]!.first]);
        await p.deleteLocal(db);
        await expectSoftDeleted(p, syncStatus: 'pending_insert');
      });
    });
  }

  test('borrar un pago o un egreso quita solo ese', () async {
    await seedHistory(db);
    await CardPaymentRepository(null, dbOverride: db).markPendingDelete('cp1');
    await DebtPaymentRepository(null, dbOverride: db).delete('dp1');
    await ExpenseRepository(null, dbOverride: db).delete('exp');

    final cardPayments = await CardPaymentRepository(null, dbOverride: db).getByCardId('card');
    expect(cardPayments.map((p) => p.id), ['cp2']);
    final debtPayments = await DebtPaymentRepository(null, dbOverride: db).getByDebtId('debt');
    expect(debtPayments.map((p) => p.id), ['dp2']);
    expect(await ExpenseRepository(null, dbOverride: db).getAll('u'), isEmpty);
    expect(await idsIn(db, tableReceivablePayments), ['rp1', 'rp2']);
    for (final p in _parents) {
      expect(await p.visibleIds(db), [p.id]);
    }
  });
}
