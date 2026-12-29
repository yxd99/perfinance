import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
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

/// Hoja "Vincular con Auto-pagos" y el camino que elijan.
Future<void> startServiceLink(
  BuildContext context,
  ProviderContainer container,
  HouseholdService service,
) async {
  final navigator = Navigator.of(context);
  final List<AutomaticPayment> free;
  try {
    free = unlinkedAutomaticPayments(
      await container.read(automaticPaymentsListProvider.future),
      await container.read(householdServicesListProvider.future),
    );
  } catch (e, st) {
    ErrorReporter.capture(e, st, operation: 'services.link_options');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No pudimos cargar tus auto-pagos. Intenta de nuevo.')));
    }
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
