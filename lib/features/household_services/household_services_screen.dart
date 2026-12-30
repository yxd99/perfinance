import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/utils/user_friendly_errors.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/widgets/app_error_state.dart';
import 'package:perfinance/core/widgets/inset_add_row.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/household_services/service_detail_screen.dart';
import 'package:perfinance/features/household_services/service_form_screen.dart';
import 'package:perfinance/features/household_services/service_payment_sheet.dart';
import 'package:perfinance/features/household_services/service_reminders_screen.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/features/household_services/widgets/service_ui.dart';
import 'package:perfinance/features/more/more_screen.dart' show InsetGroup;

/// Lista de servicios del mes, agrupada por lo que falta hacer con cada uno.
class HouseholdServicesScreen extends ConsumerWidget {
  const HouseholdServicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(servicesMonthProvider).when(
          skipLoadingOnReload: true,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, st) => AppErrorState(
            message: UserFriendlyErrors.fromAsyncError(e),
            onRetry: () => refreshServices(ref.invalidate),
          ),
          data: (month) => month.all.isEmpty ? const _Empty() : _List(month: month),
        );
  }
}

void _push(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

/// Acceso a los recordatorios, arriba a la derecha de la lista.
class _Bell extends StatelessWidget {
  const _Bell();

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 8),
          child: IconButton(
            tooltip: 'Recordatorios',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: const Icon(CupertinoIcons.bell),
            onPressed: () => _push(context, const ServiceRemindersScreen()),
          ),
        ),
      );
}

class _Empty extends ConsumerWidget {
  const _Empty();

  Future<void> _restore(WidgetRef ref) async {
    final container = ProviderScope.containerOf(ref.context);
    try {
      final user = await ref.read(authStateProvider.future);
      if (user == null) return;
      await ref.read(householdServiceRepositoryProvider).restoreBasics(user.id);
      afterServiceWrite(container);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.restoreBasics');
      if (ref.context.mounted) {
        ScaffoldMessenger.of(ref.context).showSnackBar(
          const SnackBar(content: Text('No se pudieron agregar. Intenta de nuevo.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final body = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            Icon(CupertinoIcons.house, size: 48, color: c.textMuted),
            const SizedBox(height: 16),
            Text('No tienes servicios', style: t.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              'Agrega lo que pagas en casa: energía, agua, gas, internet, arriendo o administración.',
              style: t.bodyMedium?.copyWith(color: c.textMuted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => _push(context, const ServiceFormScreen()),
              child: const Text('Agregar servicio'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => _restore(ref),
              child: const Text('Volver a poner los básicos'),
            ),
          ],
        ),
      ),
    );
    return Column(children: [const _Bell(), Expanded(child: body)]);
  }
}

class _List extends ConsumerWidget {
  const _List({required this.month});

  final ServicesMonth month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final money = watchMoney(ref);
    final today = ref.watch(todayProvider);
    final firstTime =
        month.all.every((s) => s.stage == ServiceStage.toComplete && s.payments.isEmpty);
    final paid = month.paid;
    final sections = [
      ('VENCIDO', month.overdue),
      ('POR VALIDAR', month.toValidate),
      ('POR PAGAR', month.upcoming),
      ('POR COMPLETAR', month.toComplete),
      ('EN PAUSA', month.paused),
    ];

    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 32),
      children: [
        const _Bell(),
        if (firstTime)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Text(
              'Ya dejamos los servicios más comunes. Ponles fecha de pago para que te avisemos, '
              'y elimina los que no uses.',
              style: t.bodyMedium?.copyWith(color: c.textMuted),
            ),
          ),
        if (month.count > 0) _Header(month: month, today: today),
        for (final (title, items) in sections)
          if (items.isNotEmpty) ...[
            _SectionTitle(title),
            InsetGroup(children: [for (final s in items) _ServiceRow(status: s)]),
          ],
        if (paid.isNotEmpty) ...[
          _SectionTitle(
            'PAGADOS EN ${monthName(today).toUpperCase()}',
            trailing: money(month.paidAmount),
          ),
          InsetGroup(children: [for (final s in paid) _ServiceRow(status: s, asPaid: true)]),
        ],
        InsetGroup(
          children: [
            InsetAddRow(
              label: 'Agregar servicio',
              onTap: () => _push(context, const ServiceFormScreen()),
            ),
          ],
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(
          color: context.colors.textMuted,
          letterSpacing: 0.8,
          fontWeight: FontWeight.w600,
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Semantics(
        header: true,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          children: [
            Text(title, style: style),
            if (trailing != null) Text(trailing!, style: style),
          ],
        ),
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({required this.month, required this.today});

  final ServicesMonth month;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final money = watchMoney(ref);

    Widget figure(String label, double value) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: t.bodySmall?.copyWith(color: c.textMuted)),
            Text(money(value), style: t.titleMedium),
          ],
        );

    return InsetGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(capitalizeFirst('${monthName(today)} ${today.year}'),
                  style: t.bodySmall?.copyWith(color: c.textMuted)),
              Text('${month.paidCount} de ${month.count} pagados', style: t.titleLarge),
              const SizedBox(height: 8),
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: month.paidCount / month.count,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 24,
                runSpacing: 8,
                children: [
                  figure('Pagado', month.paidAmount),
                  if (month.pendingAmount > 0) figure('Por pagar, aproximado', month.pendingAmount),
                  if (month.toValidateAmount > 0) figure('Por validar', month.toValidateAmount),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ServiceRow extends ConsumerWidget {
  const _ServiceRow({required this.status, this.asPaid = false});

  final ServiceStatus status;
  final bool asPaid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final money = watchMoney(ref);
    final s = status;
    final service = s.service;
    final expected = s.expectedAmount;
    final about = expected == null ? null : 'Cerca de ${money(expected)}';

    var lines = <(String, Color)>[];
    String? amount;
    String? action;
    VoidCallback onAction = () {};
    void open() => _push(context, ServiceDetailScreen(serviceId: service.id));
    void edit() => _push(context, ServiceFormScreen(edit: service));
    VoidCallback onTap = open;
    var icon = false;

    if (asPaid) {
      final paid = s.paidThisMonth;
      final last = paid.map((p) => p.date).reduce((a, b) => a.isAfter(b) ? a : b);
      lines = [('Pagado ${pastDayLabel(last, s.today)}', c.positive)];
      amount = money(paid.fold<double>(0, (sum, p) => sum + p.amount));
    } else {
      switch (s.stage) {
        case ServiceStage.overdue:
        case ServiceStage.toPay:
          final later = s.dueDate!.isAfter(DateTime(s.today.year, s.today.month + 1, 0));
          lines = [
            if (s.stage == ServiceStage.overdue)
              (dueLabel(s), c.danger)
            else if (later)
              ('Vence el ${formatDayOfMonth(s.dueDate!)}', c.textMuted)
            else
              (dueLabel(s), c.warning),
            if (about != null) (about, c.textMuted),
          ];
          action = 'Pagar';
          onAction = () => showServicePaymentSheet(context, s);
        case ServiceStage.autoCharge:
          icon = true;
          lines = [('Se cobra solo el ${s.dueDate!.day}', c.textMuted)];
          amount = expected == null ? null : money(expected);
        case ServiceStage.toValidate:
          final charge = s.toValidate!;
          lines = [
            ('Valida si se hizo el pago', c.warning),
            ('Se registraron ${money(charge.amount)} ${pastDayLabel(charge.date, s.today)}', c.textMuted),
          ];
          action = 'Validar';
          onAction = open;
        case ServiceStage.toComplete:
          lines = [('Sin fecha de pago', c.textMuted)];
          action = 'Completar';
          onAction = edit;
          onTap = edit;
        case ServiceStage.paused:
          lines = [('En pausa', c.textMuted)];
        case ServiceStage.paid:
          // Ya salen en «Pagados».
          lines = const [];
      }
    }

    final large = isLargeText(context);
    final trailing = action != null
        ? OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onAction,
            child: Text(action),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (amount != null) Flexible(child: Text(amount, style: t.titleSmall)),
              const SizedBox(width: 4),
              Icon(CupertinoIcons.chevron_forward, size: 16, color: c.textMuted),
            ],
          );
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(service.name, style: t.titleSmall),
        for (final (i, line) in lines.indexed)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon && i == 0) ...[
                Icon(CupertinoIcons.repeat, size: 14, color: line.$2),
                const SizedBox(width: 4),
              ],
              Flexible(child: Text(line.$1, style: t.bodySmall?.copyWith(color: line.$2))),
            ],
          ),
      ],
    );

    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              ServiceIcon(kind: service.kind, danger: !asPaid && s.stage == ServiceStage.overdue),
              const SizedBox(width: 12),
              Expanded(
                child: large
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [texts, const SizedBox(height: 8), trailing],
                      )
                    : texts,
              ),
              if (!large) ...[const SizedBox(width: 8), trailing],
            ],
          ),
        ),
      ),
    );
  }
}
