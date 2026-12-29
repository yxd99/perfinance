import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/expenses/expense_date_filter.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/expenses_screen.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Expense _expense(String id, String? description) => Expense(
      id: id,
      userId: 'u1',
      amount: 12500,
      date: DateTime.now(),
      paymentType: 'payment_method',
      paymentRef: 'm1',
      description: description,
    );

Widget _app(List<Expense> all, List<Expense> filtered) => ProviderScope(
      overrides: [
        expensesListProvider.overrideWith((ref) async => all),
        filteredExpensesListProvider.overrideWith((ref) async => filtered),
        paymentsProvider.overrideWith((ref) async => const Payments()),
        creditCardsListProvider.overrideWith((ref) async => []),
        paymentMethodsListProvider.overrideWith((ref) async => []),
        expensePaymentDisplayProvider.overrideWith(
          (ref) async => const ExpensePaymentDisplay(cardAliases: {}, methodNames: {'m1': 'Nequi'}),
        ),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const Scaffold(body: ExpensesScreen())),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('filtro vacío lo dice y ofrece ver el mes', (tester) async {
    await tester.pumpWidget(_app([_expense('a', 'Taxi')], []));
    await tester.pumpAndSettle();
    ProviderScope.containerOf(tester.element(find.byType(ExpensesScreen)))
        .read(selectedExpenseDateFilterProvider.notifier)
        .state = ExpenseDateFilter.today;
    await tester.pumpAndSettle();
    expect(find.text('Egresos'), findsWidgets);
    expect(find.text('Hoy no registraste egresos'), findsOneWidget);
    expect(find.text('No hay egresos registrados'), findsNothing);
    await tester.tap(find.text('Ver este mes'));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(ExpensesScreen)));
    expect(container.read(selectedExpenseDateFilterProvider).type, ExpenseDateFilterType.currentMonth);
  });

  testWidgets('sin egresos en absoluto dice que no hay registrados', (tester) async {
    await tester.pumpWidget(_app([], []));
    await tester.pumpAndSettle();
    expect(find.text('No hay egresos registrados'), findsOneWidget);
  });

  testWidgets('fila de Wallet muestra el comercio sin prefijo, el marcador y el total', (tester) async {
    final e = _expense('a', '[Wallet]: Éxito');
    await tester.pumpWidget(_app([e], [e]));
    await tester.pumpAndSettle();
    expect(find.text('Éxito'), findsOneWidget);
    expect(find.text('Wallet'), findsOneWidget);
    expect(find.text('Nequi'), findsOneWidget);
    expect(find.text('Hoy'), findsWidgets);
    expect(find.byType(Dismissible), findsOneWidget);
  });

  testWidgets('fila de una API key muestra el título sin prefijo y el alias como marcador', (tester) async {
    final e = _expense('a', '[CASA]: Panadería');
    await tester.pumpWidget(_app([e], [e]));
    await tester.pumpAndSettle();
    expect(find.text('Panadería'), findsOneWidget);
    expect(find.text('CASA'), findsOneWidget);
    expect(find.text('[CASA]: Panadería'), findsNothing);
  });

  testWidgets('en 360 px un alias largo se recorta sin empujar la cuenta ni el monto', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const alias = 'AUTOMATIZACIÓN DEL BANCO';
    final e = _expense('a', '[$alias]: Panadería');
    await tester.pumpWidget(_app([e], [e]));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final marker = tester.widget<Text>(find.text(alias));
    expect(marker.maxLines, 1);
    expect(marker.overflow, TextOverflow.ellipsis);
    final row = find.byType(Dismissible);
    expect(tester.getSize(find.descendant(of: row, matching: find.text('Nequi'))).width, greaterThanOrEqualTo(64));
    final amount = find.descendant(of: row, matching: find.textContaining(r'$'));
    expect(tester.getRect(amount).right, lessThanOrEqualTo(360));
  });
}
