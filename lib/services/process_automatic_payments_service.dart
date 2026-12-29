import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/repositories/automatic_payment_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:uuid/uuid.dart';

final processAutomaticPaymentsServiceProvider = Provider<ProcessAutomaticPaymentsService>((ref) {
  return ProcessAutomaticPaymentsService(ref);
});

/// Calcula la próxima fecha de ejecución según la frecuencia y el día canónico de pago.
/// Clampea el día al último día válido del mes destino sin modificar [dayOfMonth].
DateTime nextRunDateFor({
  required String frequency,
  required int dayOfMonth,
  required DateTime from,
}) {
  final months = switch (frequency) {
    'trimestral' => 3,
    'semestral' => 6,
    'anual' => 12,
    _ => 1, // mensual default
  };
  final target = DateTime(from.year, from.month + months, 1);
  final lastDay = DateTime(target.year, target.month + 1, 0).day;
  final day = dayOfMonth > lastDay ? lastDay : dayOfMonth;
  return DateTime(target.year, target.month, day);
}

/// Ocurrencia anterior a [nextRunDate] según la frecuencia: la última fecha
/// ya cobrada, dado que tras procesarse el cron avanza next_run_date al
/// siguiente ciclo. Usada para saber si un pago ya se cobró este mes.
DateTime previousRunDateFor({
  required String frequency,
  required int dayOfMonth,
  required DateTime nextRunDate,
}) {
  final months = switch (frequency) {
    'trimestral' => 3,
    'semestral' => 6,
    'anual' => 12,
    _ => 1, // mensual default
  };
  final target = DateTime(nextRunDate.year, nextRunDate.month - months, 1);
  final lastDay = DateTime(target.year, target.month + 1, 0).day;
  final day = dayOfMonth > lastDay ? lastDay : dayOfMonth;
  return DateTime(target.year, target.month, day);
}

/// Fecha con la que se reactiva un pago en pausa: la guardada si todavía no
/// pasó; si no, la del siguiente periodo. Los periodos en pausa no se cobran.
DateTime resumedRunDateFor({
  required String frequency,
  required int dayOfMonth,
  required DateTime nextRunDate,
  required DateTime today,
}) {
  final day = DateTime(today.year, today.month, today.day);
  var date = DateTime(nextRunDate.year, nextRunDate.month, nextRunDate.day);
  while (date.isBefore(day)) {
    date = nextRunDateFor(frequency: frequency, dayOfMonth: dayOfMonth, from: date);
  }
  return date;
}

const String _expenseDescriptionPrefix = '[Pago automático]: ';

/// Crea el egreso de cada pago automático vencido a [today] y avanza su fecha
/// un periodo. Devuelve cuántos egresos creó.
Future<int> processDueAutomaticPayments({
  required AutomaticPaymentRepository autoRepo,
  required String userId,
  required DateTime today,
}) async {
  var created = 0;
  for (final p in await autoRepo.getDue(userId, today)) {
    final date = DateTime(p.nextRunDate.year, p.nextRunDate.month, p.nextRunDate.day);
    final nextRun = nextRunDateFor(
      frequency: p.frequency,
      dayOfMonth: p.paymentDayOfMonth,
      from: date,
    );
    final expense = Expense(
      // Id calculado: mismo pago y misma fecha dan el mismo egreso, también
      // en un reintento o en otro teléfono.
      id: const Uuid().v5(Uuid.NAMESPACE_OID, '${p.id}:${date.toIso8601String()}'),
      userId: userId,
      amount: p.amount,
      date: date,
      paymentType: p.paymentType,
      paymentRef: p.paymentRef,
      description: '$_expenseDescriptionPrefix${p.description}',
    );
    if (await autoRepo.recordCharge(p, expense, nextRun)) created++;
  }
  return created;
}

/// Sincroniza y solo después genera los cobros, para no pisar lo que otro
/// teléfono ya registró o corrigió. Sin conexión, o si la sincronización falla
/// o tarda más de [timeout], genera igual con los datos locales.
Future<void> syncThenProcess({
  required Future<bool> Function() shouldSync,
  required Future<void> Function() sync,
  required Future<int> Function() process,
  required Future<void> Function() push,
  Duration timeout = const Duration(seconds: 30),
}) async {
  try {
    if (await shouldSync()) await sync().timeout(timeout);
  } catch (e, st) {
    ErrorReporter.capture(e, st, operation: 'automatic_payments.sync_before');
  }
  if (await process() > 0) await push();
}

class ProcessAutomaticPaymentsService {
  ProcessAutomaticPaymentsService(this._ref);
  final Ref _ref;

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// Si hay cobros por generar hoy.
  Future<bool> hasDue() async {
    final user = await _ref.read(authStateProvider.future);
    if (user == null) return false;
    final due = await _ref.read(automaticPaymentRepositoryProvider).getDue(user.id, _today);
    return due.isNotEmpty;
  }

  /// Genera los cobros vencidos. Devuelve cuántos egresos creó.
  Future<int> run() async {
    final user = await _ref.read(authStateProvider.future);
    if (user == null) return 0;
    return processDueAutomaticPayments(
      autoRepo: _ref.read(automaticPaymentRepositoryProvider),
      userId: user.id,
      today: _today,
    );
  }
}
