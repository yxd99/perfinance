import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/repositories/service_payment_repository.dart';
import 'package:perfinance/services/connectivity_sync.dart';
import 'package:perfinance/services/sync_service.dart';

import '../automatic_payments/automatic_payment_form_screen.dart';
import '../automatic_payments/automatic_payments_provider.dart';
import 'household_services_provider.dart';
import 'previous_payments.dart';
import 'service_link_screen.dart';
import 'service_payment_sheet.dart';
import 'service_status.dart';

const _offlineMessage =
    'Auto-pago vinculado. Sin conexión no pudimos traer sus pagos anteriores.';

/// Auto-pagos activos o en pausa que ningún servicio usa.
List<AutomaticPayment> unlinkedAutomaticPayments(
  List<AutomaticPayment> autos,
  List<HouseholdService> services,
) {
  final taken = {for (final s in services) s.automaticPaymentId};
  return [
    for (final a in autos)
      if ((a.status == 'active' || a.status == 'paused') && !taken.contains(a.id)) a,
  ];
}

/// Vincula y, si lo piden, trae los pagos anteriores. El vínculo se guarda
/// primero y funciona sin conexión. Devuelve false si no quedó vinculado.
Future<bool> linkService(
  ProviderContainer container,
  ScaffoldMessengerState messenger, {
  required HouseholdService service,
  required AutomaticPayment auto,
  required bool validationEnabled,
  bool isNew = false,
  bool bringPrevious = false,
}) async {
  try {
    final linked = await container.read(servicePaymentRepositoryProvider).link(
          service,
          auto,
          isNew: isNew,
          validationEnabled: validationEnabled,
        );
    if (!linked) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Otro servicio ya usa este auto-pago.')));
      return false;
    }
  } catch (e, st) {
    ErrorReporter.capture(e, st, operation: 'services.link');
    messenger.showSnackBar(const SnackBar(
        content: Text('No pudimos vincular el auto-pago. Intenta de nuevo.')));
    return false;
  }
  afterServiceWrite(container);
  if (bringPrevious) {
    await bringPreviousPaymentsNow(container, messenger, service, auto);
  }
  return true;
}

Future<void> bringPreviousPaymentsNow(
  ProviderContainer container,
  ScaffoldMessengerState messenger,
  HouseholdService service,
  AutomaticPayment auto,
) async {
  try {
    final sync = container.read(syncServiceProvider);
    final repo = container.read(servicePaymentRepositoryProvider);
    final brought = await syncThenBring(
      isOnline: () => container.refresh(isOnlineProvider.future),
      sync: () => sync.syncNow(silent: true),
      bring: () => repo.bringPreviousPayments(service, auto),
      push: sync.pushPendingIfOnline,
    );
    if (brought == null) {
      messenger.showSnackBar(const SnackBar(content: Text(_offlineMessage)));
    }
  } catch (e, st) {
    ErrorReporter.capture(e, st, operation: 'services.bring_previous');
    messenger.showSnackBar(const SnackBar(
        content: Text('No pudimos traer los pagos anteriores. Intenta de nuevo.')));
  }
  refreshServices(container.invalidate);
}

enum _LinkChoice { create, existing }

void _showLoadError(BuildContext context) =>
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No pudimos cargar tus auto-pagos. Intenta de nuevo.')));

enum _OverdueChoice { register, skip }

/// Al vincular, la fecha pasa a ser la del auto-pago y un periodo vencido dejaría
/// de verse. Antes se ofrece registrarlo. Devuelve el servicio como quedó, o
/// null si la persona no quiere seguir.
Future<HouseholdService?> _settleOverdue(
  BuildContext context,
  ProviderContainer container,
  HouseholdService service,
) async {
  DateTime? asked;
  while (true) {
    final ServiceStatus? status;
    try {
      status = await container.read(serviceStatusProvider(service.id).future);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.link_overdue');
      if (context.mounted) _showLoadError(context);
      return null;
    }
    if (!context.mounted) return null;
    if (status == null || !status.hasOverduePeriod) return status?.service ?? service;
    final due = status.dueDate!;
    // Sigue vencido el mismo periodo: cerró la hoja sin registrar.
    if (due == asked) return null;
    asked = due;

    final choice = await showDialog<_OverdueChoice>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Hay un pago pendiente'),
        content: Text('El pago de ${status!.service.name} del ${formatDayOfMonth(due)} no está '
            'registrado. Si continúas, el servicio toma la fecha del auto-pago y ese pago '
            'deja de aparecer como pendiente.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, _OverdueChoice.register),
            child: const Text('Registrar el pago'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _OverdueChoice.skip),
            child: const Text('Continuar sin registrar'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        ],
      ),
    );
    if (choice == null || !context.mounted) return null;
    if (choice == _OverdueChoice.skip) return status.service;
    await showServicePaymentSheet(context, status);
    if (!context.mounted) return null;
  }
}

/// Hoja "Vincular con Auto-pagos" y el camino que elijan.
Future<void> startServiceLink(
  BuildContext context,
  ProviderContainer container,
  HouseholdService service,
) async {
  final navigator = Navigator.of(context);
  final ready = await _settleOverdue(context, container, service);
  if (ready == null || !context.mounted) return;
  service = ready;

  final List<AutomaticPayment> free;
  try {
    free = unlinkedAutomaticPayments(
      await container.read(automaticPaymentsListProvider.future),
      await container.read(householdServicesListProvider.future),
    );
  } catch (e, st) {
    ErrorReporter.capture(e, st, operation: 'services.link_options');
    if (context.mounted) _showLoadError(context);
    return;
  }
  if (!context.mounted) return;

  final choice = await showModalBottomSheet<_LinkChoice>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _LinkSheet(name: service.name, free: free.length),
  );
  if (choice == null || !navigator.mounted) return;
  navigator.push(MaterialPageRoute<void>(
    builder: (_) => choice == _LinkChoice.create
        ? AutomaticPaymentFormScreen(forService: service)
        : ExistingAutoScreen(service: service),
  ));
}

class _LinkSheet extends StatelessWidget {
  const _LinkSheet({required this.name, required this.free});
  final String name;
  final int free;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Vincular con Auto-pagos',
                    style: Theme.of(context).textTheme.titleMedium),
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar')),
              ],
            ),
            Text(
              '$name sigue en Servicios del hogar. El auto-pago lo registra en Egresos en cada período.',
              style: TextStyle(color: c.textMuted),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Crear un auto-pago nuevo'),
              subtitle: Text('Con los datos que ya tiene $name'),
              onTap: () => Navigator.pop(context, _LinkChoice.create),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: free > 0,
              title: const Text('Usar uno que ya tienes'),
              subtitle: Text(switch (free) {
                0 => 'No tienes auto-pagos sin vincular',
                1 => '1 auto-pago sin vincular',
                _ => '$free auto-pagos sin vincular',
              }),
              onTap: () => Navigator.pop(context, _LinkChoice.existing),
            ),
          ],
        ),
      ),
    );
  }
}
