import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/household_services/household_services_screen.dart';
import 'package:perfinance/features/household_services/service_detail_screen.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/features/household_services/widgets/service_ui.dart';

/// Avisos de Mes: servicios vencidos y los que vencen hoy o mañana, y el
/// resumen del mes. Los pagos ya cuentan como egresos: aquí no se suman.
class ServicesSection extends ConsumerWidget {
  const ServicesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = ref.watch(servicesMonthProvider);
    return month.when(
      skipLoadingOnReload: true,
      loading: () => const SizedBox.shrink(),
      error: (_, __) => TextButton(
        onPressed: () => refreshServices(ref.invalidate),
        child: const Text('No pudimos cargar tus servicios. Reintentar'),
      ),
      data: (data) => _content(context, ref, data),
    );
  }

  Widget _content(BuildContext context, WidgetRef ref, ServicesMonth month) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final money = watchMoney(ref);
    final today = ref.watch(todayProvider);
    final notices = [
      ...month.overdue,
      ...month.upcoming.where((s) =>
          s.stage == ServiceStage.toPay && daysBetween(today, s.dueDate!) <= 1),
    ];
    final pending = month.pending.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final s in notices)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _notice(context, s, money),
          ),
        if (month.count > 0) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 28, 4, 8),
            child: Semantics(
              header: true,
              child: Text(
                'SERVICIOS DEL HOGAR',
                style: t.labelMedium?.copyWith(
                    color: c.textMuted, letterSpacing: 0.8, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          Material(
            color: c.surface,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const HouseholdServicesScreen(),
              )),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('${month.paidCount} de ${month.count} pagados', style: t.titleSmall),
                    if (pending > 0) ...[
                      const SizedBox(height: 8),
                      Text('Por pagar en ${monthName(today)}', style: t.bodyMedium),
                      Text('$pending ${pending == 1 ? 'servicio' : 'servicios'}, aproximado',
                          style: t.bodySmall?.copyWith(color: c.textMuted)),
                      Text(money(month.pendingAmount), style: t.titleMedium),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _notice(BuildContext context, ServiceStatus s, String Function(num) money) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final label = dueLabel(s);
    final expected = s.expectedAmount;
    return Material(
      color: c.warningSoft,
      borderRadius: BorderRadius.circular(12),
      child: ListTile(
        leading: Icon(CupertinoIcons.exclamationmark_triangle, color: c.warning, size: 20),
        title: Text(
          '${s.service.name} ${label[0].toLowerCase()}${label.substring(1)}',
          style: t.bodyMedium?.copyWith(color: c.ink, fontWeight: FontWeight.w600),
        ),
        subtitle: expected == null
            ? null
            : Text('Cerca de ${money(expected)}',
                style: t.bodySmall?.copyWith(color: c.warning)),
        trailing: Icon(CupertinoIcons.chevron_right, color: c.warning),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ServiceDetailScreen(serviceId: s.service.id),
        )),
      ),
    );
  }
}
