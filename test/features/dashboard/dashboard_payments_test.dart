import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/providers/hide_values_provider.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/payment_method.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/automatic_payments/automatic_payments_provider.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/dashboard/dashboard_provider.dart';
import 'package:perfinance/features/dashboard/dashboard_screen.dart';
import 'package:perfinance/features/dashboard/month_pace.dart';
import 'package:perfinance/features/dashboard/payments_notice.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/expenses_screen.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:perfinance/services/dashboard_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import '../expenses/current_month_sample.dart';
import '../payments/payment_flow_support.dart';

const _notice = 'Tus pagos de tarjetas y deudas ahora cuentan en el mes. '
    'Si también los registraste como egreso, elimina ese egreso para no contarlos dos veces.';

class _ShownValues extends HideValuesNotifier {
  @override
  Future<bool> build() async => false;
}

Future<void> _pump(
  WidgetTester tester, {
  List<Expense>? expenses,
  Payments? payments,
  double textScale = 1,
  Size size = const Size(390, 2400),
}) async {
  useTallPhone(tester, size: size);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authStateProvider.overrideWith(
          (ref) => Stream.value(const User(id: 'u1', appMetadata: {}, userMetadata: {}, aud: '', createdAt: '')),
        ),
        hideValuesProvider.overrideWith(_ShownValues.new),
        expensesListProvider.overrideWith((ref) async => expenses ?? monthExpenses()),
        paymentsProvider.overrideWith((ref) async => payments ?? monthPayments()),
        expensePaymentDisplayProvider.overrideWith((ref) async => monthDisplay),
        creditCardsListProvider.overrideWith((ref) async => <CreditCard>[]),
        paymentMethodsListProvider.overrideWith((ref) async => <PaymentMethod>[]),
        overdueAutomaticPaymentsProvider.overrideWith((ref) async => <AutomaticPayment>[]),
        dashboardMinPaymentSummaryProvider
            .overrideWith((ref) async => const DashboardMinPaymentSummary(totalPending: 0, pendingByCard: {})),
        hasActiveDebtSourcesProvider.overrideWith((ref) async => false),
        dashboardAutomaticPaymentsSummaryProvider
            .overrideWith((ref) async => const AutomaticPaymentsSummary(totalPerMonth: 0, byAccount: [])),
        dashboardComparisonProvider.overrideWith((ref) async => <CardComparison>[]),
        dashboardUsageProvider.overrideWith((ref) async => <CardUsage>[]),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(body: DashboardScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'payments_notice_seen_u1': true}));

  testWidgets('muestra Gastado y Pagado y por qué son distintas', (tester) async {
    await _pump(tester);
    expect(find.bySemanticsLabel(RegExp(r'^Gastado este mes \$1\.710\.000\. Pagado este mes \$1\.630\.000\.')),
        findsOneWidget);
    expect(find.text('Compras y pagos de deudas'), findsOneWidget);
    expect(find.text('Salió de tus cuentas'), findsOneWidget);
    expect(find.text('Por qué son distintas'), findsOneWidget);
    expect(find.text(r'$430.000'), findsWidgets);
    expect(find.text(r'$350.000'), findsOneWidget);
    expect(find.text('SALIÓ DE TUS CUENTAS'), findsOneWidget);
    expect(find.text('4 egresos · 3 pagos'), findsOneWidget);
    expect(find.text('4 egresos'), findsOneWidget);
    expect(find.text('1 pago'), findsOneWidget);
    expect(find.text(r'$1.225.000'), findsOneWidget);
    expect(find.text('CON TARJETA DE CRÉDITO'), findsOneWidget);
    expect(find.text('2 compras · se pagan después'), findsOneWidget);
  });

  testWidgets('sin tarjeta ni pagos las dos cifras coinciden', (tester) async {
    await _pump(
      tester,
      expenses: monthExpenses().where((e) => e.paymentType != 'credit_card').toList(),
      payments: const Payments(),
    );
    expect(find.text('Este mes es igual a lo gastado'), findsOneWidget);
    expect(find.text('Por qué son distintas'), findsNothing);
    expect(find.text('CON TARJETA DE CRÉDITO'), findsNothing);
  });

  testWidgets('sin pagos lo dice en la explicación', (tester) async {
    await _pump(tester, payments: const Payments());
    expect(find.text('No has registrado pagos este mes'), findsOneWidget);
  });

  testWidgets('mes vacío', (tester) async {
    await _pump(tester, expenses: [], payments: const Payments());
    final month = monthNameEs(DateTime.now().month).toLowerCase();
    expect(find.text('Todavía no hay movimientos en $month'), findsOneWidget);
    expect(find.text('Todavía no hay egresos ni pagos en $month.'), findsOneWidget);
    expect(find.text('Salió de tus cuentas'), findsOneWidget);
  });

  testWidgets('un mes con solo pagos no dice que no hay egresos', (tester) async {
    await _pump(tester, expenses: []);
    expect(find.textContaining('Todavía no hay'), findsNothing);
    expect(find.textContaining('Sin egresos'), findsNothing);
    expect(find.text('3 pagos'), findsOneWidget);
    expect(find.text('1 pago'), findsOneWidget);
  });

  testWidgets('con texto grande quita el anillo y no se desborda', (tester) async {
    await _pump(tester, textScale: 2, size: const Size(320, 4000));
    expect(tester.takeException(), isNull);
    expect(find.text(r'$1.710.000'), findsWidgets);
    expect(find.text('Pagado este mes'), findsOneWidget);
    expect(find.textContaining('de 31 días'), findsNothing);
    expect(find.textContaining(' días'), findsNothing);
  });

  testWidgets('tocar una cuenta muestra lo que salió de ella', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('4 egresos · 3 pagos'));
    await tester.pumpAndSettle();
    expect(find.textContaining(r' · Gastado $875.000 · Pagado $1.225.000'), findsOneWidget);
    expect(find.text('Pago Visa'), findsNWidgets(2));
    expect(find.text('Arriendo'), findsOneWidget);
    expect(find.text('Taxi'), findsNothing);
  });

  testWidgets('tocar una tarjeta muestra sus compras y sus pagos', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('2 compras · se pagan después'));
    await tester.pumpAndSettle();
    expect(find.textContaining(r' · Gastado $430.000 · Pagado $350.000'), findsOneWidget);
    expect(find.text('Audífonos'), findsOneWidget);
    expect(find.text('Pago Visa'), findsNWidgets(2));
  });

  group('aviso de pagos', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('«Entendido» lo quita y no vuelve', (tester) async {
      await _pump(tester);
      expect(find.text(_notice), findsOneWidget);
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(find.text(_notice), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester);
      expect(find.text(_notice), findsNothing);
    });

    testWidgets('«Ver egresos» abre Egresos y no vuelve', (tester) async {
      await _pump(tester);
      await tester.tap(find.text('Ver egresos'));
      await tester.pumpAndSettle();
      expect(find.byType(ExpensesScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(_notice), findsNothing);
    });

    testWidgets('no aparece si todos los pagos tienen cuenta', (tester) async {
      await _pump(tester, payments: const Payments());
      expect(find.text(_notice), findsNothing);
    });

    test('solo aplica a pagos sin cuenta que no son ajustes, y una vez', () {
      final date = DateTime(2026, 12, 1);
      final adjustment = Payments(
        cardPayments: [CardPayment(id: 'a', cardId: 'c', amount: 1, date: date, isAdjustment: true)],
      );
      final noAccount = Payments(debtPayments: [DebtPayment(id: 'b', debtId: 'd', amount: 1, date: date)]);
      expect(shouldShowPaymentsNotice(seen: false, payments: adjustment), isFalse);
      expect(shouldShowPaymentsNotice(seen: false, payments: noAccount), isTrue);
      expect(shouldShowPaymentsNotice(seen: true, payments: noAccount), isFalse);
    });
  });
}
