import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/models/expense.dart';

/// Filas de `docs/design/payment-spending/EgresosMes`: diciembre de 2026, hoy 25.
final sampleToday = DateTime(2026, 12, 25, 18);

const sampleCardNames = {'visa': 'Visa'};
const sampleMethodNames = {'debit': 'Débito', 'cash': 'Efectivo'};
const sampleDebtNames = {'moto': 'Préstamo moto', 'english': 'Curso de inglés'};

Expense _expense(String id, int day, double amount, String description, String ref) => Expense(
      id: id,
      userId: 'u',
      amount: amount,
      date: DateTime(2026, 12, day),
      paymentType: ref == 'visa' ? 'credit_card' : 'payment_method',
      paymentRef: ref,
      description: description,
    );

final sampleExpenses = <Expense>[
  _expense('dinner', 24, 120000, 'Cena de Navidad', 'debit'),
  _expense('taxi', 24, 18000, 'Taxi', 'cash'),
  _expense('gift', 22, 85000, 'Regalo', 'debit'),
  _expense('market', 20, 67000, 'Mercado de plaza', 'cash'),
  _expense('groceries', 18, 180000, 'Mercado', 'visa'),
  _expense('internet', 15, 90000, 'Internet del hogar', 'debit'),
  _expense('gas', 10, 60000, 'Gasolina', 'cash'),
  _expense('lunch', 5, 40000, 'Almuerzos', 'cash'),
  _expense('headphones', 3, 250000, 'Audífonos', 'visa'),
  _expense('rent', 1, 430000, 'Arriendo', 'debit'),
];

final sampleCardPayments = <CardPayment>[
  CardPayment(id: 'visa-25', cardId: 'visa', amount: 100000, date: DateTime(2026, 12, 25), paymentMethodId: 'debit'),
  CardPayment(id: 'visa-15', cardId: 'visa', amount: 250000, date: DateTime(2026, 12, 15), paymentMethodId: 'debit'),
];

final sampleDebtPayments = <DebtPayment>[
  DebtPayment(id: 'english-25', debtId: 'english', amount: 150000, date: DateTime(2026, 12, 25), paymentMethodId: 'debit'),
  DebtPayment(id: 'moto-2', debtId: 'moto', amount: 220000, date: DateTime(2026, 12, 2)),
];
