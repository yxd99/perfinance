import 'package:flutter/material.dart' show DateUtils;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/repositories/debt_payment_repository.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';

import '../../helpers/db_helper.dart';
import '../../helpers/history_seed.dart';

/// La deuda sembrada vale 1000 y tiene 300 pagados.
void main() {
  late dynamic db;
  late DebtRepository repo;
  late DebtPaymentRepository payments;

  setUp(() async {
    db = await openTestDatabase();
    repo = DebtRepository(null, dbOverride: db);
    payments = DebtPaymentRepository(null, dbOverride: db);
    await seedHistory(db);
  });
  tearDown(() async => db.close());

  test('registra lo que falta con fecha de hoy y marca la deuda pagada', () async {
    final payment = await repo.payRemaining('debt', paymentId: 'rest', paymentMethodId: 'pm-1');

    expect(payment!.amount, 700);
    final stored = (await payments.getByDebtId('debt')).singleWhere((p) => p.id == 'rest');
    expect(stored.amount, 700);
    expect(stored.paymentMethodId, 'pm-1');
    expect(stored.syncStatus, 'pending_insert');
    final now = DateTime.now();
    expect(DateUtils.isSameDay(stored.date, now), isTrue);
    final debt = await rowById(db, tableDebts, 'debt');
    expect(debt['status'], 'paid');
    expect(debt[columnSyncStatus], 'pending_update');
  });

  test('si no falta nada solo marca pagada', () async {
    await db.update(tableDebts, {'total_amount': 300.0});
    expect(await repo.payRemaining('debt', paymentId: 'rest'), isNull);
    expect(await payments.getByDebtId('debt'), hasLength(2));
    expect((await rowById(db, tableDebts, 'debt'))['status'], 'paid');
  });

  test('repetirlo en una deuda pagada no duplica el pago', () async {
    await repo.payRemaining('debt', paymentId: 'rest');
    expect(await repo.payRemaining('debt', paymentId: 'rest-2'), isNull);
    expect(await payments.getByDebtId('debt'), hasLength(3));
  });

  test('si no puede marcar la deuda, tampoco guarda el pago', () async {
    await db.execute("CREATE TRIGGER t_fail BEFORE UPDATE ON $tableDebts BEGIN SELECT RAISE(ABORT, 'x'); END");
    await expectLater(repo.payRemaining('debt', paymentId: 'rest'), throwsA(anything));
    expect(await idsIn(db, tableDebtPayments), ['dp1', 'dp2']);
    expect((await rowById(db, tableDebts, 'debt'))['status'], 'active');
  });

  test('falla con una deuda borrada', () async {
    await repo.delete('debt');
    await expectLater(repo.payRemaining('debt', paymentId: 'rest'), throwsStateError);
    expect(await idsIn(db, tableDebtPayments), ['dp1', 'dp2']);
  });

  test('reactivar conserva los pagos', () async {
    await repo.payRemaining('debt', paymentId: 'rest');
    await repo.reactivateDebt('debt');
    expect(await payments.getByDebtId('debt'), hasLength(3));
  });
}
