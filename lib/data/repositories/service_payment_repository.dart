import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/repositories/automatic_payment_repository.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/services/process_automatic_payments_service.dart';
import 'package:sqflite/sqflite.dart';

final servicePaymentRepositoryProvider = Provider<ServicePaymentRepository>((ref) {
  return ServicePaymentRepository(ref);
});

/// Lo necesario para deshacer un "No se cobró".
class ChargeUndo {
  const ChargeUndo(this.expense, this.previousDueDate);
  final Expense expense;
  final DateTime? previousDueDate;
}

/// Operaciones que tocan a la vez el servicio, su egreso y su pago automático.
/// Cada una es una sola transacción: nunca queda un pago sin su fecha avanzada.
class ServicePaymentRepository {
  ServicePaymentRepository(this._ref, {dynamic dbOverride}) : _dbOverride = dbOverride;
  final Ref? _ref;
  final dynamic _dbOverride;

  Future<Database> get _db async {
    if (_dbOverride != null) return _dbOverride as Database;
    return _ref!.read(databaseProvider.future);
  }

  /// Registra el pago de [dueDate] y pasa el servicio a su siguiente fecha.
  /// Devuelve false, sin crear nada, si el periodo ya estaba pagado.
  Future<bool> registerPayment({
    required HouseholdService service,
    required DateTime dueDate,
    required double amount,
    required DateTime date,
    required String paymentType,
    required String paymentRef,
    DateTime? nextDueDate,
  }) async {
    final db = await _db;
    return db.transaction((txn) async {
      final payments = await _payments(txn, service.id);
      final alreadyPaid = isPeriodPaid(payments, dueDate);
      if (!alreadyPaid) {
        await _putExpense(
          txn,
          Expense(
            id: serviceExpenseId(service.id, dueDate),
            userId: service.userId,
            amount: amount,
            date: date,
            paymentType: paymentType,
            paymentRef: paymentRef,
            description: service.name,
            serviceId: service.id,
            serviceDueDate: dueDate,
            serviceValidatedAt: _nowUtc(),
          ),
        );
      }
      final auto = await _autoPayment(txn, service.automaticPaymentId);
      final next = auto != null
          ? _uncollectedDueDate(_followingAuto(service, auto), auto, dueDate, payments)
          : nextDueDate ?? nextUnpaidDueDate(service, dueDate, payments);
      await _updateService(txn, service.id, {
        'next_due_date': next == null ? null : dateKey(next),
        if (auto == null && nextDueDate != null) 'due_day': nextDueDate.day,
      });
      return !alreadyPaid;
    });
  }

  /// La persona confirma el cobro, con [amount] si fue otro valor. Devuelve
  /// false si ya no está por validar: una confirmación no se deshace.
  Future<bool> confirmCharge(
    Expense charge, {
    double? amount,
    bool updateAutomaticPayment = false,
  }) async {
    final db = await _db;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tableExpenses,
        {
          'service_validated_at': _nowUtc(),
          if (amount != null) 'amount': amount,
          'auto_generated': 0,
          columnSyncStatus: 'pending_update',
          columnUpdatedAt: _now(),
        },
        where: 'id = ? AND service_validated_at IS NULL AND $columnSyncStatus != ?',
        whereArgs: [charge.id, 'pending_delete'],
      );
      if (changed == 0) return false;
      if (amount != null && updateAutomaticPayment) {
        final service = await _service(txn, charge.serviceId!);
        await _updateAuto(txn, service?.automaticPaymentId, {'amount': amount});
      }
      return true;
    });
  }

  /// El cobro no se hizo: quita su egreso y el periodo vuelve a quedar por pagar.
  /// Devuelve null si el cobro ya no está por validar.
  Future<ChargeUndo?> discardCharge(Expense charge) async {
    final db = await _db;
    return db.transaction((txn) async {
      final rows = await txn.query(
        tableExpenses,
        where: 'id = ? AND service_validated_at IS NULL AND $columnSyncStatus != ?',
        whereArgs: [charge.id, 'pending_delete'],
      );
      if (rows.isEmpty) return null;
      final stored = ExpenseRepository.fromRow(rows.first);
      final service = await _service(txn, stored.serviceId!);
      final previous = service?.nextDueDate;
      final due = stored.serviceDueDate!;
      await ExpenseRepository.deleteWith(txn, stored.id);
      if (service != null && (previous == null || due.isBefore(previous))) {
        await _updateService(txn, service.id, {'next_due_date': dateKey(due)});
      }
      return ChargeUndo(stored, previous);
    });
  }

  /// Devuelve el egreso tal como estaba, con el mismo id, se haya subido o no su
  /// borrado. Si el periodo se pagó entretanto, ese pago se respeta.
  Future<void> undoDiscard(ChargeUndo undo) async {
    final db = await _db;
    await db.transaction((txn) async {
      final e = undo.expense;
      final payments = await _payments(txn, e.serviceId!);
      if (!isPeriodPaid(payments, e.serviceDueDate!)) {
        // Sin la marca de generado: al subir debe volver, aunque la nube ya
        // tenga anotado el borrado.
        await _putExpense(txn, e.copyWith(description: e.description, autoGenerated: false));
      }
      await txn.update(
        tableHouseholdServices,
        {
          'next_due_date':
              undo.previousDueDate == null ? null : dateKey(undo.previousDueDate!),
          columnSyncStatus: 'pending_update',
          columnUpdatedAt: _now(),
        },
        where: 'id = ? AND next_due_date = ?',
        whereArgs: [e.serviceId, dateKey(e.serviceDueDate!)],
      );
    });
  }

  /// Elimina un pago desde el servicio o desde Egresos. Si era el último periodo
  /// pagado y no le queda otro egreso, ese periodo vuelve a quedar por pagar.
  Future<void> deletePayment(Expense payment) async {
    final db = await _db;
    await db.transaction((txn) async {
      await ExpenseRepository.deleteWith(txn, payment.id);
      final service = await _service(txn, payment.serviceId!);
      if (service == null) return;
      final due = payment.serviceDueDate!;
      // Un vinculado al día no tiene fecha propia: la que sigue es la del cobro.
      final auto = await _autoPayment(txn, service.automaticPaymentId);
      final next = service.nextDueDate ?? (auto == null ? null : dayOf(auto.nextRunDate));
      if (next == null || !due.isBefore(next)) return;
      final left = await _payments(txn, service.id);
      if (_isMonthPaid(left, due) || left.any((p) => p.serviceDueDate!.isAfter(due))) return;
      await _updateService(txn, service.id, {'next_due_date': dateKey(due)});
    });
  }

  /// Vincula un pago automático, que se crea aquí mismo si [isNew]. Desde ahora
  /// la fecha y la frecuencia del servicio son las suyas. Si el periodo que
  /// sigue ya se pagó a mano, el auto-pago empieza en el siguiente.
  /// Devuelve false si otro servicio ya usa ese pago.
  Future<bool> link(
    HouseholdService service,
    AutomaticPayment auto, {
    bool isNew = false,
    bool? validationEnabled,
  }) async {
    final db = await _db;
    return db.transaction((txn) async {
      final taken = await txn.query(
        tableHouseholdServices,
        columns: ['id'],
        where: 'automatic_payment_id = ? AND id != ? AND deleted_at IS NULL',
        whereArgs: [auto.id, service.id],
      );
      if (taken.isNotEmpty) return false;

      final payments = await _payments(txn, service.id);
      var nextRun = auto.nextRunDate;
      while (_isMonthPaid(payments, nextRun)) {
        nextRun = nextRunDateFor(
          frequency: auto.frequency,
          dayOfMonth: auto.paymentDayOfMonth,
          from: nextRun,
        );
      }
      if (isNew) {
        await txn.insert(
          tableAutomaticPayments,
          AutomaticPaymentRepository.newRow(auto.copyWith(nextRunDate: nextRun)),
        );
      } else if (nextRun != auto.nextRunDate) {
        await _updateAuto(txn, auto.id, {'next_run_date': nextRun.toIso8601String()});
      }
      await _updateService(txn, service.id, {
        'automatic_payment_id': auto.id,
        'next_due_date': null,
        'due_day': auto.paymentDayOfMonth,
        'frequency': auto.frequency,
        if (validationEnabled != null) 'validation_enabled': validationEnabled ? 1 : 0,
      });
      return true;
    });
  }

  /// El servicio vuelve a pagarse a mano desde el próximo cobro. El auto-pago se
  /// elimina o sigue aparte; los egresos no cambian.
  Future<void> unlink(HouseholdService service, {required bool deleteAutomaticPayment}) async {
    final db = await _db;
    await db.transaction((txn) async {
      final auto = await _autoPayment(txn, service.automaticPaymentId);
      if (auto == null) {
        await _updateService(txn, service.id, {'automatic_payment_id': null});
        return;
      }
      await _makeManual(txn, service, auto);
      if (deleteAutomaticPayment) {
        await AutomaticPaymentRepository.deleteWith(txn, auto.id);
      } else if (service.isPaused) {
        await _skipPausedPeriods(txn, auto);
      }
    });
  }

  /// Elimina un auto-pago. El servicio que lo usaba vuelve a pagarse a mano, con
  /// la fecha, el valor y la cuenta que tenía.
  Future<void> deleteAutomaticPayment(String id) async {
    final db = await _db;
    await db.transaction((txn) async {
      final auto = await _autoPayment(txn, id);
      if (auto == null) return;
      final rows = await txn.query(
        tableHouseholdServices,
        where: 'automatic_payment_id = ? AND deleted_at IS NULL',
        whereArgs: [id],
      );
      for (final r in rows) {
        await _makeManual(txn, HouseholdService.fromJson(r), auto);
      }
      await AutomaticPaymentRepository.deleteWith(txn, id);
    });
  }

  /// Guarda los cambios del servicio. Si sale de la pausa, su auto-pago sigue
  /// desde el próximo periodo: los que pasaron no se cobran.
  Future<void> updateService(HouseholdService service) async {
    final db = await _db;
    await db.transaction((txn) async {
      final previous = await _service(txn, service.id);
      await HouseholdServiceRepository.updateWith(txn, service);
      if (previous == null || !previous.isPaused || service.isPaused) return;
      final auto = await _autoPayment(txn, service.automaticPaymentId);
      if (auto != null) await _skipPausedPeriods(txn, auto);
    });
  }

  /// Elimina el servicio y, si se pide, su auto-pago. Los egresos se quedan.
  Future<void> deleteService(
    HouseholdService service, {
    bool deleteAutomaticPayment = false,
  }) async {
    final db = await _db;
    await db.transaction((txn) async {
      final autoId = service.automaticPaymentId;
      await HouseholdServiceRepository.deleteWith(txn, service.id);
      if (deleteAutomaticPayment && autoId != null) {
        await AutomaticPaymentRepository.deleteWith(txn, autoId);
      } else if (service.isPaused) {
        final auto = await _autoPayment(txn, autoId);
        if (auto != null) await _skipPausedPeriods(txn, auto);
      }
    });
  }

  /// Egresos que [auto] generó antes de vincularse y que el servicio puede
  /// traer: uno por mes, solo de los meses que no tiene. La fecha límite sale
  /// del id del egreso, así que es la misma en todos los teléfonos aunque
  /// alguien haya cambiado su fecha.
  Future<List<Expense>> previousPayments(HouseholdService service, AutomaticPayment auto) async =>
      _previousPayments(await _db, service, auto);

  /// Trae al servicio los [previousPayments], ya validados. Repetirlo no cambia
  /// nada. Devuelve cuántos trajo. Se llama después de sincronizar.
  Future<int> bringPreviousPayments(HouseholdService service, AutomaticPayment auto) async {
    final db = await _db;
    return db.transaction((txn) async {
      final found = await _previousPayments(txn, service, auto);
      for (final e in found) {
        await txn.update(
          tableExpenses,
          {
            'service_id': service.id,
            'service_due_date': dateKey(e.serviceDueDate!),
            'service_validated_at': _nowUtc(),
            'auto_generated': 0,
            columnSyncStatus: 'pending_update',
            columnUpdatedAt: _now(),
          },
          where: 'id = ? AND service_id IS NULL',
          whereArgs: [e.id],
        );
      }
      return found.length;
    });
  }

  static Future<List<Expense>> _previousPayments(
    DatabaseExecutor db,
    HouseholdService service,
    AutomaticPayment auto,
  ) async {
    final rows = await db.query(
      tableExpenses,
      where: 'user_id = ? AND service_id IS NULL AND $columnSyncStatus != ?',
      whereArgs: [service.userId, 'pending_delete'],
    );
    if (rows.isEmpty) return const [];
    final loose = {for (final r in rows) r['id'] as String: ExpenseRepository.fromRow(r)};
    final oldest = loose.values.map((e) => e.date).reduce((a, b) => a.isBefore(b) ? a : b);
    final paid = await _payments(db, service.id);

    final found = <Expense>[];
    // Un año de margen: la fecha de un egreso pudo moverse después del cobro.
    var day = DateTime(oldest.year - 1, oldest.month, oldest.day);
    while (day.isBefore(auto.nextRunDate)) {
      final e = loose[automaticExpenseId(auto.id, day)];
      if (e != null && !_isMonthPaid(paid, day) && !_isMonthPaid(found, day)) {
        found.add(e.copyWith(description: e.description, serviceDueDate: day));
      }
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return found;
  }

  /// Periodo que sigue a [paid] y que el auto-pago ya pasó sin que quedara
  /// egreso. Null si no hay: lo próximo es su siguiente cobro.
  static DateTime? _uncollectedDueDate(
    HouseholdService service,
    AutomaticPayment auto,
    DateTime paid,
    List<Expense> payments,
  ) {
    final next = nextUnpaidDueDate(service, paid, payments);
    return next.isBefore(dayOf(auto.nextRunDate)) ? next : null;
  }

  /// Próximo cobro de [auto] sin los periodos que pasaron en pausa.
  static DateTime _resumedRunDate(AutomaticPayment auto) => resumedRunDateFor(
        frequency: auto.frequency,
        dayOfMonth: auto.paymentDayOfMonth,
        nextRunDate: auto.nextRunDate,
        today: DateTime.now(),
      );

  static Future<void> _skipPausedPeriods(DatabaseExecutor db, AutomaticPayment auto) async {
    final next = _resumedRunDate(auto);
    if (next == auto.nextRunDate) return;
    await _updateAuto(db, auto.id, {'next_run_date': next.toIso8601String()});
  }

  /// Suelta [service] de [auto] y le deja sus datos de pago.
  static Future<void> _makeManual(
    DatabaseExecutor db,
    HouseholdService service,
    AutomaticPayment auto,
  ) {
    // En pausa la fecha pudo quedar atrás: esos periodos no se deben.
    final next = auto.status == 'paused' || service.isPaused
        ? _resumedRunDate(auto)
        : auto.nextRunDate;
    return _updateService(db, service.id, {
      'automatic_payment_id': null,
      // Si quedó un cobro sin hacer, ese periodo sigue pendiente.
      'next_due_date': dateKey(service.nextDueDate ?? next),
      'due_day': auto.paymentDayOfMonth,
      'frequency': auto.frequency,
      'estimated_amount': auto.amount,
      'payment_type': auto.paymentType,
      'payment_ref': auto.paymentRef,
    });
  }

  static HouseholdService _followingAuto(HouseholdService s, AutomaticPayment auto) =>
      s.copyWith(frequency: auto.frequency, dueDay: auto.paymentDayOfMonth);

  static bool _isMonthPaid(List<Expense> payments, DateTime month) =>
      payments.any((p) => isSameMonth(p.serviceDueDate!, month));

  static Future<List<Expense>> _payments(DatabaseExecutor db, String serviceId) async {
    final rows = await db.query(
      tableExpenses,
      where: 'service_id = ? AND $columnSyncStatus != ?',
      whereArgs: [serviceId, 'pending_delete'],
    );
    return rows.map(ExpenseRepository.fromRow).toList();
  }

  static Future<HouseholdService?> _service(DatabaseExecutor db, String id) async {
    final rows = await db.query(
      tableHouseholdServices,
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : HouseholdService.fromJson(rows.first);
  }

  static Future<AutomaticPayment?> _autoPayment(DatabaseExecutor db, String? id) async {
    if (id == null) return null;
    final rows = await db.query(
      tableAutomaticPayments,
      where: 'id = ? AND $columnSyncStatus != ?',
      whereArgs: [id, 'pending_delete'],
    );
    return rows.isEmpty ? null : AutomaticPaymentRepository.fromRow(rows.first);
  }

  /// Guarda [e]. Si su id quedó de un borrado que aún no sube, lo revive.
  static Future<void> _putExpense(DatabaseExecutor db, Expense e) async {
    final row = ExpenseRepository.newRow(e);
    if (e.createdAt != null) row['created_at'] = e.createdAt;
    final revived = await db.update(
      tableExpenses,
      {...row, columnSyncStatus: 'pending_update'},
      where: 'id = ?',
      whereArgs: [e.id],
    );
    if (revived == 0) await db.insert(tableExpenses, row);
  }

  static Future<void> _updateService(DatabaseExecutor db, String id, Map<String, Object?> v) =>
      db.update(
        tableHouseholdServices,
        {...v, columnSyncStatus: 'pending_update', columnUpdatedAt: _now()},
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [id],
      );

  static Future<void> _updateAuto(DatabaseExecutor db, String? id, Map<String, Object?> v) =>
      db.update(
        tableAutomaticPayments,
        {...v, columnSyncStatus: 'pending_update', columnUpdatedAt: _now()},
        where: 'id = ? AND $columnSyncStatus != ?',
        whereArgs: [id ?? '', 'pending_delete'],
      );

  static String _now() => DateTime.now().toIso8601String();
  static String _nowUtc() => DateTime.now().toUtc().toIso8601String();
}
