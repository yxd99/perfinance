import 'package:perfinance/data/repositories/service_payment_repository.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/features/accounts/account_hue_provider.dart';
import 'package:perfinance/core/config/supabase_config.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/providers/hide_values_provider.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/core/utils/user_friendly_errors.dart';
import 'package:perfinance/core/widgets/app_error_state.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/payment_method.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/expenses/expense_date_filter.dart';
import 'package:perfinance/features/expenses/expense_export_service.dart';
import 'package:perfinance/features/expenses/expense_export_window.dart';
import 'package:perfinance/features/expenses/expense_form_screen.dart';
import 'package:perfinance/features/expenses/expense_list_formatting.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/movement.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:perfinance/features/expenses/quick_add_expense.dart';
import 'package:perfinance/features/expenses/widgets/account_note_chip.dart';
import 'package:perfinance/features/expenses/widgets/movement_rows.dart';
import 'package:perfinance/features/expenses/widgets/spent_paid_breakdown.dart';
import 'package:perfinance/features/household_services/service_kind.dart';
import 'package:perfinance/features/payments/payment_history_row.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:perfinance/services/sync_service.dart';

/// Pestaña «Egresos»: lista agrupada por día con filtros de fecha y cuenta.
/// El registro nuevo entra por el «+» de la barra inferior.
class ExpensesScreen extends ConsumerStatefulWidget {
  const ExpensesScreen({super.key});

  @override
  ConsumerState<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends ConsumerState<ExpensesScreen> {
  /// Filas ya deslizadas para borrar: se ocultan de inmediato, antes de que
  /// el provider recargue, para que el `Dismissible` no siga en el árbol.
  final Set<String> _removed = {};

  /// Rangos de uso diario en el control segmentado; «Ayer» y el rango
  /// personalizado viven en «Otra fecha».
  static const _segments = {
    ExpenseDateFilterType.today: 'Hoy',
    ExpenseDateFilterType.thisWeek: 'Semana',
    ExpenseDateFilterType.currentMonth: 'Mes',
    ExpenseDateFilterType.last30Days: '30 días',
  };

  static const _segmentFilters = {
    ExpenseDateFilterType.today: ExpenseDateFilter.today,
    ExpenseDateFilterType.thisWeek: ExpenseDateFilter.thisWeek,
    ExpenseDateFilterType.currentMonth: ExpenseDateFilter.currentMonth,
    ExpenseDateFilterType.last30Days: ExpenseDateFilter.last30Days,
  };

  @override
  Widget build(BuildContext context) {
    final asyncList = ref.watch(egresosListProvider);
    final methodNames = ref.watch(expensePaymentDisplayProvider).valueOrNull?.methodNames;
    final hideValues = ref.watch(hideValuesProvider).value ?? false;
    final visible = asyncList.hasError
        ? null
        : asyncList.valueOrNull?.movements
            .where((m) => m.kind != MovementKind.expense || !_removed.contains(m.id))
            .toList();

    return CustomScrollView(
      slivers: [
        SliverAppBar.large(
          title: const Text('Egresos'),
          toolbarHeight: 44,
          expandedHeight: 100,
          actions: [
            IconButton(
              icon: const Icon(CupertinoIcons.square_arrow_up),
              tooltip: 'Exportar egresos por correo',
              onPressed: () => _sendExpenseExportEmail(context),
            ),
          ],
        ),
        SliverToBoxAdapter(
          child: _TotalLine(
            movements: visible,
            hideValues: hideValues,
            onExplain: (list) => _explainTotals(context, list, hideValues),
          ),
        ),
        SliverToBoxAdapter(child: _buildFilterBar(context)),
        ...asyncList.when(
          skipLoadingOnReload: true,
          data: (data) => _buildList(context, visible ?? const [], data.expenses, methodNames, hideValues),
          loading: () => const [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator.adaptive()),
            ),
          ],
          error: (e, _) => [
            SliverFillRemaining(
              hasScrollBody: false,
              child: AppErrorState(
                message: UserFriendlyErrors.fromAsyncError(e, UserFriendlyErrors.expensesLoadFailed),
                onRetry: () {
                  ref.invalidate(expensesListProvider);
                  ref.invalidate(paymentsProvider);
                  ref.invalidate(expensePaymentDisplayProvider);
                  ref.invalidate(creditCardsListProvider);
                  ref.invalidate(paymentMethodsListProvider);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _buildList(
    BuildContext context,
    List<Movement> list,
    Map<String, Expense> expenses,
    Map<String, String>? methodNames,
    bool hideValues,
  ) {
    if (list.isEmpty) {
      final payments = ref.watch(paymentsProvider).valueOrNull;
      final hasPayments = payments != null &&
          (payments.debtPayments.isNotEmpty || payments.cardPayments.any((p) => !p.isAdjustment));
      final copy = expenseEmptyCopy(
        hasAnyExpenses: hasPayments || (ref.watch(expensesListProvider).valueOrNull?.isNotEmpty ?? true),
        filter: ref.watch(selectedExpenseDateFilterProvider).type,
        hasPaymentFilter: ref.watch(selectedExpensePaymentIdsFilterProvider).isNotEmpty,
      );
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _EmptyExpenses(copy: copy, onAction: () => _runEmptyAction(copy.action)),
        ),
      ];
    }

    final serviceKindIds = ref.watch(serviceKindIdsProvider).valueOrNull ?? const {};
    final now = DateTime.now();
    // Encabezados de día y filas en una sola lista plana para un único builder.
    final items = <Object>[];
    for (final g in groupMovementsByDay(list)) {
      items.add(g);
      items.addAll(g.movements);
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.only(bottom: 24),
        sliver: SliverList.builder(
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
              return PaymentMovementRow(
                key: ValueKey('payment-${m.id}'),
                movement: m,
                methodNames: methodNames,
                hideValues: hideValues,
              );
            }
            final e = expenses[m.id];
            if (e == null) return const SizedBox.shrink();
            return ExpenseMovementRow(
              key: ValueKey(e.id),
              movement: m,
              serviceIcon: e.serviceId == null
                  ? null
                  : serviceKindOf(serviceKindIds[e.serviceId] ?? '').icon,
              hideValues: hideValues,
              onTap: () => _openForm(context, edit: e),
              confirmDelete: () => _confirmDelete(context),
              onDeleted: () => _delete(e),
            );
          },
        ),
      ),
    ];
  }

  void _explainTotals(BuildContext context, List<Movement> movements, bool hideValues) {
    final isCurrentMonth =
        ref.read(selectedExpenseDateFilterProvider).type == ExpenseDateFilterType.currentMonth;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SpentPaidBreakdown.of(
              movements,
              hideValues: hideValues,
              noPaymentsNote:
                  isCurrentMonth ? 'No has registrado pagos este mes' : 'No hay pagos en este período',
              titleStyle: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Text(
              'Ejemplo: compraste los audífonos con Visa (\$250.000, cuenta en Gastado) y luego pagaste la tarjeta '
              'desde Débito (\$250.000, cuenta en Pagado). No son dos gastos.',
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: ctx.colors.textMuted),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Entendido')),
          ],
        ),
      ),
    );
  }

  void _runEmptyAction(ExpenseEmptyAction action) {
    switch (action) {
      case ExpenseEmptyAction.logExpense:
        showQuickAddExpense(context, ref);
      case ExpenseEmptyAction.showCurrentMonth:
        ref.read(selectedExpenseDateFilterProvider.notifier).state = ExpenseDateFilter.currentMonth;
      case ExpenseEmptyAction.showLast30Days:
        ref.read(selectedExpenseDateFilterProvider.notifier).state = ExpenseDateFilter.last30Days;
      case ExpenseEmptyAction.clearPaymentFilter:
        ref.read(selectedExpensePaymentIdsFilterProvider.notifier).state = {};
    }
  }

  Widget _buildFilterBar(BuildContext context) {
    final c = context.colors;
    final selected = ref.watch(selectedExpenseDateFilterProvider);
    final paymentFilter = ref.watch(selectedExpensePaymentIdsFilterProvider);
    final cards = ref.watch(creditCardsListProvider).valueOrNull ?? const <CreditCard>[];
    final methods = ref.watch(paymentMethodsListProvider).valueOrNull ?? const <PaymentMethod>[];
    final isCustom = selected.type == ExpenseDateFilterType.custom;
    final now = DateTime.now();
    final customLabel = isCustom
        ? '${expenseShortDate(selected.range!.start, now: now)} – ${expenseShortDate(selected.range!.end, now: now)}'
        : 'Rango personalizado';
    final n = paymentFilter.length;

    final segment = _segments.containsKey(selected.type) ? selected.type : null;
    final otherLabel = isCustom
        ? customLabel
        : selected.type == ExpenseDateFilterType.yesterday
            ? 'Ayer'
            : 'Otra fecha';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CupertinoSlidingSegmentedControl<ExpenseDateFilterType>(
            groupValue: segment,
            backgroundColor: c.track,
            thumbColor: c.surface,
            children: {
              for (final e in _segments.entries)
                e.key: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    e.value,
                    style: TextStyle(
                      color: c.ink,
                      fontWeight: segment == e.key ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
            },
            onValueChanged: (type) {
              if (type == null) return;
              ref.read(selectedExpenseDateFilterProvider.notifier).state = _segmentFilters[type]!;
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            children: [
              _SecondaryChip(
                icon: CupertinoIcons.calendar,
                label: otherLabel,
                active: segment == null,
                onPressed: () => _pickOtherDate(context),
              ),
              if (cards.isNotEmpty || methods.isNotEmpty)
                _SecondaryChip(
                  icon: CupertinoIcons.creditcard,
                  label: switch (n) {
                    0 => 'Tarjetas y cuentas',
                    1 => _filterName(paymentFilter.single, cards, methods),
                    _ => 'Cuentas ($n)',
                  },
                  active: n > 0,
                  onPressed: () => _openPaymentFilterSheet(context, cards, methods),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _filterName(String id, List<CreditCard> cards, List<PaymentMethod> methods) {
    if (id == kNoAccountFilterId) return 'Sin cuenta';
    return cards.where((c) => c.id == id).firstOrNull?.alias ??
        methods.where((m) => m.id == id).firstOrNull?.name ??
        'Cuentas (1)';
  }

  /// Hoja de acciones de iOS con los rangos que no están en el segmentado.
  Future<void> _pickOtherDate(BuildContext context) async {
    final choice = await showCupertinoModalPopup<String>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(ctx, 'yesterday'),
            child: const Text('Ayer'),
          ),
          CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(ctx, 'custom'),
            child: const Text('Elegir un rango…'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ),
    );
    if (!context.mounted) return;
    if (choice == 'yesterday') {
      ref.read(selectedExpenseDateFilterProvider.notifier).state = ExpenseDateFilter.yesterday;
    } else if (choice == 'custom') {
      await _pickCustomRange(context);
    }
  }

  void _openPaymentFilterSheet(
    BuildContext context,
    List<CreditCard> cards,
    List<PaymentMethod> methods,
  ) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final maxH = MediaQuery.sizeOf(ctx).height * 0.55;
        final c = ctx.colors;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Filtrar por tarjeta o cuenta',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Sin selección ves todo. Una cuenta muestra lo que salió de ella. '
                'Una tarjeta muestra sus compras y los pagos que le hiciste.',
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: 8),
              Consumer(
                builder: (context, sheetRef, _) {
                  final selected = sheetRef.watch(selectedExpensePaymentIdsFilterProvider);
                  void toggle(String id, bool? v) {
                    final next = Set<String>.from(selected);
                    v == true ? next.add(id) : next.remove(id);
                    sheetRef.read(selectedExpensePaymentIdsFilterProvider.notifier).state = next;
                  }

                  return ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxH),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        if (cards.isNotEmpty) ...[
                          _SheetSectionTitle('Tarjetas de crédito', top: 4),
                          for (final card in cards)
                            CheckboxListTile(
                              value: selected.contains(card.id),
                              onChanged: (v) => toggle(card.id, v),
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text(card.alias),
                              secondary: AccountNoteChip(color: ref.accountHue(context, card.id)),
                            ),
                        ],
                        ...[
                          _SheetSectionTitle('Cuentas de ahorro', top: 12),
                          for (final m in methods)
                            CheckboxListTile(
                              value: selected.contains(m.id),
                              onChanged: (v) => toggle(m.id, v),
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text(m.name),
                              secondary: AccountNoteChip(color: ref.accountHue(context, m.id)),
                            ),
                          CheckboxListTile(
                            value: selected.contains(kNoAccountFilterId),
                            onChanged: (v) => toggle(kNoAccountFilterId, v),
                            controlAffinity: ListTileControlAffinity.leading,
                            title: const Text('Sin cuenta'),
                            secondary: const NoAccountChip(),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton(
                    onPressed: () {
                      ref.read(selectedExpensePaymentIdsFilterProvider.notifier).state = {};
                      Navigator.of(ctx).pop();
                    },
                    child: const Text('Quitar filtro'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Listo'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _sendExpenseExportEmail(BuildContext context) async {
    if (!SupabaseConfig.isConfigured) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Supabase no está configurado en esta compilación.'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
      return;
    }

    final list = await ref.read(filteredExpensesListProvider.future);
    if (!context.mounted) return;
    if (list.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(UserFriendlyErrors.expenseExportNoRows)),
      );
      return;
    }

    final filter = ref.read(selectedExpenseDateFilterProvider);
    final window = ExpenseExportWindow.fromFilter(filter);

    BuildContext? loadingDialogContext;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        loadingDialogContext = dialogContext;
        return const PopScope(
          canPop: false,
          child: Center(child: CircularProgressIndicator.adaptive()),
        );
      },
    );

    try {
      final result = await ref.read(expenseExportServiceProvider).sendExpenseExportEmail(window);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result == ExpenseExportResult.sent
                ? 'Te enviamos el archivo por correo.'
                : 'Tu correo todavía no está habilitado. Te enviaremos el archivo cuando lo esté.',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(UserFriendlyErrors.expenseExportEmailMessage(e)),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      final dc = loadingDialogContext;
      if (dc != null && dc.mounted) {
        Navigator.of(dc).pop();
      }
    }
  }

  Future<void> _pickCustomRange(BuildContext context) async {
    final now = DateTime.now();
    final current = ref.read(selectedExpenseDateFilterProvider);
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: now,
      initialDateRange: current.type == ExpenseDateFilterType.custom
          ? current.range
          : DateTimeRange(start: now.subtract(const Duration(days: 30)), end: now),
    );
    if (range != null) {
      ref.read(selectedExpenseDateFilterProvider.notifier).state = ExpenseDateFilter.custom(range);
    }
  }

  void _openForm(BuildContext context, {Expense? edit}) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ExpenseFormScreen(edit: edit)),
    ).then((_) => ref.invalidate(expensesListProvider));
  }

  Future<bool> _confirmDelete(BuildContext context) async {
    final c = context.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar'),
        content: const Text('¿Eliminar este egreso?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.danger, foregroundColor: c.onDanger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _delete(Expense e) async {
    setState(() => _removed.add(e.id));
    // Se toma antes: la pantalla puede cerrarse mientras se borra.
    final container = ProviderScope.containerOf(context);
    try {
      if (e.serviceId == null) {
        await ref.read(expenseRepositoryProvider).delete(e.id);
      } else {
        // El período vuelve a quedar por pagar.
        await ref.read(servicePaymentRepositoryProvider).deletePayment(e);
      }
    } catch (err, st) {
      ErrorReporter.capture(err, st, operation: 'expenses.delete', details: {'expense_id': e.id});
      if (!mounted) return;
      setState(() => _removed.remove(e.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('No pudimos eliminar el egreso. Prueba de nuevo.'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
      return;
    }
    if (e.serviceId != null) {
      afterServiceWrite(container);
    } else {
      container.invalidate(expensesListProvider);
      container.read(syncServiceProvider).pushPendingIfOnline().catchError(
            (Object e, StackTrace st) => ErrorReporter.capture(e, st, operation: 'expenses.push'),
          );
    }
    if (!mounted) return;
    // Con la lista ya sin el egreso se deja de ocultar: registrar otra vez el
    // pago de un servicio repite el mismo id.
    try {
      await ref.read(egresosListProvider.future);
    } catch (err, st) {
      ErrorReporter.capture(err, st, operation: 'expenses.reload');
      return;
    }
    if (mounted) setState(() => _removed.remove(e.id));
  }
}

/// Gastado y Pagado del filtro activo, con el porqué cuando son distintos.
class _TotalLine extends StatelessWidget {
  const _TotalLine({required this.movements, required this.hideValues, required this.onExplain});

  final List<Movement>? movements;
  final bool hideValues;
  final void Function(List<Movement> movements) onExplain;

  @override
  Widget build(BuildContext context) {
    final list = movements;
    if (list == null || list.isEmpty) return const SizedBox(height: 4);
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final totals = movementTotals(list);
    final spent = '\$${formatCurrencyDisplay(totals.spent, hideValues)}';
    final paid = '\$${formatCurrencyDisplay(totals.paid, hideValues)}';

    Widget figure(String label, String value) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: t.bodySmall?.copyWith(color: c.textMuted)),
            Text(
              value,
              style: t.titleLarge?.copyWith(color: c.ink, fontWeight: FontWeight.w700, fontFeatures: kTabularFigures),
            ),
          ],
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              container: true,
              label: hideValues ? 'Gastado y Pagado ocultos.' : 'Gastado $spent. Pagado $paid.',
              excludeSemantics: true,
              child: Wrap(spacing: 24, runSpacing: 4, children: [figure('Gastado', spent), figure('Pagado', paid)]),
            ),
          ),
          if (totals.spent != totals.paid)
            IconButton(
              tooltip: 'Por qué Gastado y Pagado son distintos',
              icon: const Icon(CupertinoIcons.info_circle),
              color: c.accent,
              onPressed: () => onExplain(list),
            ),
        ],
      ),
    );
  }
}

/// Filtro secundario (rango, cuentas): sin relleno salvo que esté activo.
class _SecondaryChip extends StatelessWidget {
  const _SecondaryChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = active ? c.accent : c.textMuted;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ActionChip(
        avatar: Icon(icon, size: 18, color: fg),
        label: Text(label),
        labelStyle: TextStyle(color: fg, fontWeight: active ? FontWeight.w600 : FontWeight.w500),
        backgroundColor: active ? c.accentSoft : Colors.transparent,
        side: BorderSide(color: active ? c.accent : c.divider),
        onPressed: onPressed,
      ),
    );
  }
}

class _SheetSectionTitle extends StatelessWidget {
  const _SheetSectionTitle(this.text, {required this.top});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: 4),
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    );
  }
}

class _EmptyExpenses extends StatelessWidget {
  const _EmptyExpenses({required this.copy, required this.onAction});

  final ExpenseEmptyCopy copy;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isLog = copy.action == ExpenseEmptyAction.logExpense;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 32, 32, 64),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(CupertinoIcons.doc_text, size: 40, color: c.textMuted),
          const SizedBox(height: 12),
          Text(copy.message, style: Theme.of(context).textTheme.bodyLarge, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          if (isLog)
            FilledButton.icon(onPressed: onAction, icon: const Icon(CupertinoIcons.add), label: Text(copy.actionLabel))
          else
            FilledButton.tonal(onPressed: onAction, child: Text(copy.actionLabel)),
        ],
      ),
    );
  }
}
