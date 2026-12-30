import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/services/process_automatic_payments_service.dart';

/// Situación de un servicio hoy. Un vínculo cuyo auto-pago ya no existe se
/// trata como un servicio que se paga a mano.
enum ServiceStage { toComplete, overdue, toPay, autoCharge, toValidate, paid, paused }

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

bool isSameMonth(DateTime a, DateTime b) => a.year == b.year && a.month == b.month;

/// Días de calendario entre dos fechas, sin que el cambio de hora los altere.
int daysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day)
        .difference(DateTime.utc(from.year, from.month, from.day))
        .inDays;

/// Fecha límite que sigue a [from]. El día original se conserva: un pago del 31
/// pasa por el 28 de febrero y vuelve al 31 en marzo.
DateTime nextDueDateAfter(HouseholdService service, DateTime from) => nextRunDateFor(
      frequency: service.frequency,
      dayOfMonth: service.dueDay ?? from.day,
      from: from,
    );

/// Un periodo está pagado si existe su egreso, aunque la fecha guardada en el
/// servicio diga otra cosa: puede venir de otro teléfono.
bool isPeriodPaid(Iterable<Expense> payments, DateTime dueDate) => payments
    .any((p) => p.serviceDueDate != null && isSameDay(p.serviceDueDate!, dueDate));

/// Primer periodo sin pagar después de [from].
DateTime nextUnpaidDueDate(
  HouseholdService service,
  DateTime from,
  Iterable<Expense> payments,
) {
  var due = nextDueDateAfter(service, from);
  while (isPeriodPaid(payments, due)) {
    due = nextDueDateAfter(service, due);
  }
  return due;
}

class ServiceStatus {
  ServiceStatus._({
    required this.service,
    required this.autoPayment,
    required this.payments,
    required this.today,
    required this.stage,
    required this.dueDate,
    required this.chargesAlone,
  });

  /// [payments] son todos los egresos del servicio; [autoPayment], el pago
  /// automático vinculado si todavía existe.
  factory ServiceStatus.of({
    required HouseholdService service,
    required List<Expense> payments,
    required DateTime today,
    AutomaticPayment? autoPayment,
  }) {
    final day = dayOf(today);
    final sorted = [...payments]..sort((a, b) {
        final byPeriod = b.serviceDueDate!.compareTo(a.serviceDueDate!);
        return byPeriod != 0 ? byPeriod : b.date.compareTo(a.date);
      });

    var due = service.nextDueDate;
    // La fecha guardada puede haber quedado atrás si el pago llegó de otro teléfono.
    if (due != null && isPeriodPaid(sorted, due)) {
      due = autoPayment == null ? nextUnpaidDueDate(service, due, sorted) : null;
    }
    // Un vinculado solo tiene fecha propia cuando su cobro no se hizo.
    final chargesAlone = autoPayment != null && due == null;
    if (chargesAlone) due = autoPayment.nextRunDate;

    final paidThisMonth = sorted.any((p) => _belongsTo(p, day));
    final later = due != null && due.isAfter(DateTime(day.year, day.month + 1, 0));

    final ServiceStage stage;
    if (sorted.any((p) => p.isUnconfirmedServiceCharge)) {
      stage = ServiceStage.toValidate;
    } else if (service.isPaused || (chargesAlone && autoPayment.status == 'paused')) {
      stage = ServiceStage.paused;
    } else if (due == null) {
      stage = ServiceStage.toComplete;
    } else if (later && paidThisMonth) {
      stage = ServiceStage.paid;
    } else if (chargesAlone) {
      stage = ServiceStage.autoCharge;
    } else {
      stage = due.isBefore(day) ? ServiceStage.overdue : ServiceStage.toPay;
    }

    return ServiceStatus._(
      service: service,
      autoPayment: autoPayment,
      payments: sorted,
      today: day,
      stage: stage,
      dueDate: due,
      chargesAlone: chargesAlone,
    );
  }

  final HouseholdService service;
  final AutomaticPayment? autoPayment;

  /// Del periodo más reciente al más antiguo.
  final List<Expense> payments;
  final DateTime today;
  final ServiceStage stage;

  /// Próxima fecha límite, o próximo cobro si se cobra solo.
  final DateTime? dueDate;

  bool get isLinked => autoPayment != null;

  /// Vinculado y sin un cobro fallido por pagar: no se paga a mano.
  final bool chargesAlone;

  /// Hay un periodo vencido por pagar a mano, aunque también falte validar un cobro.
  bool get hasOverduePeriod =>
      !service.isPaused && !chargesAlone && (dueDate?.isBefore(today) ?? false);

  /// Cobro más antiguo que falta validar.
  Expense? get toValidate {
    for (final p in payments.reversed) {
      if (p.isUnconfirmedServiceCharge) return p;
    }
    return null;
  }

  List<Expense> get confirmed =>
      [for (final p in payments) if (!p.isUnconfirmedServiceCharge) p];

  /// Valor esperado: el del auto-pago, el que escribió el usuario o el último pagado.
  double? get expectedAmount {
    if (autoPayment != null) return autoPayment!.amount;
    return service.estimatedAmount ?? (confirmed.isEmpty ? null : confirmed.first.amount);
  }

  /// Pagos confirmados del mes: los de su periodo y los que se hicieron en él.
  List<Expense> get paidThisMonth =>
      [for (final p in confirmed) if (_belongsTo(p, today)) p];

  /// Falta pagarlo este mes, también si viene vencido de antes.
  bool get isDueThisMonth =>
      (stage == ServiceStage.overdue ||
          stage == ServiceStage.toPay ||
          stage == ServiceStage.autoCharge) &&
      !dueDate!.isAfter(DateTime(today.year, today.month + 1, 0));

  static bool _belongsTo(Expense p, DateTime month) =>
      isSameMonth(p.serviceDueDate!, month) || isSameMonth(p.date, month);
}

/// Totales del mes para la lista y para Mes.
class ServicesMonth {
  ServicesMonth(this.all);
  final List<ServiceStatus> all;

  List<ServiceStatus> _stage(ServiceStage stage) =>
      [for (final s in all) if (s.stage == stage) s];

  static int _byDue(ServiceStatus a, ServiceStatus b) => a.dueDate!.compareTo(b.dueDate!);

  List<ServiceStatus> get overdue => _stage(ServiceStage.overdue)..sort(_byDue);
  List<ServiceStatus> get toValidate => _stage(ServiceStage.toValidate);
  List<ServiceStatus> get toComplete => _stage(ServiceStage.toComplete);
  List<ServiceStatus> get paused => _stage(ServiceStage.paused);

  /// Por pagar, a mano o solos; los de meses siguientes quedan al final.
  List<ServiceStatus> get upcoming =>
      [..._stage(ServiceStage.toPay), ..._stage(ServiceStage.autoCharge)]..sort(_byDue);

  /// Con algún pago confirmado este mes, del más reciente al más antiguo.
  List<ServiceStatus> get paid => [
        for (final s in all)
          if (s.paidThisMonth.isNotEmpty) s,
      ]..sort((a, b) => _lastPaid(b).compareTo(_lastPaid(a)));

  static DateTime _lastPaid(ServiceStatus s) =>
      s.paidThisMonth.map((p) => p.date).reduce((a, b) => a.isAfter(b) ? a : b);

  List<ServiceStatus> get pending => [for (final s in all) if (s.isDueThisMonth) s];

  int get paidCount => _stage(ServiceStage.paid).length;

  /// Servicios con algo que pagar este mes, ya pagado o no.
  int get count => paidCount + pending.length + toValidate.length;

  double get paidAmount => all.fold(
      0, (sum, s) => sum + s.paidThisMonth.fold(0.0, (t, p) => t + p.amount));

  double get pendingAmount => pending.fold(0, (sum, s) => sum + (s.expectedAmount ?? 0));

  double get toValidateAmount => toValidate.fold(
      0,
      (sum, s) =>
          sum +
          s.payments
              .where((p) => p.isUnconfirmedServiceCharge)
              .fold(0.0, (t, p) => t + p.amount));
}
