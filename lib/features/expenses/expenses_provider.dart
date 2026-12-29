import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/repositories/credit_card_repository.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/debts/debts_provider.dart';
import 'package:perfinance/features/expenses/expense_date_filter.dart';
import 'package:perfinance/features/expenses/movement.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:perfinance/features/savings/savings_provider.dart';

/// Alias/nombres de tarjetas y medios de pago del usuario para mostrar en egresos.
class ExpensePaymentDisplay {
  const ExpensePaymentDisplay({required this.cardAliases, required this.methodNames, this.debtNames = const {}});
  final Map<String, String> cardAliases;
  final Map<String, String> methodNames;
  final Map<String, String> debtNames;

  MovementNames get movementNames => MovementNames(cards: cardAliases, methods: methodNames, debts: debtNames);

  String aliasFor(Expense e) {
    if (e.paymentType == 'credit_card') return movementNames.card(e.paymentRef);
    return movementNames.account(e.paymentRef);
  }
}

final expensePaymentDisplayProvider = FutureProvider<ExpensePaymentDisplay>((ref) async {
  final user = await ref.watch(authStateProvider.future);
  if (user == null) return const ExpensePaymentDisplay(cardAliases: {}, methodNames: {});
  // Las listas solo avisan cuándo refrescar: los nombres incluyen lo borrado.
  await ref.watch(creditCardsListProvider.future);
  await ref.watch(debtsListProvider.future);
  final methods = await ref.watch(paymentMethodsListProvider.future);
  return ExpensePaymentDisplay(
    cardAliases: await ref.read(creditCardRepositoryProvider).getNames(user.id),
    methodNames: {for (final m in methods) m.id: m.name},
    debtNames: await ref.read(debtRepositoryProvider).getNames(user.id),
  );
});

final expensesListProvider = FutureProvider<List<Expense>>((ref) async {
  final user = await ref.watch(authStateProvider.future);
  if (user == null) return [];
  return ref.read(expenseRepositoryProvider).getAll(user.id);
});

final selectedExpenseDateFilterProvider = StateProvider<ExpenseDateFilter>((ref) => ExpenseDateFilter.currentMonth);

/// IDs de tarjeta o cuenta de ahorro (`payment_ref`). Vacío = no filtrar por medio.
final selectedExpensePaymentIdsFilterProvider = StateProvider<Set<String>>((ref) => {});

final filteredExpensesListProvider = FutureProvider<List<Expense>>((ref) async {
  final list = await ref.watch(expensesListProvider.future);
  final filter = ref.watch(selectedExpenseDateFilterProvider);
  final range = filter.rangeOrNow;
  final paymentFilter = ref.watch(selectedExpensePaymentIdsFilterProvider);
  final cards = await ref.watch(creditCardsListProvider.future);
  final methods = await ref.watch(paymentMethodsListProvider.future);
  final validIds = {
    ...cards.map((c) => c.id),
    ...methods.map((m) => m.id),
    kNoAccountFilterId,
  };
  final activePaymentFilter = paymentFilter.intersection(validIds);
  return list.where((e) {
    if (!_isInDays(e.date, range)) return false;
    if (activePaymentFilter.isEmpty) return true;
    return (e.paymentType == 'credit_card' || e.paymentType == 'payment_method') &&
        activePaymentFilter.contains(e.paymentRef);
  }).toList();
});

// Comparar por día natural en hora local para evitar que fechas en UTC
// (p. ej. desde sync) aparezcan en el filtro del día anterior.
bool _isInDays(DateTime date, DateTimeRange range) {
  DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
  final d = day(date.toLocal());
  return !d.isBefore(day(range.start)) && !d.isAfter(day(range.end));
}

/// Lo que lista Egresos con los filtros activos.
class EgresosList {
  const EgresosList({required this.movements, required this.expenses});

  final List<Movement> movements;

  /// Egresos listados por id, para editarlos o eliminarlos.
  final Map<String, Expense> expenses;
}

/// Une [filteredExpensesListProvider] con los pagos que pasan los mismos filtros.
final egresosListProvider = FutureProvider<EgresosList>((ref) async {
  final range = ref.watch(selectedExpenseDateFilterProvider).rangeOrNow;
  final selected = ref.watch(selectedExpensePaymentIdsFilterProvider);
  final expenses = await ref.watch(filteredExpensesListProvider.future);
  final payments = await ref.watch(paymentsProvider.future);
  final display = await ref.watch(expensePaymentDisplayProvider.future);
  final cards = await ref.watch(creditCardsListProvider.future);
  final methods = await ref.watch(paymentMethodsListProvider.future);
  // Igual que en los egresos: lo que ya no se puede elegir no filtra.
  final accounts = selected.intersection({
    ...cards.map((c) => c.id),
    ...methods.map((m) => m.id),
    kNoAccountFilterId,
  });
  final movements = buildMovements(
    expenses: expenses,
    cardPayments: payments.cardPayments,
    debtPayments: payments.debtPayments,
    names: display.movementNames,
  );
  return EgresosList(
    movements: [
      // Los egresos ya llegan filtrados.
      for (final m in movements)
        if (m.kind == MovementKind.expense || (_isInDays(m.date, range) && m.matchesAccounts(accounts))) m,
    ],
    expenses: {for (final e in expenses) e.id: e},
  );
});
