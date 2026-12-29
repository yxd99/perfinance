import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/receivable.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';
import 'package:perfinance/features/credit_cards/credit_card_delete.dart';
import 'package:perfinance/features/debts/debt_detail_screen.dart';
import 'package:perfinance/features/receivables/receivable_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'payment_flow_support.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('eliminar una tarjeta dice que sus pagos se conservan', (tester) async {
    final db = await openWidgetTestDatabase();
    final card = CreditCard(id: 'visa', userId: 'u1', alias: 'Visa', cutOffDay: 30, managementFee: 0);
    await tester.pumpWidget(paymentsApp(db, opener((context) => confirmAndDeleteCard(context, card))));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    expect(find.text('¿Eliminar "Visa"? Los pagos que registraste se conservan.'), findsOneWidget);
  });

  testWidgets('eliminar una deuda dice que sus pagos se conservan', (tester) async {
    final db = await openWidgetTestDatabase();
    await seedDebt(db);
    final debt = await DebtRepository(null, dbOverride: db).getById('curso');
    await tester.pumpWidget(paymentsApp(db, DebtDetailScreen(debt: debt!)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Eliminar deuda'));
    await tester.pumpAndSettle();

    expect(
      find.text('¿Eliminar «Curso de inglés»? Los pagos que registraste se conservan.'),
      findsOneWidget,
    );
  });

  testWidgets('eliminar un deudor dice que sus cobros se conservan', (tester) async {
    final db = await openWidgetTestDatabase();
    final receivable = Receivable(id: 'r1', userId: 'u1', debtorName: 'Ana', totalAmount: 1000);
    await tester.pumpWidget(paymentsApp(db, opener((context) => confirmAndDeleteReceivable(context, receivable))));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    expect(
      find.text('¿Eliminas a "Ana"? Los cobros que registraste se conservan. No se puede deshacer.'),
      findsOneWidget,
    );
  });
}
