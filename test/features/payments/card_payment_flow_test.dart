import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/repositories/card_payment_repository.dart';
import 'package:perfinance/features/credit_cards/credit_card_detail_screen.dart';
import 'package:perfinance/features/expenses/movement.dart';
import 'package:perfinance/features/payments/last_payment_account.dart';
import 'package:perfinance/features/payments/payment_sheet.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'payment_flow_support.dart';

/// Falla la primera vez y puede quedarse esperando, para probar el doble toque.
class _ControlledCardPayments extends CardPaymentRepository {
  _ControlledCardPayments(Database db, {this.failures = 0, this.gate}) : super(null, dbOverride: db);

  int failures;
  final Completer<void>? gate;
  var inserts = 0;

  @override
  Future<void> insert(CardPayment p) async {
    inserts++;
    if (gate != null) await gate!.future;
    if (failures > 0) {
      failures--;
      throw StateError('disco lleno');
    }
    await super.insert(p);
  }
}

Widget _detail() => const CreditCardDetailScreen(cardId: 'visa');

Future<Database> _cardDb({bool accounts = true}) async {
  final db = await openWidgetTestDatabase();
  await seedCard(db);
  if (accounts) await seedAccounts(db);
  await seedCardPurchase(db, 280000);
  return db;
}

Future<void> _openRegister(WidgetTester tester) async {
  await tester.tap(find.text('Registrar pago'));
  await tester.pumpAndSettle();
}

Future<void> _enterAmount(WidgetTester tester, String digits) async {
  await tester.enterText(find.byKey(paymentAmountKey), digits);
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(FilledButton, label));
  await tester.pumpAndSettle();
}

Finder _inAccountField(String text) =>
    find.descendant(of: find.byKey(paymentAccountFieldKey), matching: find.text(text));

Future<void> _openRowAction(WidgetTester tester, String amount, String action) async {
  await tester.tap(find.byTooltip('Acciones del pago de $amount'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('registra un pago con la cuenta usada la última vez', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    await LastPaymentAccountStore().write('debito');
    final sync = FakeSyncService();
    await tester.pumpWidget(paymentsApp(db, _detail(), sync: sync));
    await tester.pumpAndSettle();

    await _openRegister(tester);
    expect(find.text('Pagar Visa'), findsOneWidget);
    expect(find.text('Debes \$280.000.'), findsOneWidget);
    expect(_inAccountField('Débito'), findsOneWidget);
    expect(_inAccountField('Cuenta de ahorro'), findsOneWidget);
    expect(_inAccountField('Cambiar'), findsOneWidget);
    // La acción va pegada al borde derecho del campo.
    final field = tester.getRect(find.byKey(paymentAccountFieldKey));
    expect(field.right - tester.getRect(_inAccountField('Cambiar')).right, lessThan(40));
    expect(find.text('Suma a Pagado, no a Gastado: las compras con tarjeta ya contaron.'), findsOneWidget);

    await _enterAmount(tester, '100000');
    expect(find.text('Debes \$280.000. Con este pago quedas en \$180.000.'), findsOneWidget);
    await _submit(tester, 'Registrar pago');

    final row = (await cardPayments(db)).single;
    expect(row['amount'], 100000);
    expect(row['payment_method_id'], 'debito');
    expect(row['is_adjustment'], 0);
    expect(row['sync_status'], 'pending_insert');
    expect(sync.pushes, 1);
    expect(find.text('Pago registrado. Visa quedó en \$180.000.'), findsOneWidget);
    expect(find.textContaining('desde Débito'), findsOneWidget);
    expect(find.byKey(paymentAmountKey), findsNothing);
  });

  testWidgets('una cuenta guardada que ya no existe cae a «Sin cuenta»', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    await LastPaymentAccountStore().write('borrada');
    await tester.pumpWidget(paymentsApp(db, _detail()));
    await tester.pumpAndSettle();

    await _openRegister(tester);
    expect(_inAccountField('Sin cuenta'), findsOneWidget);
    expect(_inAccountField('Opcional'), findsOneWidget);
    expect(_inAccountField('Elegir'), findsOneWidget);
  });

  testWidgets('el selector no ofrece tarjetas y permite «Sin cuenta»', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    await LastPaymentAccountStore().write('debito');
    await tester.pumpWidget(paymentsApp(db, _detail()));
    await tester.pumpAndSettle();

    await _openRegister(tester);
    await tester.tap(find.byKey(paymentAccountFieldKey));
    await tester.pumpAndSettle();
    expect(find.text('CUENTAS DE AHORRO'), findsOneWidget);
    expect(find.text('TARJETAS DE CRÉDITO'), findsNothing);
    expect(find.text('Agregar cuenta de ahorro'), findsOneWidget);
    expect(
      find.text('Una tarjeta de crédito no puede pagar otra tarjeta ni una deuda, por eso no aparecen aquí.'),
      findsOneWidget,
    );

    await tester.tap(find.bySemanticsLabel('Sin cuenta'));
    await tester.pumpAndSettle();
    expect(_inAccountField('Sin cuenta'), findsOneWidget);

    await _enterAmount(tester, '50000');
    await _submit(tester, 'Registrar pago');
    expect((await cardPayments(db)).single['payment_method_id'], isNull);
    expect(find.textContaining('· Sin cuenta'), findsOneWidget);
  });

  testWidgets('sin cuentas se puede guardar y la hoja lo explica', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb(accounts: false);
    await tester.pumpWidget(paymentsApp(db, _detail()));
    await tester.pumpAndSettle();

    await _openRegister(tester);
    expect(_inAccountField('Sin cuenta'), findsOneWidget);
    expect(_inAccountField('Agregar cuenta'), findsOneWidget);
    expect(
      find.text(
        'Todavía no tienes cuentas. Puedes guardar sin cuenta. '
        'Suma a Pagado, no a Gastado: las compras con tarjeta ya contaron.',
      ),
      findsOneWidget,
    );
    await _enterAmount(tester, '100000');
    await _submit(tester, 'Registrar pago');
    expect((await cardPayments(db)).single['payment_method_id'], isNull);
  });

  testWidgets('si no se puede guardar conserva los datos, reporta y deja reintentar', (tester) async {
    useTallPhone(tester);
    final reported = <String?>[];
    await Sentry.init((options) {
      options.dsn = 'https://public@localhost/1';
      options.beforeSend = (event, hint) {
        reported.add(event.tags?['operation']);
        return null;
      };
    });
    addTearDown(Sentry.close);
    final db = await _cardDb();
    await LastPaymentAccountStore().write('debito');
    final repo = _ControlledCardPayments(db, failures: 1);
    await tester.pumpWidget(
      paymentsApp(db, _detail(), overrides: [cardPaymentRepositoryProvider.overrideWithValue(repo)]),
    );
    await tester.pumpAndSettle();

    await _openRegister(tester);
    await _enterAmount(tester, '100000');
    await _submit(tester, 'Registrar pago');

    expect(find.text('No pudimos guardar el pago. Tus datos siguen aquí.'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(paymentAmountKey)).controller!.text, '100.000');
    expect(_inAccountField('Débito'), findsOneWidget);
    expect(await cardPayments(db), isEmpty);
    // Sentry prepara el evento con esperas reales, que pump no adelanta.
    for (var i = 0; i < 200 && reported.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(reported, ['credit_cards.register_payment']);

    await _submit(tester, 'Intentar de nuevo');
    expect((await cardPayments(db)).single['amount'], 100000);
  });

  testWidgets('dos toques seguidos guardan un solo pago', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    final gate = Completer<void>();
    final repo = _ControlledCardPayments(db, gate: gate);
    await tester.pumpWidget(
      paymentsApp(db, _detail(), overrides: [cardPaymentRepositoryProvider.overrideWithValue(repo)]),
    );
    await tester.pumpAndSettle();

    await _openRegister(tester);
    await _enterAmount(tester, '100000');
    final button = find.widgetWithText(FilledButton, 'Registrar pago');
    await tester.tap(button);
    await tester.tap(button, warnIfMissed: false);
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    gate.complete();
    await tester.pumpAndSettle();

    expect(repo.inserts, 1);
    expect(await cardPayments(db), hasLength(1));
  });

  testWidgets('el ajuste de «Validar deuda actual» queda marcado y el historial lo dice', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    await tester.pumpWidget(paymentsApp(db, _detail()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Validar deuda actual'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(CurrencyTextField), '260000');
    await tester.pumpAndSettle();
    await _submit(tester, 'Registrar pago');

    final row = (await cardPayments(db)).single;
    expect(row['is_adjustment'], 1);
    expect(row['amount'], 20000);
    expect(find.textContaining('· Ajuste de saldo, no cuenta en el mes'), findsOneWidget);
  });

  testWidgets('editar no borra la cuenta eliminada ni la marca de ajuste', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    await seedCardPayment(db, 'p1', 100000, account: 'cuenta-vieja', adjustment: true);
    await tester.pumpWidget(paymentsApp(db, _detail()));
    await tester.pumpAndSettle();

    await _openRowAction(tester, '\$100.000', 'Editar');
    expect(find.text('Editar pago'), findsOneWidget);
    expect(find.text('Pago a Visa'), findsOneWidget);
    expect(_inAccountField('Cuenta eliminada'), findsOneWidget);

    await _enterAmount(tester, '120000');
    await _submit(tester, 'Guardar cambios');

    final row = (await cardPayments(db)).single;
    expect(row['amount'], 120000);
    expect(row['payment_method_id'], 'cuenta-vieja');
    expect(row['is_adjustment'], 1);
    expect(row['sync_status'], 'pending_update');
  });

  testWidgets('editar un pago sin cuenta permite elegirla', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    final date = DateTime(2026, 11, 2);
    await seedCardPayment(db, 'p1', 150000, date: date);
    await LastPaymentAccountStore().write('debito');
    await tester.pumpWidget(
      paymentsApp(
        db,
        opener((context) => showEditPaymentSheet(context, kind: MovementKind.cardPayment, parentId: 'visa', paymentId: 'p1')),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    expect(_inAccountField('Sin cuenta'), findsOneWidget);
    expect(_inAccountField('Pago anterior, sin cuenta registrada'), findsOneWidget);
    expect(find.text('2 nov 2026'), findsOneWidget);
    await tester.tap(find.byKey(paymentAccountFieldKey));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Efectivo'));
    await tester.pumpAndSettle();
    await _submit(tester, 'Guardar cambios');

    final row = (await cardPayments(db)).single;
    expect(row['payment_method_id'], 'efectivo');
    expect(row['date'], date.toIso8601String());
    // Editar un pago viejo no cambia la cuenta que se propone para el próximo.
    expect(await LastPaymentAccountStore().read(), 'debito');
  });

  testWidgets('se edita fuera del detalle el pago de una tarjeta eliminada', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    await seedCardPayment(db, 'p1', 150000, account: 'debito');
    await db.update(tableCreditCards, {'deleted_at': DateTime.now().toIso8601String()});
    await tester.pumpWidget(
      paymentsApp(
        db,
        opener((context) => showEditPaymentSheet(context, kind: MovementKind.cardPayment, parentId: 'visa', paymentId: 'p1')),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    expect(find.text('Pago a Visa'), findsOneWidget);
    await _enterAmount(tester, '90000');
    await _submit(tester, 'Guardar cambios');
    expect((await cardPayments(db)).single['amount'], 90000);
  });

  testWidgets('eliminar desde la hoja de edición pide confirmar y deja el borrado por subir', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    await seedCardPayment(db, 'p1', 100000, account: 'debito');
    await tester.pumpWidget(paymentsApp(db, _detail()));
    await tester.pumpAndSettle();

    await _openRowAction(tester, '\$100.000', 'Editar');
    await tester.tap(find.text('Eliminar pago'));
    await tester.pumpAndSettle();
    await _submit(tester, 'Eliminar');

    expect((await cardPayments(db)).single['sync_status'], 'pending_delete');
    expect(find.byKey(paymentAmountKey), findsNothing);
    expect(find.text('No hay pagos en este rango.'), findsOneWidget);
  });

  testWidgets('eliminar desde la fila', (tester) async {
    useTallPhone(tester);
    final db = await _cardDb();
    await seedCardPayment(db, 'p1', 100000);
    await tester.pumpWidget(paymentsApp(db, _detail()));
    await tester.pumpAndSettle();

    await _openRowAction(tester, '\$100.000', 'Eliminar');
    await _submit(tester, 'Eliminar');

    expect((await cardPayments(db)).single['sync_status'], 'pending_delete');
    expect(find.text('No hay pagos en este rango.'), findsOneWidget);
  });

  testWidgets('con texto grande en un teléfono pequeño se llega a guardar', (tester) async {
    useTallPhone(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final db = await _cardDb();
    await LastPaymentAccountStore().write('debito');
    await tester.pumpWidget(
      paymentsApp(db, opener((context) => showNewPaymentSheet(context, kind: MovementKind.cardPayment, parentId: 'visa'))),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byKey(paymentDateKey)).height, greaterThanOrEqualTo(44));
    await _enterAmount(tester, '100000');
    final button = find.widgetWithText(FilledButton, 'Registrar pago');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(await cardPayments(db), hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
