import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/debt.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/repositories/card_payment_repository.dart';
import 'package:perfinance/data/repositories/credit_card_repository.dart';
import 'package:perfinance/data/repositories/debt_payment_repository.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/db_helper.dart';

const _userId = 'user-1';

void main() {
  late dynamic db;
  late ProviderContainer container;
  late CreditCardRepository cards;
  late DebtRepository debts;
  late CardPaymentRepository cardPayments;
  late DebtPaymentRepository debtPayments;

  ProviderContainer containerFor(User? user) => ProviderContainer(overrides: [
        databaseProvider.overrideWith((ref) async => db),
        authStateProvider.overrideWith((ref) => Stream.value(user)),
      ]);

  setUp(() async {
    db = await openTestDatabase();
    cards = CreditCardRepository(null, dbOverride: db);
    debts = DebtRepository(null, dbOverride: db);
    cardPayments = CardPaymentRepository(null, dbOverride: db);
    debtPayments = DebtPaymentRepository(null, dbOverride: db);
    container = containerFor(_FakeUser(_userId));

    await cards.insert(CreditCard(id: 'card', userId: _userId, alias: 'Visa', cutOffDay: 10, managementFee: 0));
    await debts.insert(Debt(
      id: 'debt',
      userId: _userId,
      name: 'Préstamo moto',
      totalAmount: 1000,
      numberOfInstallments: 2,
      dueDate: DateTime(2027, 1, 1),
    ));
    await cardPayments.insert(CardPayment(id: 'cp', cardId: 'card', amount: 100, date: DateTime(2026, 12, 1)));
    await debtPayments.insert(DebtPayment(id: 'dp', debtId: 'debt', amount: 200, date: DateTime(2026, 12, 2)));
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('entrega los pagos de tarjetas y deudas del usuario', () async {
    final p = await container.read(paymentsProvider.future);
    expect(p.cardPayments.map((e) => e.id), ['cp']);
    expect(p.debtPayments.map((e) => e.id), ['dp']);
  });

  test('sin sesión no hay pagos', () async {
    container.dispose();
    container = containerFor(null);
    final p = await container.read(paymentsProvider.future);
    expect(p.cardPayments, isEmpty);
    expect(p.debtPayments, isEmpty);
  });

  test('borrar la tarjeta o la deuda conserva sus pagos y sus nombres', () async {
    await cards.delete('card');
    await debts.delete('debt');

    final p = await container.read(paymentsProvider.future);
    final display = await container.read(expensePaymentDisplayProvider.future);

    expect(p.cardPayments.map((e) => e.id), ['cp']);
    expect(p.debtPayments.map((e) => e.id), ['dp']);
    expect(display.cardAliases, {'card': 'Visa'});
    expect(display.movementNames.debts, {'debt': 'Préstamo moto'});
  });

  test('los nombres se refrescan cuando se refresca la lista de tarjetas', () async {
    final sub = container.listen(expensePaymentDisplayProvider, (_, _) {});
    addTearDown(sub.close);
    await container.read(expensePaymentDisplayProvider.future);

    await db.update(tableCreditCards, {'alias': 'Master'}, where: 'id = ?', whereArgs: ['card']);
    container.invalidate(creditCardsListProvider);

    final display = await container.read(expensePaymentDisplayProvider.future);
    expect(display.cardAliases, {'card': 'Master'});
  });

  test('los pagos de una deuda reflejada nunca entran en el mes del deudor', () async {
    await db.insert(tableMirroredDebts, {
      'id': 'm',
      'receivable_id': 'r',
      'debtor_user_id': _userId,
      'creditor_user_id': 'other',
      'creditor_email': 'a@example.com',
      'total_amount': 500,
    });
    await db.insert(tableMirroredDebtPayments, {
      'id': 'mp',
      'mirrored_debt_id': 'm',
      'source_payment_id': 's',
      'amount': 50,
      'date': DateTime(2026, 12, 3).toIso8601String(),
    });

    final p = await container.read(paymentsProvider.future);
    expect(p.cardPayments.map((e) => e.id), ['cp']);
    expect(p.debtPayments.map((e) => e.id), ['dp']);
  });
}

class _FakeUser implements User {
  _FakeUser(this.id);

  @override
  final String id;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
