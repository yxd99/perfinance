import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/repositories/service_payment_repository.dart';

import 'household_services_provider.dart';
import 'service_status.dart';
import 'widgets/service_ui.dart';

enum _Answer { confirmed, otherValue, discarded }

const _failed = 'No pudimos guardar tu respuesta. Intenta de nuevo.';

/// Pregunta si el cobro automático se hizo y aplica la respuesta.
Future<void> showServiceValidationSheet(
  BuildContext context,
  ServiceStatus status,
  Expense charge,
) async {
  // Se toman antes: el aviso y "Deshacer" sirven aunque la pantalla se cierre.
  final container = ProviderScope.containerOf(context);
  final messenger = ScaffoldMessenger.of(context);
  final money = watchMoneyOf(container);

  final answer = await showModalBottomSheet<(_Answer, ChargeUndo?)>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ValidationSheet(status: status, charge: charge),
  );
  if (answer == null) return;

  switch (answer.$1) {
    case _Answer.confirmed:
      break;
    case _Answer.otherValue:
      if (!context.mounted) return;
      final amount = await showDialog<double>(
        context: context,
        builder: (_) => _OtherValueDialog(status: status, charge: charge),
      );
      if (amount != null) {
        messenger.showSnackBar(
            SnackBar(content: Text('Pago validado por ${money(amount)}.')));
      }
    case _Answer.discarded:
      final undo = answer.$2;
      if (undo == null) return;
      messenger.showSnackBar(SnackBar(
        persist: false,
        content: Text('Quitamos el egreso de ${money(charge.amount)}'),
        action: SnackBarAction(
          label: 'Deshacer',
          onPressed: () async {
            try {
              await container.read(servicePaymentRepositoryProvider).undoDiscard(undo);
              afterServiceWrite(container);
            } catch (e, st) {
              ErrorReporter.capture(e, st, operation: 'services.undo_discard');
              messenger.showSnackBar(const SnackBar(
                  content: Text('No pudimos deshacer. Intenta de nuevo.')));
            }
          },
        ),
      ));
  }
}

class _ValidationSheet extends ConsumerStatefulWidget {
  const _ValidationSheet({required this.status, required this.charge});
  final ServiceStatus status;
  final Expense charge;

  @override
  ConsumerState<_ValidationSheet> createState() => _ValidationSheetState();
}

class _ValidationSheetState extends ConsumerState<_ValidationSheet> {
  bool _saving = false;

  Future<void> _answer(_Answer answer) async {
    if (_saving) return;
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final container = ProviderScope.containerOf(context);
    final repo = ref.read(servicePaymentRepositoryProvider);
    ChargeUndo? undo;
    try {
      if (answer == _Answer.confirmed) {
        await repo.confirmCharge(widget.charge);
      } else {
        undo = await repo.discardCharge(widget.charge);
      }
      afterServiceWrite(container);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.validate');
      messenger.showSnackBar(const SnackBar(content: Text(_failed)));
      if (mounted) setState(() => _saving = false);
      return;
    }
    if (mounted) navigator.pop((answer, undo));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final money = watchMoney(ref);
    final charge = widget.charge;
    final account = watchAccountChoices(ref)
        .where((a) => a.id == charge.paymentRef)
        .firstOrNull;

    return PopScope(
      canPop: !_saving,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('¿Se hizo el pago de ${widget.status.service.name}?',
                  style: Theme.of(context).textTheme.titleMedium),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  child: const Text('Ahora no'),
                ),
              ),
              Text('Revisa tu banco o tu tarjeta. Ya está en Egresos con estos datos.',
                  style: TextStyle(color: c.textMuted)),
              const SizedBox(height: 12),
              if (account != null) Text(account.label),
              Text(formatWeekdayDate(charge.date.toLocal())),
              Text(money(charge.amount),
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving ? null : () => _answer(_Answer.confirmed),
                child: const Text('Sí, se cobró'),
              ),
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () => Navigator.pop(context, (_Answer.otherValue, null)),
                child: const Text('Fue otro valor'),
              ),
              TextButton(
                onPressed: _saving ? null : () => _answer(_Answer.discarded),
                style: TextButton.styleFrom(foregroundColor: c.danger),
                child: const Text('No se cobró'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OtherValueDialog extends ConsumerStatefulWidget {
  const _OtherValueDialog({required this.status, required this.charge});
  final ServiceStatus status;
  final Expense charge;

  @override
  ConsumerState<_OtherValueDialog> createState() => _OtherValueDialogState();
}

class _OtherValueDialogState extends ConsumerState<_OtherValueDialog> {
  final _controller = TextEditingController();
  bool _useFromNowOn = true;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = parseCurrency(_controller.text);
    if (_saving || amount == null || amount <= 0) return;
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final route = ModalRoute.of(context);
    final container = ProviderScope.containerOf(context);
    try {
      await ref.read(servicePaymentRepositoryProvider).confirmCharge(
            widget.charge,
            amount: amount,
            updateAutomaticPayment: widget.status.isLinked && _useFromNowOn,
          );
      afterServiceWrite(container);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.validate');
      messenger.showSnackBar(const SnackBar(content: Text(_failed)));
      if (mounted) setState(() => _saving = false);
      return;
    }
    if (route?.isCurrent == true) navigator.pop(amount);
  }

  @override
  Widget build(BuildContext context) {
    final money = watchMoney(ref);
    final charge = widget.charge;
    final date = charge.date.toLocal();
    final amount = parseCurrency(_controller.text);
    final diff = amount == null ? 0 : amount - charge.amount;
    final next = nextDueDateAfter(
        widget.status.service, charge.serviceDueDate ?? date);

    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('¿Cuánto te cobraron?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Corregimos el egreso del ${formatDayOfMonth(date)}. No se crea otro.'),
            CurrencyTextField(
              controller: _controller,
              decoration: const InputDecoration(prefixText: r'$ '),
              onChanged: (_) => setState(() {}),
            ),
            if (diff != 0)
              Text('${money(diff.abs())} ${diff > 0 ? 'más' : 'menos'} de lo registrado'),
            if (widget.status.isLinked)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text('Usar este valor desde ${monthName(next)}'),
                subtitle: const Text('También cambia en Auto-pagos'),
                value: _useFromNowOn,
                onChanged: _saving ? null : (v) => setState(() => _useFromNowOn = v),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: _saving ? null : _save,
            child: const Text('Guardar valor'),
          ),
        ],
      ),
    );
  }
}
