import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/repositories/debt_payment_repository.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../helpers/db_helper.dart';

Future<void> _insertDebt(dynamic db, {
  String id = 'debt-1',
  double totalAmount = 1000,
  String status = 'active',
}) async {
  final now = DateTime.now().toIso8601String();
  await db.insert(tableDebts, {
    'id': id,
    'user_id': 'user-1',
    'name': 'Test',
    'total_amount': totalAmount,
    'number_of_installments': 12,
    'due_date': '2026-12-31',
    'status': status,
    columnSyncStatus: 'synced',
    columnUpdatedAt: now,
    'created_at': now,
  });
}

Future<void> _insertPayment(dynamic db, String debtId, String paymentId, double amount) async {
  final now = DateTime.now().toIso8601String();
  await db.insert(tableDebtPayments, {
    'id': paymentId,
    'debt_id': debtId,
    'amount': amount,
    'date': '2026-05-01',
    columnSyncStatus: 'synced',
    columnUpdatedAt: now,
    'created_at': now,
  });
}

Future<void> _guardedInsertPayment(dynamic db, String debtId, String paymentId, double amount) {
  return DebtPaymentRepository(null, dbOverride: db).insert(
    DebtPayment(id: paymentId, debtId: debtId, amount: amount, date: DateTime(2026, 5, 1)),
  );
}

void main() {
  sqfliteFfiInit();

  late dynamic db;

  setUp(() async {
    db = await openTestDatabase();
  });

  tearDown(() async {
    await db.close();
  });

  group('DebtPaymentRepository.insert guard', () {
    test('throws StateError when target debt status is paid', () async {
      await _insertDebt(db, status: 'paid');
      expect(
        () => _guardedInsertPayment(db, 'debt-1', 'pay-1', 100),
        throwsA(isA<StateError>()),
      );
    });

    test('succeeds when target debt status is hidden', () async {
      await _insertDebt(db, status: 'hidden');
      await _guardedInsertPayment(db, 'debt-1', 'pay-1', 100);

      final rows = await db.query(tableDebtPayments) as List;
      expect(rows.single['amount'], 100.0);
      expect(rows.single[columnSyncStatus], 'pending_insert');
      final debt = (await db.query(tableDebts) as List).single;
      expect(debt['status'], 'hidden');
    });

    test('succeeds when target debt status is active', () async {
      await _insertDebt(db, status: 'active');
      await expectLater(
        _guardedInsertPayment(db, 'debt-1', 'pay-1', 100),
        completes,
      );
    });
  });

  group('delete payment — allowed regardless of debt status', () {
    test('delete succeeds even when target debt status is paid', () async {
      await _insertDebt(db, status: 'paid');
      await _insertPayment(db, 'debt-1', 'pay-1', 100);
      await db.delete(tableDebtPayments, where: 'id = ?', whereArgs: ['pay-1']);
      final rows = await db.query(tableDebtPayments, where: 'id = ?', whereArgs: ['pay-1']);
      expect(rows, isEmpty);
    });

    test('delete succeeds even when target debt status is hidden', () async {
      await _insertDebt(db, status: 'hidden');
      await _insertPayment(db, 'debt-1', 'pay-1', 100);
      await db.delete(tableDebtPayments, where: 'id = ?', whereArgs: ['pay-1']);
      final rows = await db.query(tableDebtPayments, where: 'id = ?', whereArgs: ['pay-1']);
      expect(rows, isEmpty);
    });
  });

  group('cuenta de origen y edición', () {
    DebtPaymentRepository repo() => DebtPaymentRepository(null, dbOverride: db);
    DebtPayment payment({String id = 'new', double amount = 100, String? paymentMethodId = 'pm-1'}) => DebtPayment(
          id: id,
          debtId: 'debt-1',
          amount: amount,
          date: DateTime(2026, 5, 1),
          paymentMethodId: paymentMethodId,
        );
    Future<DebtPayment> read(String id) async => (await repo().getByDebtId('debt-1')).singleWhere((p) => p.id == id);

    test('insert guarda la cuenta de origen', () async {
      await _insertDebt(db);
      await repo().insert(payment());
      expect((await read('new')).paymentMethodId, 'pm-1');
    });

    test('update funciona en una deuda pagada y deja el pago por subir', () async {
      await _insertDebt(db, status: 'paid');
      await _insertPayment(db, 'debt-1', 'pay-1', 100);
      await repo().update(payment(id: 'pay-1', amount: 250));

      final p = await read('pay-1');
      expect(p.amount, 250);
      expect(p.paymentMethodId, 'pm-1');
      expect(p.syncStatus, 'pending_update');
      expect((await repo().getPendingForPush()).map((p) => p.id), ['pay-1']);
    });

    test('editar un pago nunca subido lo deja pending_insert', () async {
      await _insertDebt(db);
      await repo().insert(payment());
      await repo().update(payment(amount: 5, paymentMethodId: null));

      final p = await read('new');
      expect(p.syncStatus, 'pending_insert');
      expect(p.amount, 5);
      expect(p.paymentMethodId, isNull);
    });

    test('el pull guarda la cuenta sin pisar cambios pendientes', () async {
      await _insertDebt(db);
      await _insertPayment(db, 'debt-1', 'pay-1', 100);
      await repo().upsertFromRemote(payment(id: 'pay-1'));
      expect((await read('pay-1')).paymentMethodId, 'pm-1');

      await repo().update(payment(id: 'pay-1', amount: 7));
      await repo().upsertFromRemote(payment(id: 'pay-1', amount: 999, paymentMethodId: null));
      expect((await read('pay-1')).amount, 7);
    });

    test('getAllForUser incluye deudas borradas y excluye pagos borrados y de otros usuarios', () async {
      await _insertDebt(db);
      await _insertPayment(db, 'debt-1', 'pay-1', 100);
      await _insertPayment(db, 'debt-1', 'pay-2', 200);
      await repo().delete('pay-1');
      await DebtRepository(null, dbOverride: db).delete('debt-1');

      expect((await repo().getAllForUser('user-1')).map((p) => p.id), ['pay-2']);
      expect(await repo().getAllForUser('user-2'), isEmpty);
    });
  });
}
