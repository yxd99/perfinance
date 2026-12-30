import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/utils/user_friendly_errors.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/widgets/app_error_state.dart';
import 'package:perfinance/core/widgets/row_actions_button.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/repositories/service_payment_repository.dart';
import 'package:perfinance/features/expenses/expense_form_screen.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/household_services/service_form_screen.dart';
import 'package:perfinance/features/household_services/service_history.dart';
import 'package:perfinance/features/household_services/service_kind.dart';
import 'package:perfinance/features/household_services/service_payment_sheet.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/features/household_services/widgets/service_history_chart.dart';
import 'package:perfinance/features/household_services/widgets/service_ui.dart';
import 'package:perfinance/features/more/more_screen.dart' show InsetGroup;
import 'service_link_sheet.dart';
import 'service_unlink_sheet.dart';
import 'service_validation_sheet.dart';
import 'widgets/linked_payment_section.dart';

/// Pagos que se muestran antes de «Ver los N pagos».
const _shownPayments = 3;

class ServiceDetailScreen extends ConsumerWidget {
  const ServiceDetailScreen({super.key, required this.serviceId});

  final String serviceId;

  Future<void> _edit(BuildContext context, ServiceStatus status) async {
    final navigator = Navigator.of(context);
    final deleted = await navigator.push<bool>(
      MaterialPageRoute(builder: (_) => ServiceFormScreen(edit: status.service)),
    );
    if (deleted == true && context.mounted) navigator.pop();
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, ServiceStatus status) async {
    final deleteAuto = await askDeleteService(context, status, name: status.service.name);
    if (deleteAuto == null || !context.mounted) return;
    final container = ProviderScope.containerOf(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(servicePaymentRepositoryProvider).deleteService(
            status.service,
            deleteAutomaticPayment: deleteAuto,
          );
      navigator.pop();
      afterServiceWrite(container);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.delete');
      messenger.showSnackBar(
        const SnackBar(content: Text('No se pudo eliminar. Intenta de nuevo.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(serviceStatusProvider(serviceId));
    final status = async.valueOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(status?.service.name ?? 'Servicio'),
        actions: [
          if (status != null)
            PopupMenuButton<bool>(
              tooltip: 'Opciones de ${status.service.name}',
              icon: const Icon(CupertinoIcons.ellipsis),
              onSelected: (delete) =>
                  delete ? _delete(context, ref, status) : _edit(context, status),
              itemBuilder: (_) => const [
                PopupMenuItem(value: false, child: Text('Editar')),
                PopupMenuItem(value: true, child: Text('Eliminar')),
              ],
            ),
        ],
      ),
      body: SafeArea(
        child: async.when(
          skipLoadingOnReload: true,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, st) => AppErrorState(
            message: UserFriendlyErrors.fromAsyncError(e),
            onRetry: () => refreshServices(ref.invalidate),
          ),
          data: (s) => s == null
              ? const Center(child: Text('Este servicio ya no existe.'))
              : _Body(status: s, onEdit: () => _edit(context, s)),
        ),
      ),
    );
  }
}

class _Body extends ConsumerStatefulWidget {
  const _Body({required this.status, required this.onEdit});

  final ServiceStatus status;
  final VoidCallback onEdit;

  @override
  ConsumerState<_Body> createState() => _BodyState();
}

class _BodyState extends ConsumerState<_Body> {
  /// Barra elegida; null es la última.
  int? _selected;
  bool _showAll = false;
  bool _validationOffered = false;

  @override
  void initState() {
    super.initState();
    _offerValidation();
  }

  @override
  void didUpdateWidget(_Body old) {
    super.didUpdateWidget(old);
    // El aviso puede abrir el servicio antes de que se genere el cobro.
    _offerValidation();
  }

  /// Una sola vez por apertura; «Validar el cobro» la vuelve a abrir.
  void _offerValidation() {
    if (_validationOffered || widget.status.stage != ServiceStage.toValidate) return;
    _validationOffered = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) _validate();
    });
  }

  void _validate() {
    final charge = widget.status.toValidate;
    if (charge != null) showServiceValidationSheet(context, widget.status, charge);
  }

  Widget _headerCard(String Function(num) money) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final s = widget.status;
    final expected = s.expectedAmount;
    String title;
    String? detail;
    Widget? button;
    String? footnote;

    switch (s.stage) {
      case ServiceStage.overdue:
      case ServiceStage.toPay:
        title = dueLabel(s);
        detail = '${formatWeekdayDate(s.dueDate!)}'
            '${expected == null ? '' : ' · cerca de ${money(expected)}'}';
        button = FilledButton(
          onPressed: () => showServicePaymentSheet(context, s),
          child: const Text('Registrar pago'),
        );
        final next = s.autoPayment?.nextRunDate;
        if (s.isLinked && next != null) {
          title = '${capitalizeFirst(monthName(s.dueDate!))} está sin pagar';
          detail = 'No se hizo el cobro del ${formatDayOfMonth(s.dueDate!)}';
          footnote =
              'El próximo cobro automático sigue siendo el ${formatDayOfMonth(next)}.';
        }
      case ServiceStage.autoCharge:
        title = dueLabel(s);
        detail = '${formatWeekdayDate(s.dueDate!)}'
            '${expected == null ? '' : ' · ${money(expected)}'}';
      case ServiceStage.paid:
        final period = s.paidThisMonth.first.serviceDueDate!;
        title = '${capitalizeFirst(monthName(period))} está pagado';
        detail = 'El próximo ${s.isLinked ? 'cobro es' : 'vence'} el '
            '${formatDayOfMonth(s.dueDate!)}';
      case ServiceStage.toComplete:
        title = 'Sin fecha de pago';
        button = FilledButton(onPressed: widget.onEdit, child: const Text('Completar'));
      case ServiceStage.toValidate:
        final charge = s.toValidate!;
        title = 'Valida si se hizo el pago';
        final date = charge.date.toLocal();
        final when = switch (daysBetween(date, s.today)) {
          0 => 'hoy, ${formatDayOfMonth(date)}',
          1 => 'ayer, ${formatDayOfMonth(date)}',
          _ => 'el ${formatDayOfMonth(date)}',
        };
        detail = 'Se registró $when · ${money(charge.amount)}';
        button = FilledButton(onPressed: _validate, child: const Text('Validar el cobro'));
      case ServiceStage.paused:
        title = 'En pausa';
        detail = 'No avisa ni cuenta por pagar';
    }

    return InsetGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ServiceIcon(
                    kind: s.service.kind,
                    danger: s.stage == ServiceStage.overdue,
                    size: 44,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: t.titleMedium?.copyWith(
                            color: s.stage == ServiceStage.overdue ? c.danger : null,
                          ),
                        ),
                        if (detail != null)
                          Text(detail, style: t.bodySmall?.copyWith(color: c.textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
              if (button != null) ...[const SizedBox(height: 12), button],
              if (footnote != null) ...[
                const SizedBox(height: 8),
                Text(footnote, style: t.bodySmall?.copyWith(color: c.textMuted)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _history(String Function(num) money) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final history = ServiceHistory.of(widget.status.payments, widget.status.service.frequency);
    final muted = t.bodySmall?.copyWith(color: c.textMuted);

    Widget message(String title, String detail) => InsetGroup(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: t.titleSmall),
                  const SizedBox(height: 4),
                  Text(detail, style: muted),
                ],
              ),
            ),
          ],
        );

    if (history.isEmpty) {
      return [
        message(
          'Todavía no hay pagos',
          'Cuando registres el primero, aquí verás una barra por cada período y si pagas '
              'más o menos que antes.',
        ),
      ];
    }
    if (!history.canCompare && history.periods.last.payments.length == 1) {
      return [message('Este es tu primer pago', 'Con el segundo te decimos si subió o bajó')];
    }

    final last = history.periods.length - 1;
    final selected = (_selected ?? last).clamp(0, last);
    final trend = history.trendOf(selected);
    final notes = [if (history.gapNote != null) history.gapNote!, ...history.repeatedNotes];
    return [
      const _Title('¿SUBIÓ O BAJÓ?'),
      InsetGroup(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (trend != null) ...[
                      Builder(
                        builder: (context) {
                          final (icon, color) = trendStyle(context, trend);
                          return Icon(icon, color: color);
                        },
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(history.headline(selected, money: money), style: t.titleSmall),
                          if (history.canCompare)
                            Text(history.averageLine(selected, money: money), style: muted),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ServiceHistoryChart(
                  history: history,
                  selected: selected,
                  onSelected: (i) => setState(() => _selected = i),
                  money: money,
                ),
                for (final note in notes)
                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(note, style: muted)),
              ],
            ),
          ),
        ],
      ),
    ];
  }

  Future<void> _deletePayment(Expense payment) async {
    if (!await confirmDeletePayment(context) || !mounted) return;
    final container = ProviderScope.containerOf(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(servicePaymentRepositoryProvider).deletePayment(payment);
      afterServiceWrite(container);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.deletePayment');
      messenger.showSnackBar(
        const SnackBar(content: Text('No se pudo eliminar. Intenta de nuevo.')),
      );
    }
  }

  Future<void> _editPayment(Expense payment) async {
    final container = ProviderScope.containerOf(context);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ExpenseFormScreen(edit: payment)),
    );
    refreshServices(container.invalidate);
  }

  Widget _paymentRow(Expense p, String Function(num) money, ExpensePaymentDisplay? accounts) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final month = capitalizeFirst(monthName(p.serviceDueDate!));
    final account = p.paymentType == 'credit_card'
        ? accounts?.cardAliases[p.paymentRef]
        : accounts?.methodNames[p.paymentRef];
    final line = p.isUnconfirmedServiceCharge
        ? 'Por validar${account == null ? '' : ' · $account'}'
        : '${widget.status.isLinked ? 'Cobrado' : 'Pagado'} el ${formatShortDay(p.date)}'
            '${account == null ? '' : ' · $account'}';
    final amount = Text(money(p.amount), style: t.titleSmall);
    final large = isLargeText(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(month, style: t.titleSmall),
                Text(line, style: t.bodySmall?.copyWith(color: c.textMuted)),
                if (large) amount,
              ],
            ),
          ),
          if (!large) amount,
          RowActionsButton(
            title: 'Pago de $month',
            actions: [
              RowAction(
                label: 'Editar',
                icon: CupertinoIcons.pencil,
                onSelected: () => _editPayment(p),
              ),
              RowAction(
                label: 'Eliminar',
                icon: CupertinoIcons.trash,
                destructive: true,
                onSelected: () => _deletePayment(p),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Con los tres últimos pagos iguales, lo dice con el valor.
  String _linkHint(String Function(num) money) {
    final last = widget.status.payments.take(3).toList();
    if (last.length < 3 || last.any((p) => p.amount != last.first.amount)) {
      return LinkHintCard.generic;
    }
    return 'Tus últimos 3 pagos fueron de ${money(last.first.amount)}. Si se cobra solo, '
        'vincúlalo con un auto-pago y se registra solo.';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final money = watchMoney(ref);
    final s = widget.status;
    final service = s.service;
    final accounts = ref.watch(expensePaymentDisplayProvider).valueOrNull;
    final payments = s.payments;
    final usual = watchAccountChoices(ref).where((o) => o.id == service.paymentRef);

    Widget data(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(label, style: t.bodyMedium),
                Text(value, style: t.bodyMedium?.copyWith(color: c.textMuted)),
              ],
            ),
          ),
        );

    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 32),
      children: [
        _headerCard(money),
        ..._history(money),
        if (payments.isNotEmpty) ...[
          const _Title('PAGOS'),
          InsetGroup(
            children: [
              for (final p in _showAll ? payments : payments.take(_shownPayments))
                _paymentRow(p, money, accounts),
              if (!_showAll && payments.length > _shownPayments)
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => setState(() => _showAll = true),
                  child: Text('Ver los ${payments.length} pagos'),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Text(
              'Cada pago es también un egreso. Si lo editas o lo eliminas aquí, cambia en Egresos.',
              style: t.bodySmall?.copyWith(color: c.textMuted),
            ),
          ),
        ],
        if (s.isLinked && s.autoPayment != null)
          LinkedPaymentSection(status: s)
        else ...[
          LinkHintCard(
            text: _linkHint(money),
            onLink: () => startServiceLink(
              context,
              ProviderScope.containerOf(context),
              service,
            ),
          ),
        const _Title('DATOS'),
        InsetGroup(
          children: [
            data('Se paga', serviceFrequencyLabels[service.frequency]!),
            data('Lo pagas con', usual.isEmpty ? 'Sin elegir' : usual.first.label),
            data('Recordatorio', service.remindersEnabled ? '3 días antes y ese día' : 'Apagado'),
          ],
        ),
        ],
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Semantics(
          header: true,
          child: Text(
            text,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: context.colors.textMuted,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
      );
}
