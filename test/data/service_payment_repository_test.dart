import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/repositories/automatic_payment_repository.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:perfinance/data/repositories/service_payment_repository.dart';
import 'package:perfinance/features/household_services/previous_payments.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/services/process_automatic_payments_service.dart';
import 'package:sqflite/sqflite.dart';

import '../features/household_services/fixtures.dart';
import '../helpers/db_helper.dart';

void main() {
  late Database db;
  late HouseholdServiceRepository services;
  late AutomaticPaymentRepository autos;
  late ExpenseRepository expenses;
  late ServicePaymentRepository repo;

  setUp(() async {
    db = await openTestDatabase();
    services = HouseholdServiceRepository(null, dbOverride: db);
    autos = AutomaticPaymentRepository(null, dbOverride: db);
    expenses = ExpenseRepository(null, dbOverride: db);
    repo = ServicePaymentRepository(null, dbOverride: db);
  });
  tearDown(() => db.close());

  final jan15 = DateTime(2027, 1, 15);
  final jan22 = DateTime(2027, 1, 22);
  final feb22 = DateTime(2027, 2, 22);

  Future<HouseholdService> stored([String id = 's1']) async => (await services.getById(id))!;
  Future<AutomaticPayment> storedAuto() async =>
      (await autos.getAll('u1')).firstWhere((a) => a.id == 'a1');
  Future<List<Expense>> all() => expenses.getAll('u1');
  Future<Map<String, Object?>?> row(String id) async {
    final rows = await db.query(tableExpenses, where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : rows.first;
  }

  Future<bool> pay(HouseholdService s, DateTime due, double amount, {DateTime? next}) =>
      repo.registerPayment(
        service: s,
        dueDate: due,
        amount: amount,
        date: DateTime(2027, 1, 14),
        paymentType: 'payment_method',
        paymentRef: 'debito',
        nextDueDate: next,
      );

  Future<int> process(DateTime today) =>
      processDueAutomaticPayments(autoRepo: autos, userId: 'u1', today: today);

  /// Servicio vinculado con el auto-pago a1, que cobra el 22.
  Future<HouseholdService> linked({bool validation = true}) async {
    await services.insert(service(name: 'Internet', validation: validation));
    await autos.insert(auto(nextRun: jan22));
    await repo.link(await stored(), await storedAuto());
    return stored();
  }

  group('registrar un pago', () {
    test('crea un egreso confirmado con el id del periodo y avanza la fecha', () async {
      await services.insert(service(name: 'Energía', due: jan15, dueDay: 15));

      expect(await pay(await stored(), jan15, 142000), isTrue);

      final e = (await all()).single;
      expect(e.id, serviceExpenseId('s1', jan15));
      expect(e.amount, 142000);
      expect(e.date, DateTime(2027, 1, 14));
      expect(e.description, 'Energía');
      expect(e.serviceDueDate, jan15);
      expect(e.isUnconfirmedServiceCharge, isFalse);
      expect((await stored()).nextDueDate, DateTime(2027, 2, 15));
    });

    test('un segundo intento del mismo periodo no crea otro ni cambia el valor', () async {
      await services.insert(service(due: jan15, dueDay: 15));
      final before = await stored();
      await pay(before, jan15, 100);

      expect(await pay(before, jan15, 999), isFalse);

      expect((await all()).single.amount, 100);
      expect((await stored()).nextDueDate, DateTime(2027, 2, 15));
    });

    test('respeta la fecha que la persona escoge para el próximo pago', () async {
      await services.insert(service(due: jan15, dueDay: 15));
      await pay(await stored(), jan15, 100, next: DateTime(2027, 2, 18));

      expect((await stored()).nextDueDate, DateTime(2027, 2, 18));
      expect((await stored()).dueDay, 18);
    });

    test('pagar de nuevo un periodo eliminado que aún no sube revive la fila', () async {
      await services.insert(service(due: jan15, dueDay: 15));
      await pay(await stored(), jan15, 100);
      final first = (await all()).single;
      await expenses.markSynced(first);
      await repo.deletePayment(first);
      expect(await all(), isEmpty);
      expect((await stored()).nextDueDate, jan15);

      await pay(await stored(), jan15, 120);

      expect((await all()).single.amount, 120);
      expect((await row(first.id))![columnSyncStatus], 'pending_update');
    });
  });

  group('cobro automático de un servicio', () {
    test('crea un solo egreso por validar, con el id del periodo', () async {
      await linked();

      expect(await process(jan22), 1);
      expect(await process(jan22), 0);

      final e = (await all()).single;
      expect(e.id, serviceExpenseId('s1', jan22));
      expect(e.serviceDueDate, jan22);
      expect(e.description, 'Internet');
      expect(e.isUnconfirmedServiceCharge, isTrue);
      expect((await storedAuto()).nextRunDate, feb22);
    });

    test('si no se pregunta por el cobro, queda confirmado', () async {
      await linked(validation: false);
      await process(jan22);
      expect((await all()).single.isUnconfirmedServiceCharge, isFalse);
    });

    test('un periodo ya pagado a mano solo avanza la fecha', () async {
      final s = await linked();
      await pay(s, jan22, 91000);

      expect(await process(jan22), 0);

      expect((await all()).single.amount, 91000);
      expect((await storedAuto()).nextRunDate, feb22);
    });

    test('reconoce el pago del periodo aunque tenga un id anterior', () async {
      await linked();
      await expenses.insert(payment(jan22, 89900, id: 'viejo'));

      expect(await process(jan22), 0);
      expect((await all()).single.id, 'viejo');
    });

    test('en pausa no genera egresos', () async {
      await linked();
      await autos.update((await storedAuto()).copyWith(status: 'paused'));
      expect(await process(jan22), 0);
      expect(await all(), isEmpty);
    });

    test('un auto-pago sin servicio sigue igual que antes', () async {
      await autos.insert(auto(nextRun: jan22));
      await process(jan22);

      final e = (await all()).single;
      expect(e.id, automaticExpenseId('a1', jan22));
      expect(e.serviceId, isNull);
      expect(e.description, '[Pago automático]: Internet');
    });

    test('con un valor nuevo cambia solo el siguiente cobro', () async {
      await linked();
      await process(jan22);
      await autos.update((await storedAuto()).copyWith(amount: 94900));
      await process(feb22);

      final amounts = {for (final e in await all()) e.serviceDueDate: e.amount};
      expect(amounts, {jan22: 89900, feb22: 94900});
    });
  });

  group('validar', () {
    late Expense charge;
    setUp(() async {
      await linked();
      await process(jan22);
      charge = (await all()).single;
    });

    test('"Sí, se cobró" confirma el mismo egreso una sola vez', () async {
      expect(await repo.confirmCharge(charge), isTrue);
      expect(await repo.confirmCharge(charge, amount: 1), isFalse);

      final e = (await all()).single;
      expect(e.id, charge.id);
      expect(e.amount, 89900);
      expect(e.isUnconfirmedServiceCharge, isFalse);
      expect(e.syncStatus, 'pending_update');
    });

    test('"Fue otro valor" corrige el egreso, y el auto-pago solo si se pide', () async {
      await repo.confirmCharge(charge, amount: 94900);
      expect((await all()).single.amount, 94900);
      expect((await storedAuto()).amount, 89900);
    });

    test('"Usar este valor desde" cambia también el auto-pago', () async {
      await repo.confirmCharge(charge, amount: 94900, updateAutomaticPayment: true);
      expect((await storedAuto()).amount, 94900);
    });

    test('"No se cobró" quita solo ese egreso y deja el periodo sin pagar', () async {
      expect(await repo.discardCharge(charge), isNotNull);

      expect(await all(), isEmpty);
      expect((await stored()).nextDueDate, jan22);
      expect((await storedAuto()).nextRunDate, feb22);
      expect(await process(DateTime(2027, 1, 23)), 0);
    });

    test('un cobro confirmado no se puede descartar', () async {
      await repo.confirmCharge(charge);
      expect(await repo.discardCharge(charge), isNull);
      expect(await all(), hasLength(1));
    });

    test('pagar a mano después de "No se cobró" vuelve al ciclo automático', () async {
      await repo.discardCharge(charge);
      expect(await pay(await stored(), jan22, 90000), isTrue);

      expect((await all()).single.amount, 90000);
      expect((await stored()).nextDueDate, isNull);
      expect(await process(feb22), 1);
      expect(await all(), hasLength(2));
    });

    for (final uploaded in [false, true]) {
      final when = uploaded ? 'ya se subió' : 'no se ha subido';
      test('"Deshacer" devuelve el egreso igual si el borrado $when', () async {
        await expenses.markSynced(charge);
        final before = (await row(charge.id))!;
        final undo = (await repo.discardCharge(charge))!;
        if (uploaded) await expenses.confirmDeleted(charge.id);
        expect(await row(charge.id) == null, uploaded);

        await repo.undoDiscard(undo);

        final after = (await row(charge.id))!;
        for (final column in [
          'id', 'amount', 'date', 'payment_type', 'payment_ref', 'description',
          'service_id', 'service_due_date', 'service_validated_at', 'created_at', //
        ]) {
          expect(after[column], before[column], reason: column);
        }
        expect(after[columnSyncStatus], uploaded ? 'pending_insert' : 'pending_update');
        expect((await all()).single.isUnconfirmedServiceCharge, isTrue);
        expect((await stored()).nextDueDate, isNull);
        expect(await process(DateTime(2027, 1, 23)), 0);
        expect(await all(), hasLength(1));
      });
    }

    test('"Deshacer" un cobro que nunca se subió no lo deja como generado', () async {
      expect((await row(charge.id))!['auto_generated'], 1);
      final undo = (await repo.discardCharge(charge))!;
      await expenses.confirmDeleted(charge.id);
      await repo.undoDiscard(undo);
      // Como generado, al subir cedería ante el borrado anotado en la nube.
      expect((await row(charge.id))!['auto_generated'], 0);
    });

    test('"Deshacer" respeta un pago registrado entretanto', () async {
      final undo = (await repo.discardCharge(charge))!;
      await pay(await stored(), jan22, 90000);
      await repo.undoDiscard(undo);
      expect((await all()).single.amount, 90000);
    });
  });

  group('eliminar un pago', () {
    test('el último periodo vuelve a quedar por pagar', () async {
      await services.insert(service(due: jan15, dueDay: 15));
      await pay(await stored(), jan15, 100);
      await repo.deletePayment((await all()).single);
      expect(await all(), isEmpty);
      expect((await stored()).nextDueDate, jan15);
    });

    test('con dos pagos en el periodo, eliminar uno lo deja pagado', () async {
      await services.insert(service(due: jan15, dueDay: 15));
      await pay(await stored(), jan15, 100);
      await expenses.insert(payment(jan15, 100, id: 'repetido'));
      final next = (await stored()).nextDueDate;

      await repo.deletePayment((await all()).firstWhere((e) => e.id == 'repetido'));

      expect(isPeriodPaid(await all(), jan15), isTrue);
      expect((await stored()).nextDueDate, next);
    });

    test('eliminar un pago antiguo no mueve la próxima fecha', () async {
      await services.insert(service(due: jan15, dueDay: 15));
      await pay(await stored(), jan15, 100);
      await pay(await stored(), DateTime(2027, 2, 15), 100);
      await repo.deletePayment((await all()).firstWhere((e) => e.serviceDueDate == jan15));
      expect((await stored()).nextDueDate, DateTime(2027, 3, 15));
    });

    test('otro pago del mismo mes con otra fecha lo deja pagado', () async {
      await services.insert(service(due: jan15, dueDay: 15));
      await expenses.insert(payment(DateTime(2027, 1, 10), 100, id: 'antes'));
      await pay(await stored(), jan15, 100);
      final next = (await stored()).nextDueDate;

      await repo.deletePayment((await all()).firstWhere((e) => e.id != 'antes'));

      expect((await stored()).nextDueDate, next);
    });

    test('el último cobro de un vinculado vuelve a quedar por pagar', () async {
      await linked();
      await process(jan22);
      await repo.confirmCharge((await all()).single);

      await repo.deletePayment((await all()).single);

      expect((await stored()).nextDueDate, jan22);
      expect((await storedAuto()).nextRunDate, feb22);
      expect(await pay(await stored(), jan22, 100), isTrue);
      expect((await stored()).nextDueDate, isNull);
    });

    test('eliminar un cobro antiguo de un vinculado no lo deja por pagar', () async {
      await linked();
      await process(jan22);
      await process(feb22);

      await repo.deletePayment((await all()).firstWhere((e) => e.serviceDueDate == jan22));

      expect((await stored()).nextDueDate, isNull);
    });
  });

  group('vincular', () {
    test('la fecha y la frecuencia pasan a ser las del auto-pago', () async {
      final s = await linked();
      expect(s.automaticPaymentId, 'a1');
      expect(s.nextDueDate, isNull);
      expect(s.dueDay, 22);
      expect((await storedAuto()).nextRunDate, jan22);
    });

    test('si el periodo ya se pagó a mano, empieza en el siguiente', () async {
      await services.insert(service(due: jan15, dueDay: 15));
      await pay(await stored(), jan15, 89900);
      await repo.link(await stored(), auto(nextRun: jan22), isNew: true);
      expect((await storedAuto()).nextRunDate, feb22);
    });

    test('dos servicios no pueden usar el mismo auto-pago', () async {
      await linked();
      await services.insert(service(id: 's2', name: 'Celular'));
      expect(await repo.link(await stored('s2'), await storedAuto()), isFalse);
      expect((await stored('s2')).automaticPaymentId, isNull);
    });

    test('desvincular y eliminar el auto-pago deja el servicio manual y su historial', () async {
      final s = await linked();
      await process(jan22);
      await repo.unlink(s, deleteAutomaticPayment: true);

      final after = await stored();
      expect(after.automaticPaymentId, isNull);
      expect(after.nextDueDate, feb22);
      expect(after.estimatedAmount, 89900);
      expect(after.paymentRef, 'visa');
      expect(await autos.getAll('u1'), isEmpty);
      expect(await all(), hasLength(1));
    });

    test('conservar el auto-pago aparte lo deja cobrando sin el servicio', () async {
      final s = await linked();
      await repo.unlink(s, deleteAutomaticPayment: false);
      await process(jan22);
      expect((await all()).single.serviceId, isNull);
    });

    test('eliminar el servicio conserva sus egresos y, si se pide, quita el auto-pago', () async {
      final s = await linked();
      await process(jan22);
      await repo.deleteService(s, deleteAutomaticPayment: true);

      expect(await services.getAll('u1'), isEmpty);
      expect(await autos.getAll('u1'), isEmpty);
      expect(await all(), hasLength(1));
    });

    test('eliminar solo el servicio deja el auto-pago como estaba', () async {
      await repo.deleteService(await linked());
      expect(await autos.getAll('u1'), hasLength(1));
      await process(jan22);
      expect((await all()).single.serviceId, isNull);
    });
  });

  group('servicio en pausa con auto-pago', () {
    final nov22 = DateTime(2026, 11, 22);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    /// Servicio en pausa cuyo auto-pago dejó pasar el cobro de noviembre.
    Future<HouseholdService> paused() async {
      await services.insert(service(name: 'Internet'));
      await autos.insert(auto(nextRun: nov22));
      await repo.link(await stored(), await storedAuto());
      await repo.updateService((await stored()).copyWith(status: 'paused'));
      return stored();
    }

    Future<void> expectResumed() async {
      final a = await storedAuto();
      expect(a.nextRunDate.isBefore(today), isFalse);
      expect(a.nextRunDate.day, 22);
    }

    test('mientras está en pausa no crea egresos ni mueve la fecha', () async {
      await paused();
      expect(await process(today), 0);
      expect(await all(), isEmpty);
      expect((await storedAuto()).nextRunDate, nov22);
    });

    test('al reactivarlo sigue desde el próximo periodo, sin cobrar los que pasaron', () async {
      await repo.updateService((await paused()).copyWith(status: 'active'));
      await expectResumed();
      expect(await process(today.subtract(const Duration(days: 1))), 0);
      expect(await all(), isEmpty);
      final synced = await db.query(tableAutomaticPayments);
      expect(synced.single[columnSyncStatus], isNot('synced'));
    });

    test('editar un servicio activo no mueve un cobro atrasado', () async {
      await services.insert(service(name: 'Internet'));
      await autos.insert(auto(nextRun: nov22));
      await repo.link(await stored(), await storedAuto());
      await repo.updateService((await stored()).copyWith(name: 'Fibra'));
      expect((await stored()).name, 'Fibra');
      expect((await storedAuto()).nextRunDate, nov22);
    });

    test('al desvincularlo ni el servicio ni el auto-pago deben lo que pasó', () async {
      await repo.unlink(await paused(), deleteAutomaticPayment: false);
      await expectResumed();
      expect((await stored()).nextDueDate!.isBefore(today), isFalse);
    });

    test('al eliminar solo el servicio el auto-pago no cobra lo que pasó', () async {
      await repo.deleteService(await paused());
      await expectResumed();
    });
  });

  group('eliminar el auto-pago desde Auto-pagos', () {
    test('el servicio pasa a manual y conserva fecha, valor, cuenta y avisos', () async {
      await linked();
      await process(jan22);

      await repo.deleteAutomaticPayment('a1');

      final after = await stored();
      expect(after.automaticPaymentId, isNull);
      expect(after.nextDueDate, feb22);
      expect(after.dueDay, 22);
      expect(after.estimatedAmount, 89900);
      expect(after.paymentType, 'credit_card');
      expect(after.paymentRef, 'visa');
      expect(after.remindersEnabled, isTrue);
      expect(await autos.getAll('u1'), isEmpty);
      expect(await all(), hasLength(1));
    });

    test('si el servicio está en pausa no queda debiendo lo que pasó', () async {
      await services.insert(service(name: 'Internet'));
      await autos.insert(auto(nextRun: DateTime(2026, 11, 22)));
      await repo.link(await stored(), await storedAuto());
      await repo.updateService((await stored()).copyWith(status: 'paused'));

      await repo.deleteAutomaticPayment('a1');

      final after = await stored();
      expect(after.isPaused, isTrue);
      expect(after.nextDueDate!.isBefore(dayOf(DateTime.now())), isFalse);
      expect(after.nextDueDate!.day, 22);
    });

    test('sin servicio vinculado solo se elimina', () async {
      await autos.insert(auto(nextRun: jan22));
      await repo.deleteAutomaticPayment('a1');
      expect(await autos.getAll('u1'), isEmpty);
    });
  });

  group('traer pagos anteriores', () {
    setUp(() async {
      await services.insert(service(name: 'Internet'));
      await autos.insert(auto(nextRun: DateTime(2026, 11, 22)));
      await process(DateTime(2026, 11, 22));
      await process(DateTime(2026, 12, 22));
      await expenses.insert(Expense(
        id: 'ajeno',
        userId: 'u1',
        amount: 5000,
        date: DateTime(2026, 12, 22),
        paymentType: 'credit_card',
        paymentRef: 'visa',
        description: 'Café',
      ));
      await repo.link(await stored(), await storedAuto());
    });

    test('los marca confirmados con la fecha del cobro y no cambia nada más', () async {
      final ids = (await all()).map((e) => e.id).toSet();
      expect(await repo.previousPayments(await stored(), await storedAuto()), hasLength(2));

      expect(await repo.bringPreviousPayments(await stored(), await storedAuto()), 2);

      final brought = (await all()).where((e) => e.serviceId == 's1').toList();
      expect(
        brought.map((e) => e.serviceDueDate).toSet(),
        {DateTime(2026, 11, 22), DateTime(2026, 12, 22)},
      );
      expect(brought.every((e) => !e.isUnconfirmedServiceCharge), isTrue);
      expect(brought.every((e) => e.amount == 89900), isTrue);
      expect((await all()).map((e) => e.id).toSet(), ids);
      expect((await row('ajeno'))!['service_id'], isNull);
    });

    test('repetirlo no cambia nada', () async {
      await repo.bringPreviousPayments(await stored(), await storedAuto());
      final before = await db.query(tableExpenses, orderBy: 'id');
      expect(await repo.bringPreviousPayments(await stored(), await storedAuto()), 0);
      expect(await db.query(tableExpenses, orderBy: 'id'), before);
    });

    test('salta los meses que el servicio ya tiene', () async {
      await expenses.insert(payment(DateTime(2026, 12, 10), 90000, id: 'manual'));
      expect(await repo.bringPreviousPayments(await stored(), await storedAuto()), 1);
    });

    test('la fecha límite sale del cobro aunque alguien moviera la del egreso', () async {
      final e = (await all()).firstWhere((e) => e.date == DateTime(2026, 11, 22));
      await expenses.update(e.copyWith(description: e.description, date: DateTime(2026, 12, 3)));
      await repo.bringPreviousPayments(await stored(), await storedAuto());
      final after = (await all()).firstWhere((x) => x.id == e.id);
      expect(after.serviceDueDate, DateTime(2026, 11, 22));
      expect(after.date, DateTime(2026, 12, 3));
    });
  });

  test('editar el valor desde Egresos conserva los tres campos del servicio', () async {
    await services.insert(service(due: jan15, dueDay: 15));
    await pay(await stored(), jan15, 100);
    final e = (await all()).single;

    // Como el formulario de Egresos: arma el egreso sin saber del servicio.
    await expenses.update(Expense(
      id: e.id,
      userId: e.userId,
      amount: 250,
      date: e.date,
      paymentType: e.paymentType,
      paymentRef: e.paymentRef,
      description: e.description,
    ));

    final sent = (await expenses.getPendingForPush('u1')).single.toJson();
    expect(sent['amount'], 250);
    expect(sent['service_id'], 's1');
    expect(sent['service_due_date'], '2027-01-15');
    expect(sent['service_validated_at'], isNotNull);
  });

  group('syncThenBring', () {
    late List<String> calls;
    setUp(() => calls = []);
    Future<int?> run({bool online = true, bool fails = false, int found = 2}) => syncThenBring(
          isOnline: () async => online,
          sync: () async {
            calls.add('sync');
            if (fails) throw Exception('sin red');
          },
          bring: () async {
            calls.add('bring');
            return found;
          },
          push: () async => calls.add('push'),
        );

    test('sincroniza, trae y sube', () async {
      expect(await run(), 2);
      expect(calls, ['sync', 'bring', 'push']);
    });
    test('sin conexión no trae nada', () async {
      expect(await run(online: false), isNull);
      expect(calls, isEmpty);
    });
    test('si la sincronización falla no trae nada', () async {
      expect(await run(fails: true), isNull);
      expect(calls, ['sync']);
    });
    test('sin pagos por traer no sube nada', () async {
      expect(await run(found: 0), 0);
      expect(calls, ['sync', 'bring']);
    });
  });

  test('un auto-pago que cambia mientras sube queda pendiente', () async {
    await autos.insert(auto(nextRun: jan22));
    final pushed = (await autos.getPendingForPush('u1')).single;
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await process(jan22);

    await autos.markSynced(pushed);
    final pending = (await autos.getPendingForPush('u1')).single;
    expect(pending.nextRunDate, feb22);

    await autos.markSynced(pending);
    expect(await autos.getPendingForPush('u1'), isEmpty);
  });
}
