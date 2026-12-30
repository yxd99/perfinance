import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/utils/user_friendly_errors.dart';
import 'package:perfinance/core/widgets/app_error_state.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/household_services/service_reminders.dart';
import 'package:perfinance/features/household_services/service_reminders_provider.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/features/household_services/widgets/service_ui.dart';
import 'package:perfinance/features/more/more_screen.dart' show InsetGroup;
import 'package:perfinance/services/reminder_scheduler.dart';
import 'package:perfinance/services/reminder_settings_store.dart';

const _daysOptions = [0, 1, 3, 5, 7];

String _daysLabel(int days) => switch (days) {
      0 => 'Sin primer aviso',
      1 => '1 día antes',
      _ => '$days días antes',
    };

String _timeLabel(int hour, int minute) {
  final h = hour % 12 == 0 ? 12 : hour % 12;
  return '$h:${minute.toString().padLeft(2, '0')} ${hour < 12 ? 'a. m.' : 'p. m.'}';
}

/// Cuándo y qué avisa el teléfono sobre los servicios.
class ServiceRemindersScreen extends ConsumerWidget {
  const ServiceRemindersScreen({super.key});

  Future<void> _write(
    BuildContext context,
    String operation,
    Future<void> Function() write,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await write();
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: operation);
      messenger.showSnackBar(
        const SnackBar(content: Text('No se pudo guardar. Intenta de nuevo.')),
      );
    }
  }

  Future<void> _save(BuildContext context, WidgetRef ref, ReminderSettings settings) {
    final container = ProviderScope.containerOf(context);
    return _write(context, 'reminders.saveSettings', () async {
      await ReminderSettingsStore().save(settings);
      container.invalidate(reminderSettingsProvider);
    });
  }

  Future<void> _toggleService(BuildContext context, ServiceStatus status, bool on) {
    final container = ProviderScope.containerOf(context);
    final service = status.service;
    return _write(context, 'reminders.toggleService', () async {
      await container.read(householdServiceRepositoryProvider).update(
            status.chargesAlone
                ? service.copyWith(validationEnabled: on)
                : service.copyWith(remindersEnabled: on),
          );
      afterServiceWrite(container);
    });
  }

  Future<void> _pickDays(BuildContext context, WidgetRef ref, ReminderSettings s) async {
    final days = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in _daysOptions)
                ListTile(
                  title: Text(_daysLabel(option)),
                  selected: option == s.daysBefore,
                  trailing: option == s.daysBefore ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.of(context).pop(option),
                ),
            ],
          ),
        ),
      ),
    );
    if (days == null || !context.mounted) return;
    await _save(context, ref, s.copyWith(daysBefore: days));
  }

  Future<void> _pickTime(BuildContext context, WidgetRef ref, ReminderSettings s) async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: s.hour, minute: s.minute),
    );
    if (time == null || !context.mounted) return;
    await _save(context, ref, s.copyWith(hour: time.hour, minute: time.minute));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(reminderSettingsProvider);
    final month = ref.watch(servicesMonthProvider);
    final blocked = ref.watch(reminderAllowedProvider).valueOrNull == false;
    final error = settings.error ?? month.error;
    final Widget body;
    if (error != null) {
      body = AppErrorState(
        message: UserFriendlyErrors.fromAsyncError(error),
        onRetry: () {
          ref.invalidate(reminderSettingsProvider);
          refreshServices(ref.invalidate);
        },
      );
    } else if (!settings.hasValue || !month.hasValue) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = _list(context, ref, settings.requireValue, month.requireValue, blocked);
    }
    return Scaffold(appBar: AppBar(title: const Text('Recordatorios')), body: body);
  }

  Widget _list(
    BuildContext context,
    WidgetRef ref,
    ReminderSettings s,
    ServicesMonth month,
    bool blocked,
  ) {
    VoidCallback? tap(VoidCallback action) => blocked ? null : action;
    Widget toggle(String title, String? subtitle, bool value, ReminderSettings Function(bool) next,
            {Widget? secondary}) =>
        SwitchListTile(
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          secondary: secondary,
          value: value,
          onChanged: blocked ? null : (on) => _save(context, ref, next(on)),
        );
    final services = [
      for (final status in month.all)
        if (status.stage != ServiceStage.paused && status.dueDate != null) status,
    ];

    final controls = [
      const _SectionTitle('CUÁNDO AVISAR'),
      InsetGroup(children: [
        _ValueRow(
          title: 'Primer aviso',
          value: _daysLabel(s.daysBefore),
          onTap: tap(() => _pickDays(context, ref, s)),
        ),
        toggle('El día límite', null, s.onDueDate, (on) => s.copyWith(onDueDate: on)),
        toggle('Si queda vencido', 'Un aviso al día siguiente', s.whenOverdue,
            (on) => s.copyWith(whenOverdue: on)),
        _ValueRow(
          title: 'Hora',
          value: _timeLabel(s.hour, s.minute),
          onTap: tap(() => _pickTime(context, ref, s)),
        ),
      ]),
      const _SectionTitle('COBROS AUTOMÁTICOS'),
      InsetGroup(children: [
        toggle('Valida si se hizo el pago', 'Te preguntamos después de cada cobro',
            s.validateCharges, (on) => s.copyWith(validateCharges: on)),
        const _ValueRow(title: 'Cuándo', value: 'Al día siguiente'),
      ]),
      const _SectionTitle('QUÉ MUESTRA'),
      InsetGroup(children: [
        toggle('Mostrar el valor', 'Se vería con el teléfono bloqueado', s.showAmount,
            (on) => s.copyWith(showAmount: on)),
      ]),
      if (services.isNotEmpty) ...[
        const _SectionTitle('POR SERVICIO'),
        InsetGroup(children: [
          for (final status in services)
            SwitchListTile(
              secondary: ServiceIcon(kind: status.service.kind, size: 32),
              title: Text(status.service.name),
              subtitle: _ServiceSubtitle(status: status),
              value: status.chargesAlone
                  ? status.service.validationEnabled
                  : status.service.remindersEnabled,
              onChanged: blocked ? null : (on) => _toggleService(context, status, on),
            ),
        ]),
      ],
    ];

    return ListView(
      padding: EdgeInsets.only(top: 8, bottom: 32 + MediaQuery.paddingOf(context).bottom),
      children: [
        if (blocked) const _BlockedBanner(),
        Opacity(
          opacity: blocked ? 0.45 : 1,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: controls),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Semantics(
          header: true,
          child: Text(
            title,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: context.colors.textMuted,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
      );
}

/// Fila «nombre y valor»; con letra grande el valor baja a la segunda línea.
class _ValueRow extends StatelessWidget {
  const _ValueRow({required this.title, required this.value, this.onTap});

  final String title;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final large = isLargeText(context);
    final muted = Theme.of(context)
        .textTheme
        .bodyLarge
        ?.copyWith(color: context.colors.textMuted);
    return ListTile(
      title: Text(title),
      subtitle: large ? Text(value, style: muted) : null,
      trailing: large
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(value, style: muted),
                if (onTap != null) const Icon(Icons.chevron_right),
              ],
            ),
      onTap: onTap,
    );
  }
}

class _ServiceSubtitle extends StatelessWidget {
  const _ServiceSubtitle({required this.status});

  final ServiceStatus status;

  @override
  Widget build(BuildContext context) {
    final date = formatDayOfMonth(status.dueDate!);
    if (!status.chargesAlone) return Text('Límite $date');
    return Row(
      children: [
        const ExcludeSemantics(child: Icon(CupertinoIcons.repeat, size: 12)),
        const SizedBox(width: 4),
        Flexible(child: Text('Se cobra el $date')),
      ],
    );
  }
}

class _BlockedBanner extends ConsumerWidget {
  const _BlockedBanner();

  /// Si el sistema aún puede preguntar, pregunta; si no, abre sus ajustes.
  Future<void> _fix(BuildContext context) async {
    final container = ProviderScope.containerOf(context);
    try {
      if (!await ReminderSettingsStore().wasPermissionRequested()) {
        await requestReminderPermission(container);
        return;
      }
      await container.read(reminderNotificationsProvider).openSettings();
    } catch (e, st) {
      container.read(reminderReportProvider)(e, st, 'reminders.openSettings');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: c.warningSoft, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(CupertinoIcons.bell_slash, color: c.warning)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Los avisos están bloqueados en tu teléfono',
                  style: t.bodyMedium?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'Mientras tanto, los vencimientos se ven en Mes y en Servicios del hogar.',
                  style: t.bodySmall?.copyWith(fontSize: 13),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(48, 48),
                    alignment: Alignment.centerLeft,
                    textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  onPressed: () => _fix(context),
                  child: const Text('Abrir ajustes del teléfono'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
