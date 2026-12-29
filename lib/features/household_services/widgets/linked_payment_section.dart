import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';

import '../../automatic_payments/automatic_payment_form_screen.dart';
import '../../more/more_screen.dart';
import '../household_services_provider.dart';
import '../service_kind.dart';
import '../service_link_sheet.dart';
import '../service_status.dart';
import '../service_unlink_sheet.dart';
import 'service_ui.dart';

/// Invitación a vincular con Auto-pagos.
class LinkHintCard extends StatelessWidget {
  const LinkHintCard({super.key, required this.text, required this.onLink});

  static const generic =
      'Si se cobra solo y siempre por el mismo valor, vincúlalo con un auto-pago: '
      'se registra solo y después te preguntamos si se hizo el pago.';

  final String text;
  final VoidCallback? onLink;

  @override
  Widget build(BuildContext context) => InsetGroup(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(text,
                    style: TextStyle(color: context.colors.textMuted, fontSize: 13)),
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: onLink,
                  child: const Text('Vincular con Auto-pagos', textAlign: TextAlign.center),
                ),
              ],
            ),
          ),
        ],
      );
}

/// «AUTO-PAGO VINCULADO» en el detalle del servicio.
class LinkedPaymentSection extends ConsumerStatefulWidget {
  const LinkedPaymentSection({super.key, required this.status});
  final ServiceStatus status;

  @override
  ConsumerState<LinkedPaymentSection> createState() => _LinkedPaymentSectionState();
}

class _LinkedPaymentSectionState extends ConsumerState<LinkedPaymentSection> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setValidation(bool value) => _run(() async {
        final container = ProviderScope.containerOf(context);
        final messenger = ScaffoldMessenger.of(context);
        try {
          await ref
              .read(householdServiceRepositoryProvider)
              .update(widget.status.service.copyWith(validationEnabled: value));
          afterServiceWrite(container);
        } catch (e, st) {
          ErrorReporter.capture(e, st, operation: 'services.validation_setting');
          messenger.showSnackBar(const SnackBar(
              content: Text('No pudimos guardar el cambio. Intenta de nuevo.')));
        }
      });

  Future<void> _editAuto() async {
    final container = ProviderScope.containerOf(context);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AutomaticPaymentFormScreen(edit: widget.status.autoPayment),
    ));
    refreshServices(container.invalidate);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.status;
    final auto = s.autoPayment!;
    final money = watchMoney(ref);
    final account = watchAccountChoices(ref).where((a) => a.id == auto.paymentRef).firstOrNull;
    final previous =
        ref.watch(previousPaymentsProvider((s.service.id, auto.id))).valueOrNull ?? const [];
    final every = serviceFrequencyLabels[auto.frequency]?.toLowerCase() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Semantics(
            header: true,
            child: Text('AUTO-PAGO VINCULADO',
                style: Theme.of(context)
                    .textTheme
                    .labelMedium
                    ?.copyWith(color: context.colors.textMuted)),
          ),
        ),
        InsetGroup(
          children: [
            ListTile(
              title: Text('${money(auto.amount)} $every, el día ${auto.paymentDayOfMonth}'),
              subtitle: Text([
                if (account != null) account.label,
                'Cambia aquí el valor, la fecha o la tarjeta',
              ].join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: _editAuto,
            ),
            SwitchListTile.adaptive(
              title: const Text('Preguntarme si se hizo el pago'),
              subtitle: const Text('Al día siguiente del cobro'),
              value: s.service.validationEnabled,
              onChanged: _busy ? null : _setValidation,
            ),
            if (previous.isNotEmpty)
              ListTile(
                title: const Text('Traer pagos anteriores'),
                enabled: !_busy,
                onTap: () => _run(() => bringPreviousPaymentsNow(
                      ProviderScope.containerOf(context),
                      ScaffoldMessenger.of(context),
                      s.service,
                      auto,
                    )),
              ),
            ListTile(
              title: Text('Desvincular', style: TextStyle(color: context.colors.danger)),
              onTap: () => showServiceUnlinkSheet(context, s),
            ),
          ],
        ),
      ],
    );
  }
}
