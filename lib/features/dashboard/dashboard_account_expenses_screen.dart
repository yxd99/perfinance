import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/providers/hide_values_provider.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/core/widgets/app_error_state.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/features/dashboard/month_pace.dart';
import 'package:perfinance/features/expenses/expense_form_screen.dart';
import 'package:perfinance/features/expenses/expense_list_formatting.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/movement.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:perfinance/features/expenses/widgets/movement_rows.dart';

/// Movimientos de un mes: lo que salió de una cuenta, o las compras y los pagos
/// de una tarjeta.
class DashboardAccountExpensesScreen extends ConsumerWidget {
  const DashboardAccountExpensesScreen({
    super.key,
    required this.alias,
    required this.accountId,
    required this.month,
  });

  final String alias;

  /// Id de la tarjeta o cuenta, o [kNoAccountFilterId].
  final String accountId;
  final DateTime month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncExpenses = ref.watch(expensesListProvider);
    final asyncPayments = ref.watch(paymentsProvider);
    final display = ref.watch(expensePaymentDisplayProvider).valueOrNull;
    final hideValues = ref.watch(hideValuesProvider).value ?? false;
    final monthLabel = '${monthNameEs(month.month)} ${month.year}';
    final expenses = asyncExpenses.valueOrNull;
    final payments = asyncPayments.valueOrNull;

    final Widget body;
    if (asyncExpenses.hasError || asyncPayments.hasError) {
      body = AppErrorState(
        message: 'No se pudieron cargar los egresos',
        onRetry: () {
          ref.invalidate(expensesListProvider);
          ref.invalidate(paymentsProvider);
        },
      );
    } else if (expenses == null || payments == null || display == null) {
      body = const Center(child: CircularProgressIndicator.adaptive());
    } else {
      final list = buildMovements(
        expenses: expenses,
        cardPayments: payments.cardPayments,
        debtPayments: payments.debtPayments,
        names: display.movementNames,
      ).where((m) {
        final d = m.date.toLocal();
        return d.year == month.year && d.month == month.month && m.matchesAccounts({accountId});
      }).toList();
      body = list.isEmpty
          ? _Empty(monthLabel: monthLabel)
          : _list(context, ref, list, {for (final e in expenses) e.id: e}, display.methodNames, hideValues, monthLabel);
    }

    return Scaffold(appBar: AppBar(title: Text(alias)), body: body);
  }

  Widget _list(
    BuildContext context,
    WidgetRef ref,
    List<Movement> list,
    Map<String, Expense> expenses,
    Map<String, String> methodNames,
    bool hideValues,
    String monthLabel,
  ) {
    final totals = movementTotals(list);
    String money(double v) => '\$${formatCurrencyDisplay(v, hideValues)}';
    final now = DateTime.now();
    final items = <Object>[];
    for (final g in groupMovementsByDay(list)) {
      items.add(g);
      items.addAll(g.movements);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            totals.spent == totals.paid
                ? '$monthLabel · Total: ${money(totals.spent)}'
                : '$monthLabel · Gastado ${money(totals.spent)} · Pagado ${money(totals.paid)}',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: context.colors.accent,
                ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final item = items[i];
              if (item is MovementDayGroup) {
                return MovementDayHeader(
                  label: expenseDayLabel(item.day, now: now),
                  totals: item.totals,
                  hideValues: hideValues,
                );
              }
              final m = item as Movement;
              if (m.kind != MovementKind.expense) {
                return PaymentMovementRow(movement: m, methodNames: methodNames, hideValues: hideValues);
              }
              return ExpenseMovementRow(
                movement: m,
                hideValues: hideValues,
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => ExpenseFormScreen(edit: expenses[m.id])),
                  ).then((_) => ref.invalidate(expensesListProvider));
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.monthLabel});

  final String monthLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(CupertinoIcons.doc_text, size: 64, color: scheme.outline),
          const SizedBox(height: 16),
          Text(
            'Sin egresos ni pagos en $monthLabel',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: scheme.onSurface.withValues(alpha: 0.7)),
          ),
        ],
      ),
    );
  }
}
