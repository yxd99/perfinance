import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/services/process_automatic_payments_service.dart';

/// Preferencias de avisos. Son de este teléfono: no se sincronizan.
class ReminderSettings {
  const ReminderSettings({
    this.daysBefore = 3,
    this.onDueDate = true,
    this.whenOverdue = true,
    this.hour = 9,
    this.minute = 0,
    this.validateCharges = true,
    this.showAmount = false,
  });

  /// Días antes del primer aviso; 0 es sin primer aviso.
  final int daysBefore;
  final bool onDueDate;
  final bool whenOverdue;
  final int hour;
  final int minute;
  final bool validateCharges;
  final bool showAmount;

  ReminderSettings copyWith({
    int? daysBefore,
    bool? onDueDate,
    bool? whenOverdue,
    int? hour,
    int? minute,
    bool? validateCharges,
    bool? showAmount,
  }) =>
      ReminderSettings(
        daysBefore: daysBefore ?? this.daysBefore,
        onDueDate: onDueDate ?? this.onDueDate,
        whenOverdue: whenOverdue ?? this.whenOverdue,
        hour: hour ?? this.hour,
        minute: minute ?? this.minute,
        validateCharges: validateCharges ?? this.validateCharges,
        showAmount: showAmount ?? this.showAmount,
      );
}

class PlannedReminder {
  const PlannedReminder({
    required this.serviceId,
    required this.when,
    required this.title,
    required this.body,
  });

  final String serviceId;
  final DateTime when;
  final String title;
  final String body;
}

/// iOS guarda como máximo 64 avisos pendientes por app.
const int maxPlannedReminders = 60;

/// Cobros automáticos siguientes para los que se deja lista la pregunta, por si
/// la app no se abre en varios periodos.
const int _chargesAhead = 3;

const _feminineKinds = {'energia', 'agua', 'television', 'administracion'};

/// Avisos que deben quedar programados. Solo los que faltan por sonar, del más
/// cercano al más lejano.
List<PlannedReminder> planReminders({
  required Iterable<ServiceStatus> services,
  required ReminderSettings settings,
  required DateTime now,
}) {
  final planned = <PlannedReminder>[];

  void add(ServiceStatus s, DateTime day, String title, String body) {
    final when = DateTime(day.year, day.month, day.day, settings.hour, settings.minute);
    if (when.isAfter(now)) {
      planned.add(PlannedReminder(
          serviceId: s.service.id, when: when, title: title, body: body));
    }
  }

  for (final s in services) {
    final service = s.service;
    final name = service.name;
    final due = s.dueDate;
    if (service.isPaused) continue;

    if (s.isLinked && settings.validateCharges && service.validationEnabled) {
      void ask(DateTime charged) => add(s, _plusDays(charged, 1), 'Valida si se hizo el pago',
          '$name se cobraba ayer, ${formatDayOfMonth(charged)}. Toca para confirmarlo.');

      for (final p in s.payments) {
        if (p.isUnconfirmedServiceCharge) ask(p.serviceDueDate!);
      }
      final auto = s.autoPayment!;
      if (auto.status != 'paused') {
        var charge = auto.nextRunDate;
        for (var i = 0; i < _chargesAhead; i++) {
          ask(charge);
          charge = nextRunDateFor(
              frequency: auto.frequency, dayOfMonth: auto.paymentDayOfMonth, from: charge);
        }
      }
    }

    // Lo que se cobra solo no se paga a mano: no tiene aviso de fecha límite.
    if (s.chargesAlone || due == null || !service.remindersEnabled) continue;
    final amount = settings.showAmount && s.expectedAmount != null
        ? 'Cerca de ${formatPesos(s.expectedAmount!)}. '
        : '';
    if (settings.daysBefore > 0) {
      final n = settings.daysBefore;
      add(s, _plusDays(due, -n), n == 1 ? '$name vence mañana' : '$name vence en $n días',
          '$amount${formatWeekdayDate(due)}.');
    }
    if (settings.onDueDate) {
      add(s, due, '$name vence hoy', '${amount}Toca para registrar el pago.');
    }
    if (settings.whenOverdue) {
      add(s, _plusDays(due, 1), _overdueTitle(service.kind, name),
          '${amount}La fecha límite era el ${formatDayOfMonth(due)}.');
    }
  }

  planned.sort((a, b) => a.when.compareTo(b.when));
  return planned.take(maxPlannedReminders).toList();
}

// Con "Otro" no se sabe el género del nombre que escribió el usuario.
String _overdueTitle(String kind, String name) {
  if (kind == 'otro') return '$name venció ayer';
  return '$name está ${_feminineKinds.contains(kind) ? 'vencida' : 'vencido'}';
}

DateTime _plusDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);
