import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/repositories/automatic_payment_repository.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/services/process_automatic_payments_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/db_helper.dart';

void main() {
  late Database db;
  late AutomaticPaymentRepository autoRepo;
  late ExpenseRepository expenseRepo;

  setUp(() async {
    db = await openTestDatabase();
    autoRepo = AutomaticPaymentRepository(null, dbOverride: db);
    expenseRepo = ExpenseRepository(null, dbOverride: db);
  });
  tearDown(() => db.close());

  AutomaticPayment payment({String status = 'active', DateTime? next}) => AutomaticPayment(
        id: 'auto-1',
        userId: 'user-1',
        paymentType: 'credit_card',
        paymentRef: 'card-1',
        amount: 89900,
        description: 'Internet',
        nextRunDate: next ?? DateTime(2027, 1, 22),
        paymentDayOfMonth: 22,
        status: status,
      );

  Future<int> process(DateTime today) =>
      processDueAutomaticPayments(autoRepo: autoRepo, userId: 'user-1', today: today);

  test('un pago en pausa no genera egresos ni avanza su fecha', () async {
    await autoRepo.insert(payment(status: 'paused'));

    expect(await process(DateTime(2027, 1, 23)), 0);

    expect(await expenseRepo.getAll('user-1'), isEmpty);
    final saved = (await autoRepo.getAll('user-1')).single;
    expect(saved.nextRunDate, DateTime(2027, 1, 22));
    expect(saved.status, 'paused');
  });

  test('un reintento tras un corte no duplica el egreso y sí avanza la fecha', () async {
    await autoRepo.insert(payment());
    expect(await process(DateTime(2027, 1, 22)), 1);
    // Corte entre crear el egreso y avanzar la fecha en una versión anterior.
    await autoRepo.updateNextRunDate('auto-1', DateTime(2027, 1, 22));

    expect(await process(DateTime(2027, 1, 22)), 0);

    expect(await expenseRepo.getAll('user-1'), hasLength(1));
    expect((await autoRepo.getAll('user-1')).single.nextRunDate, DateTime(2027, 2, 22));
  });

  test('no revive el egreso que se borró y sigue pendiente de subir', () async {
    await autoRepo.insert(payment());
    await process(DateTime(2027, 1, 22));
    final charge = (await expenseRepo.getAll('user-1')).single;
    await expenseRepo.markSynced(charge);
    await expenseRepo.delete(charge.id);
    await autoRepo.updateNextRunDate('auto-1', DateTime(2027, 1, 22));

    expect(await process(DateTime(2027, 1, 22)), 0);

    expect(await expenseRepo.getAll('user-1'), isEmpty);
  });

  test('con varios periodos atrasados cobra uno por ejecución', () async {
    await autoRepo.insert(payment());

    expect(await process(DateTime(2027, 3, 25)), 1);

    expect((await expenseRepo.getAll('user-1')).single.date, DateTime(2027, 1, 22));
    expect((await autoRepo.getAll('user-1')).single.nextRunDate, DateTime(2027, 2, 22));
  });

  group('resumedRunDateFor', () {
    DateTime resume(DateTime next, DateTime today) => resumedRunDateFor(
          frequency: 'mensual',
          dayOfMonth: 31,
          nextRunDate: next,
          today: today,
        );

    test('conserva una fecha que todavía no pasó', () {
      expect(resume(DateTime(2027, 1, 31), DateTime(2027, 1, 10)), DateTime(2027, 1, 31));
      expect(resume(DateTime(2027, 1, 31), DateTime(2027, 1, 31, 18)), DateTime(2027, 1, 31));
    });

    test('salta los periodos en pausa y respeta el día del mes', () {
      expect(resume(DateTime(2027, 1, 31), DateTime(2027, 3, 5)), DateTime(2027, 3, 31));
    });
  });

  group('syncThenProcess', () {
    Future<List<String>> run({bool should = true, Future<void> Function()? sync, int created = 1}) async {
      final steps = <String>[];
      await syncThenProcess(
        shouldSync: () async => should,
        sync: () async {
          steps.add('sync');
          await sync?.call();
          steps.add('synced');
        },
        process: () async {
          steps.add('process');
          return created;
        },
        push: () async => steps.add('push'),
        timeout: const Duration(milliseconds: 20),
      );
      return steps;
    }

    test('procesa solo cuando la sincronización terminó', () async {
      expect(await run(), ['sync', 'synced', 'process', 'push']);
    });

    test('sin conexión procesa igual', () async {
      expect(await run(should: false), ['process', 'push']);
    });

    test('si la sincronización falla o se cuelga, procesa igual', () async {
      expect(await run(sync: () => Future.error(Exception('boom'))), ['sync', 'process', 'push']);
      expect(
        await run(sync: () => Future.delayed(const Duration(milliseconds: 200))),
        ['sync', 'process', 'push'],
      );
    });

    test('sin egresos nuevos no sube nada', () async {
      expect(await run(created: 0), ['sync', 'synced', 'process']);
    });
  });

  group('AutomaticPaymentsRunner', () {
    test('al volver a la app genera solo si hay cobros por generar', () async {
      var runs = 0;
      var due = false;
      final runner = AutomaticPaymentsRunner(run: () async => runs++, hasDue: () async => due);

      await runner.resume();
      expect(runs, 0);

      due = true;
      await runner.resume();
      expect(runs, 1);
    });

    test('volver a la app mientras ya se generan no los repite', () async {
      var runs = 0;
      final gate = Completer<void>();
      final runner = AutomaticPaymentsRunner(
        run: () {
          runs++;
          return gate.future;
        },
        hasDue: () async => true,
      );

      final first = runner.start();
      final second = runner.resume();
      final third = runner.resume();
      await pumpEventQueue();
      gate.complete();
      await Future.wait<void>([first, second, third]);
      expect(runs, 1);
    });

    test('si una generación falla, la siguiente vuelve a intentar', () async {
      var runs = 0;
      final runner = AutomaticPaymentsRunner(
        run: () async {
          if (++runs == 1) throw Exception('boom');
        },
        hasDue: () async => true,
      );

      await expectLater(runner.start(), throwsException);
      await runner.resume();
      expect(runs, 2);
    });
  });
}
