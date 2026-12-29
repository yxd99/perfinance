import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/models/debt.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/models/mirrored_debt_payment.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';
import 'package:perfinance/data/repositories/mirrored_debt_repository.dart';
import 'package:perfinance/features/debts/debt_detail_screen.dart';
import 'package:perfinance/features/debts/debts_screen.dart';
import 'package:perfinance/features/expenses/movement.dart';
import 'package:perfinance/features/payments/last_payment_account.dart';
import 'package:perfinance/features/payments/payment_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'payment_flow_support.dart';

class _FailingOnceDebts extends DebtRepository {
  _FailingOnceDebts(Database db) : super(null, dbOverride: db);

  var failures = 1;

  @override
  Future<DebtPayment?> payRemaining(String debtId, {required String paymentId, String? paymentMethodId}) {
    if (failures > 0) {
      failures--;
      throw StateError('disco lleno');
    }
    return super.payRemaining(debtId, paymentId: paymentId, paymentMethodId: paymentMethodId);
  }
}

class _FakeMirrored implements MirroredDebtRepository {
  @override
  Future<List<MirroredDebtPayment>> paymentsFor(String mirroredId) async => [
    MirroredDebtPayment(id: 'm1', mirroredDebtId: mirroredId, amount: 100000, date: DateTime(2026, 12, 10)),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Falta por pagar: 900.000 menos lo ya pagado.
Future<Database> _debtDb({double paid = 450000, String status = 'active'}) async {
  final db = await openWidgetTestDatabase();
  await seedDebt(db, status: status);
  await seedAccounts(db);
  if (paid > 0) await seedDebtPayment(db, 'previo', paid);
  return db;
}

Future<Widget> _detail(Database db) async {
  final debt = await DebtRepository(null, dbOverride: db).getById('curso');
  return DebtDetailScreen(debt: debt!);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _installmentsPaid(String count) => find.descendant(
  of: find.ancestor(of: find.text('Cuotas pagadas'), matching: find.byType(Row)).first,
  matching: find.text(count),
);

Finder _button(String label) => find.widgetWithText(FilledButton, label);

String? _amountText(WidgetTester tester) => tester.widget<TextField>(find.byKey(paymentAmountKey)).controller!.text;

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LastPaymentAccountStore().write('debito');
  });

  testWidgets('«Pagar cuota» abre la hoja prellenada y solo guarda al confirmar', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb();
    await tester.pumpWidget(paymentsApp(db, await _detail(db)));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Pagar cuota'));
    expect(_amountText(tester), '150.000');
    expect(find.text('Curso de inglés. Faltan \$450.000, quedarán \$300.000.'), findsOneWidget);
    expect(find.text('Suma a Gastado y a Pagado.'), findsOneWidget);
    expect(await debtPayments(db), hasLength(1));

    await _tap(tester, _button('Registrar pago'));
    final rows = await debtPayments(db);
    expect(rows, hasLength(2));
    final added = rows.singleWhere((r) => r['id'] != 'previo');
    expect(added['amount'], 150000);
    expect(added['payment_method_id'], 'debito');
    expect(await debtStatus(db), 'active');
    expect(find.text('Pago de \$150.000 registrado.'), findsOneWidget);
    expect(find.text('desde Débito'), findsOneWidget);
  });

  testWidgets('las cuotas que no son exactas suman el total de la deuda', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb(paid: 0);
    await db.update(tableDebts, {'total_amount': 100000, 'number_of_installments': 3});
    await tester.pumpWidget(paymentsApp(db, await _detail(db)));
    await tester.pumpAndSettle();

    for (var i = 1; i <= 3; i++) {
      await _tap(tester, find.text('Pagar cuota'));
      expect(_amountText(tester), '33.333');
      await _tap(tester, _button('Registrar pago'));
      final amounts = (await debtPayments(db)).map((r) => r['amount'] as double);
      expect(amounts, hasLength(i));
      expect(amounts.fold<double>(0, (a, b) => a + b), closeTo(100000 * i / 3, 0.001));
      expect(_installmentsPaid('$i'), findsOneWidget);
    }
  });

  testWidgets('las cuotas guardadas con dos decimales cuentan y la última cierra la deuda', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb(paid: 0);
    await db.update(tableDebts, {'total_amount': 100000, 'number_of_installments': 3});
    await seedDebtPayment(db, 'p1', 33333.33);
    await seedDebtPayment(db, 'p2', 33333.33);
    await tester.pumpWidget(paymentsApp(db, await _detail(db)));
    await tester.pumpAndSettle();
    expect(_installmentsPaid('2'), findsOneWidget);

    await _tap(tester, find.text('Pagar cuota'));
    await _tap(tester, _button('Registrar pago'));
    final amounts = (await debtPayments(db)).map((r) => r['amount'] as double);
    expect(amounts.fold<double>(0, (a, b) => a + b), closeTo(100000, 0.001));
  });

  testWidgets('cambiar solo la cuenta de un pago no redondea su monto', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb(paid: 33333.33);
    await tester.pumpWidget(
      paymentsApp(
        db,
        opener(
          (context) => showEditPaymentSheet(context, kind: MovementKind.debtPayment, parentId: 'curso', paymentId: 'previo'),
        ),
      ),
    );
    await _tap(tester, find.text('abrir'));
    await _tap(tester, find.byKey(paymentAccountFieldKey));
    await _tap(tester, find.bySemanticsLabel('Efectivo'));
    await _tap(tester, _button('Guardar cambios'));
    final edited = (await debtPayments(db)).single;
    expect(edited['payment_method_id'], 'efectivo');
    expect(edited['amount'], 33333.33);

    await _tap(tester, find.text('abrir'));
    await tester.enterText(find.byKey(paymentAmountKey), '33334');
    await tester.pumpAndSettle();
    await _tap(tester, _button('Guardar cambios'));
    expect((await debtPayments(db)).single['amount'], 33334);
  });

  testWidgets('«Otro monto» abre la hoja sin monto y con la cuenta', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb();
    await tester.pumpWidget(paymentsApp(db, await _detail(db)));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Otro monto'));
    expect(find.text('Pagar monto personalizado'), findsOneWidget);
    expect(_amountText(tester), '');
    expect(tester.widget<FilledButton>(_button('Registrar pago')).onPressed, isNull);

    await tester.enterText(find.byKey(paymentAmountKey), '70000');
    await tester.pumpAndSettle();
    await _tap(tester, _button('Registrar pago'));
    expect((await debtPayments(db)).map((r) => r['amount']), contains(70000));
  });

  testWidgets('«Pagar» registra lo que falta y marca la deuda pagada', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb(paid: 600000);
    await tester.pumpWidget(paymentsApp(db, await _detail(db)));
    await tester.pumpAndSettle();

    await _tap(tester, _button('Pagar'));
    expect(find.text('¿Pagar lo que falta?'), findsOneWidget);
    expect(find.text('Se registra este pago con fecha de hoy y la deuda queda marcada como pagada.'), findsOneWidget);
    expect(await debtStatus(db), 'active');

    await _tap(tester, _button('Pagar \$300.000'));
    final added = (await debtPayments(db)).singleWhere((r) => r['id'] != 'previo');
    expect(added['amount'], 300000);
    expect(added['payment_method_id'], 'debito');
    expect(await debtStatus(db), 'paid');
    expect(find.text('Pago de \$300.000 registrado.'), findsOneWidget);
    expect(
      find.text('Pagada. Esta deuda está marcada como pagada. Reactívala para registrar nuevos pagos.'),
      findsOneWidget,
    );
  });

  testWidgets('cancelar «¿Pagar lo que falta?» no cambia nada', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb(paid: 600000);
    await tester.pumpWidget(paymentsApp(db, await _detail(db)));
    await tester.pumpAndSettle();

    await _tap(tester, _button('Pagar'));
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Cancelar'));
    expect(await debtStatus(db), 'active');
    expect(await debtPayments(db), hasLength(1));
  });

  testWidgets('si pagar lo que falta falla, no queda pagada y se puede reintentar', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb(paid: 600000);
    await tester.pumpWidget(
      paymentsApp(db, await _detail(db), overrides: [debtRepositoryProvider.overrideWithValue(_FailingOnceDebts(db))]),
    );
    await tester.pumpAndSettle();

    await _tap(tester, _button('Pagar'));
    await _tap(tester, _button('Pagar \$300.000'));
    expect(find.text('No pudimos guardar el pago. Tus datos siguen aquí.'), findsOneWidget);
    expect(await debtStatus(db), 'active');
    expect(await debtPayments(db), hasLength(1));

    await _tap(tester, _button('Intentar de nuevo'));
    expect(await debtStatus(db), 'paid');
    expect(await debtPayments(db), hasLength(2));
  });

  testWidgets('sin saldo, «Pagar» solo marca la deuda como pagada', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb(paid: 900000);
    await tester.pumpWidget(paymentsApp(db, await _detail(db)));
    await tester.pumpAndSettle();

    await _tap(tester, _button('Pagar'));
    expect(find.text('¿Marcar «Curso de inglés» como pagada?'), findsOneWidget);
    await _tap(tester, find.descendant(of: find.byType(AlertDialog), matching: _button('Pagar')));
    expect(await debtStatus(db), 'paid');
    expect(await debtPayments(db), hasLength(1));
  });

  testWidgets('en la lista, «Marcar como pagada» registra el pago que falta', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb(paid: 600000);
    await tester.pumpWidget(
      paymentsApp(
        db,
        const Scaffold(body: DebtsScreen()),
        overrides: [mirroredDebtRepositoryProvider.overrideWithValue(_NoMirrors())],
      ),
    );
    await tester.pumpAndSettle();

    await _tap(tester, find.bySemanticsLabel('Acciones de Curso de inglés'));
    await _tap(tester, find.text('Marcar como pagada'));
    expect(find.text('¿Pagar lo que falta?'), findsOneWidget);
    await _tap(tester, _button('Pagar \$300.000'));

    expect((await debtPayments(db)).map((r) => r['amount']), contains(300000));
    expect(await debtStatus(db), 'paid');
  });

  testWidgets('en una deuda pagada se edita y se elimina un pago sin reactivarla', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb(paid: 0, status: 'paid');
    await seedDebtPayment(db, 'p1', 150000, account: 'debito');
    await seedDebtPayment(db, 'p2', 750000);
    await tester.pumpWidget(paymentsApp(db, await _detail(db)));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('desde Débito'));
    expect(find.text('Editar pago'), findsOneWidget);
    expect(find.text('Pago a Curso de inglés'), findsOneWidget);
    await tester.enterText(find.byKey(paymentAmountKey), '160000');
    await tester.pumpAndSettle();
    await _tap(tester, _button('Guardar cambios'));
    var p1 = (await debtPayments(db)).singleWhere((r) => r['id'] == 'p1');
    expect(p1['amount'], 160000);
    expect(p1['payment_method_id'], 'debito');
    expect(p1['sync_status'], 'pending_update');

    final today = DateTime.now();
    await _tap(tester, find.byTooltip(RegExp('^Eliminar pago del .* ${today.year}\$')).first);
    await _tap(tester, _button('Eliminar'));
    final rows = await debtPayments(db);
    expect(rows.where((r) => r['sync_status'] == 'pending_delete'), hasLength(1));
    expect(await debtStatus(db), 'paid');
  });

  testWidgets('se edita fuera del detalle el pago de una deuda eliminada', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb();
    await db.update(tableDebts, {'deleted_at': DateTime.now().toIso8601String()});
    await tester.pumpWidget(
      paymentsApp(
        db,
        opener(
          (context) => showEditPaymentSheet(context, kind: MovementKind.debtPayment, parentId: 'curso', paymentId: 'previo'),
        ),
      ),
    );
    await _tap(tester, find.text('abrir'));

    expect(find.text('Pago a Curso de inglés'), findsOneWidget);
    await tester.enterText(find.byKey(paymentAmountKey), '400000');
    await tester.pumpAndSettle();
    await _tap(tester, _button('Guardar cambios'));
    expect((await debtPayments(db)).single['amount'], 400000);
  });

  testWidgets('la cuenta de un pago nuevo queda propuesta para el siguiente', (tester) async {
    useTallPhone(tester);
    final db = await _debtDb();
    await tester.pumpWidget(paymentsApp(db, await _detail(db)));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Pagar cuota'));
    await _tap(tester, find.byKey(paymentAccountFieldKey));
    await _tap(tester, find.bySemanticsLabel('Efectivo'));
    await _tap(tester, _button('Registrar pago'));

    expect(await LastPaymentAccountStore().read(), 'efectivo');
  });

  testWidgets('la deuda reflejada dice que sus pagos no cuentan en el mes', (tester) async {
    useTallPhone(tester);
    final db = await openWidgetTestDatabase();
    final mirrored = Debt.mirrored(
      mirroredDebtId: 'm',
      userId: 'u1',
      creditorEmail: 'persona@ejemplo.com',
      name: 'Préstamo compartido',
      totalAmount: 400000,
      dueDate: DateTime(2099, 1, 1),
      status: 'active',
    );
    await tester.pumpWidget(
      paymentsApp(
        db,
        DebtDetailScreen(debt: mirrored),
        overrides: [mirroredDebtRepositoryProvider.overrideWithValue(_FakeMirrored())],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Registrada por persona@ejemplo.com. Solo esa persona registra los pagos.'), findsOneWidget);
    expect(
      find.text(
        'Estos pagos no suman a tu Gastado ni a tu Pagado. Si quieres verlos en tu mes, regístralos como egreso.',
      ),
      findsOneWidget,
    );
    expect(find.text('10 dic 2026'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.trash), findsNothing);
  });
}

class _NoMirrors implements MirroredDebtRepository {
  @override
  Future<List<Debt>> getAllAsDebts(String userId) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
