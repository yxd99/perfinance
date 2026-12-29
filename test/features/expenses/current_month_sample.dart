import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';

import '../../helpers/payment_spending_sample.dart';

/// La muestra del diseño traída al mes en curso: las pantallas filtran por hoy.
DateTime _thisMonth([int monthsAgo = 0]) {
  final now = DateTime.now();
  return DateTime(now.year, now.month - monthsAgo, 1);
}

const monthDisplay = ExpensePaymentDisplay(
  cardAliases: sampleCardNames,
  methodNames: sampleMethodNames,
  debtNames: sampleDebtNames,
);

List<Expense> monthExpenses() => [
      for (final e in sampleExpenses)
        Expense(
          id: e.id,
          userId: e.userId,
          amount: e.amount,
          date: _thisMonth(),
          paymentType: e.paymentType,
          paymentRef: e.paymentRef,
          description: e.description,
        ),
    ];

Payments _payments(DateTime date, {String? Function(String?)? account, String? cardId}) => Payments(
      cardPayments: [
        for (final p in sampleCardPayments)
          CardPayment(
            id: p.id,
            cardId: cardId ?? p.cardId,
            amount: p.amount,
            date: date,
            paymentMethodId: account == null ? p.paymentMethodId : account(p.paymentMethodId),
          ),
      ],
      debtPayments: [
        for (final p in sampleDebtPayments)
          DebtPayment(
            id: p.id,
            debtId: p.debtId,
            amount: p.amount,
            date: date,
            paymentMethodId: account == null ? p.paymentMethodId : account(p.paymentMethodId),
          ),
      ],
    );

Payments monthPayments() => _payments(_thisMonth());

Payments paymentsDatedLastMonth() => _payments(_thisMonth(1));

/// Cuenta y tarjeta que ya no tienen nombre; la compra queda en una tarjeta perdida.
Payments paymentsFromDeletedAccount() => _payments(_thisMonth(), account: (_) => 'gone', cardId: 'lost');

/// Una compra en una tarjeta que ya no existe.
List<Expense> expensesOnLostCard() => [
      Expense(id: 'lost', userId: 'u', amount: 1000, date: _thisMonth(), paymentType: 'credit_card', paymentRef: 'lost'),
    ];
