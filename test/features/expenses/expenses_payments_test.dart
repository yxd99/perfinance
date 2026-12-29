import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/providers/hide_values_provider.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/payment_method.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/expenses_screen.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'current_month_sample.dart';
import '../payments/payment_flow_support.dart';

class _ShownValues extends HideValuesNotifier {
  @override
  Future<bool> build() async => false;
}

Widget _app({Payments? payments, List<Expense>? expenses, bool noExpenses = false, bool Function()? failPayments, double textScale = 1}) {
  return ProviderScope(
    overrides: [
      hideValuesProvider.overrideWith(_ShownValues.new),
      expensesListProvider.overrideWith((ref) async => noExpenses ? [] : expenses ?? monthExpenses()),
      paymentsProvider.overrideWith((ref) async {
        if (failPayments?.call() ?? false) throw StateError('db');
        return payments ?? monthPayments();
      }),
      expensePaymentDisplayProvider.overrideWith((ref) async => monthDisplay),
      creditCardsListProvider.overrideWith(
        (ref) async => [CreditCard(id: 'visa', userId: 'u', alias: 'Visa', cutOffDay: 30, managementFee: 0)],
      ),
      paymentMethodsListProvider.overrideWith((ref) async => [
            PaymentMethod(id: 'debit', userId: 'u', name: 'Débito', type: 'debito'),
            PaymentMethod(id: 'cash', userId: 'u', name: 'Efectivo', type: 'efectivo'),
          ]),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const Scaffold(body: ExpensesScreen()),
    ),
  );
}

Future<void> _pump(WidgetTester tester, Widget app) async {
  useTallPhone(tester, size: const Size(390, 2400));
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
}

Future<void> _filterBy(WidgetTester tester, Set<String> ids) async {
  ProviderScope.containerOf(tester.element(find.byType(ExpensesScreen)))
      .read(selectedExpensePaymentIdsFilterProvider.notifier)
      .state = ids;
  await tester.pumpAndSettle();
}

/// Las dos cifras del encabezado.
void _expectTotals(String spent, String paid) {
  expect(find.bySemanticsLabel('Gastado $spent. Pagado $paid.'), findsOneWidget);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('lista los pagos junto a los egresos con Gastado y Pagado', (tester) async {
    await _pump(tester, _app());
    _expectTotals(r'$1.710.000', r'$1.630.000');
    expect(find.text('Pago Visa'), findsNWidgets(2));
    expect(find.text('Pago Préstamo moto'), findsOneWidget);
    expect(find.text('Pago Curso de inglés'), findsOneWidget);
    expect(find.text('Sin cuenta'), findsOneWidget);
    expect(find.text('Solo en Gastado'), findsNWidgets(2));
    expect(find.text('Solo en Pagado'), findsNWidgets(2));
  });

  for (final (name, ids, spent, paid, label) in [
    ('cuenta', {'debit'}, r'$875.000', r'$1.225.000', 'Débito'),
    ('tarjeta', {'visa'}, r'$430.000', r'$350.000', 'Visa'),
    ('«Sin cuenta»', {'sin_cuenta'}, r'$220.000', r'$220.000', 'Sin cuenta'),
  ]) {
    testWidgets('filtrar por $name da sus dos cifras', (tester) async {
      await _pump(tester, _app());
      await _filterBy(tester, ids);
      _expectTotals(spent, paid);
      expect(find.widgetWithText(ActionChip, label), findsOneWidget);
    });
  }

  testWidgets('la hoja de filtro explica la regla y ofrece «Sin cuenta»', (tester) async {
    await _pump(tester, _app());
    await tester.tap(find.text('Tarjetas y cuentas'));
    await tester.pumpAndSettle();
    expect(
      find.text('Sin selección ves todo. Una cuenta muestra lo que salió de ella. '
          'Una tarjeta muestra sus compras y los pagos que le hiciste.'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Sin cuenta'));
    await tester.tap(find.text('Listo'));
    await tester.pumpAndSettle();
    _expectTotals(r'$220.000', r'$220.000');
    expect(find.text('Arriendo'), findsNothing);
  });

  testWidgets('explica por qué las dos cifras son distintas', (tester) async {
    await _pump(tester, _app());
    await tester.tap(find.byTooltip('Por qué Gastado y Pagado son distintos'));
    await tester.pumpAndSettle();
    expect(find.text('Por qué son distintas'), findsOneWidget);
    expect(find.text(r'$430.000'), findsWidgets);
    expect(find.text('Esas compras ya contaron en gastado'), findsOneWidget);
    expect(find.textContaining('No son dos gastos.'), findsOneWidget);
    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();
    expect(find.text('Por qué son distintas'), findsNothing);
  });

  testWidgets('con solo pagos no dice que falten egresos', (tester) async {
    await _pump(tester, _app(noExpenses: true));
    _expectTotals(r'$370.000', r'$720.000');
    expect(find.text('No hay egresos registrados'), findsNothing);
    expect(find.text('Pago Préstamo moto'), findsOneWidget);
  });

  testWidgets('el filtro de fecha también aplica a los pagos', (tester) async {
    await _pump(
      tester,
      _app(noExpenses: true, payments: paymentsDatedLastMonth()),
    );
    expect(find.textContaining('Pago '), findsNothing);
    expect(find.text('Este mes no registraste egresos'), findsOneWidget);
  });

  testWidgets('una cuenta o tarjeta que ya no existe se nombra como eliminada', (tester) async {
    await _pump(tester, _app(payments: paymentsFromDeletedAccount(), expenses: expensesOnLostCard()));
    expect(find.text('Cuenta eliminada'), findsWidgets);
    expect(find.text('Tarjeta eliminada'), findsWidgets);
    expect(find.text('Medio'), findsNothing);
  });

  testWidgets('si fallan los pagos no lista a medias y deja reintentar', (tester) async {
    var fail = true;
    await _pump(tester, _app(failPayments: () => fail));
    expect(find.text('Arriendo'), findsNothing);
    fail = false;
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('Arriendo'), findsOneWidget);
  });

  testWidgets('con texto grande no se desborda', (tester) async {
    tester.view.physicalSize = const Size(320, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(textScale: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('tocar un pago abre su hoja de edición', (tester) async {
    final db = await openWidgetTestDatabase();
    await seedCard(db);
    await seedAccounts(db);
    await seedCardPayment(db, 'p1', 100000, account: 'debito');
    useTallPhone(tester);
    await tester.pumpWidget(paymentsApp(db, const Scaffold(body: ExpensesScreen())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pago Visa'));
    await tester.pumpAndSettle();
    expect(find.text('Editar pago'), findsOneWidget);
    expect(find.text('Pago a Visa'), findsOneWidget);
  });

  testWidgets('deslizar un egreso lo elimina y deja el pago', (tester) async {
    final db = await openWidgetTestDatabase();
    await seedCard(db);
    await seedAccounts(db);
    await seedCardPurchase(db, 80000);
    await seedCardPayment(db, 'p1', 100000, account: 'debito');
    useTallPhone(tester);
    await tester.pumpWidget(paymentsApp(db, const Scaffold(body: ExpensesScreen())));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Dismissible), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
    await tester.pumpAndSettle();
    expect(find.byType(Dismissible), findsNothing);
    expect(find.text('Pago Visa'), findsOneWidget);
    _expectTotals(r'$0', r'$100.000');
    expect(await cardPayments(db), hasLength(1));
    expect((await db.query(tableExpenses)).where((r) => r['sync_status'] != 'pending_delete'), isEmpty);
  });
}
