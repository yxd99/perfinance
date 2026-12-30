import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/data/repositories/service_payment_repository.dart';

import 'household_services_provider.dart';
import 'service_kind.dart';
import 'service_status.dart';
import 'widgets/service_ui.dart';

/// Pregunta antes de eliminar un servicio. Devuelve si también se elimina su
/// auto-pago, o null si cancelan.
Future<bool?> askDeleteService(
  BuildContext context,
  ServiceStatus? status, {
  required String name,
}) async {
  final auto = status?.autoPayment;
  if (auto == null) {
    return await confirmDeleteService(context, name) ? false : null;
  }
  final money = watchMoneyOf(ProviderScope.containerOf(context));
  final every = serviceFrequencyLabels[auto.frequency]?.toLowerCase() ?? '';
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text('¿Eliminar $name?'),
      content: Text('Tiene un auto-pago de ${money(auto.amount)} $every. '
          'Los pagos que ya se registraron se quedan en Egresos.'),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: ctx.colors.danger),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar servicio y auto-pago'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Eliminar solo el servicio'),
        ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
      ],
    ),
  );
}

Future<void> showServiceUnlinkSheet(BuildContext context, ServiceStatus status) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _UnlinkSheet(status: status),
    );

class _UnlinkSheet extends ConsumerStatefulWidget {
  const _UnlinkSheet({required this.status});
  final ServiceStatus status;

  @override
  ConsumerState<_UnlinkSheet> createState() => _UnlinkSheetState();
}

class _UnlinkSheetState extends ConsumerState<_UnlinkSheet> {
  bool _delete = true;
  bool _saving = false;

  Future<void> _unlink() async {
    if (_saving) return;
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final route = ModalRoute.of(context);
    final container = ProviderScope.containerOf(context);
    try {
      await ref
          .read(servicePaymentRepositoryProvider)
          .unlink(widget.status.service, deleteAutomaticPayment: _delete);
      afterServiceWrite(container);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.unlink');
      messenger.showSnackBar(const SnackBar(
          content: Text('No pudimos desvincular. Intenta de nuevo.')));
      if (mounted) setState(() => _saving = false);
      return;
    }
    if (route?.isCurrent == true) navigator.pop();
  }

  Widget _option(bool value, String title, String detail) => ListTile(
        contentPadding: EdgeInsets.zero,
        selected: _delete == value,
        leading: Icon(_delete == value
            ? Icons.radio_button_checked
            : Icons.radio_button_unchecked),
        title: Text(title),
        subtitle: Text(detail),
        onTap: _saving ? null : () => setState(() => _delete = value),
      );

  @override
  Widget build(BuildContext context) {
    final money = watchMoney(ref);
    final name = widget.status.service.name;
    final auto = widget.status.autoPayment;
    final from = auto?.nextRunDate ?? widget.status.today;

    return PopScope(
      canPop: !_saving,
      child: SafeArea(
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
                  Text('Desvincular $name', style: Theme.of(context).textTheme.titleMedium),
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                ],
              ),
              Text('¿Qué hacemos con el auto-pago de ${money(auto?.amount ?? 0)}?'),
              _option(true, 'Eliminar el auto-pago',
                  'Desde el ${formatDayOfMonth(from)} registras tú cada pago de $name.'),
              _option(false, 'Conservarlo aparte',
                  'Se sigue registrando solo, sin relación con $name. Si también lo pagas en el servicio, el gasto queda dos veces.'),
              Text('Los pagos anteriores se quedan en $name y en Egresos.',
                  style: TextStyle(color: context.colors.textMuted, fontSize: 13)),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _saving ? null : _unlink,
                child: const Text('Desvincular'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
