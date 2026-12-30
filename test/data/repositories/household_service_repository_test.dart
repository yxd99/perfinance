import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:perfinance/services/push_decision.dart';
import 'package:sqflite/sqflite.dart';

import '../../helpers/db_helper.dart';

void main() {
  late Database db;
  late HouseholdServiceRepository repo;

  setUp(() async {
    db = await openTestDatabase();
    repo = HouseholdServiceRepository(null, dbOverride: db);
  });
  tearDown(() => db.close());

  Future<HouseholdService> byKind(String kind) async =>
      (await repo.getById(basicServiceId('u', kind)))!;

  Future<void> syncAll() async {
    for (final s in await repo.getPendingForPush('u')) {
      await repo.markSynced(s);
    }
  }

  group('servicios básicos', () {
    test('se crean una vez, sin fecha y con id calculado', () async {
      await repo.ensureBasics('u');
      await repo.ensureBasics('u');

      final all = await repo.getAll('u');
      expect(all.map((s) => s.name), ['Energía', 'Agua', 'Gas natural', 'Internet']);
      expect(all.every((s) => s.nextDueDate == null && s.syncStatus == 'pending_insert'), isTrue);
      expect(all.first.id, basicServiceId('u', 'energia'));
      expect(basicServiceId('u', 'energia'), isNot(basicServiceId('otro', 'energia')));
    });

    test('uno eliminado no vuelve solo', () async {
      await repo.ensureBasics('u');
      await repo.delete(basicServiceId('u', 'gas'));
      await repo.ensureBasics('u');

      expect((await repo.getAll('u')).map((s) => s.kind), isNot(contains('gas')));
      expect(await repo.getAll('u', includeDeleted: true), hasLength(4));
    });
  });

  group('restaurar los básicos', () {
    setUp(() async {
      await repo.ensureBasics('u');
      await repo.update(
        (await byKind('gas')).copyWith(nextDueDate: DateTime(2027, 1, 18), dueDay: 18),
      );
      await repo.update((await byKind('agua')).copyWith(name: 'Acueducto', estimatedAmount: 96400));
      await repo.delete(basicServiceId('u', 'gas'));
      await syncAll();
    });

    test('la intención sobrevive al cierre y sube deleted_at vacío explícito', () async {
      await repo.restoreBasics('u');

      // Otro repositorio sobre la misma base: lo que queda tras reabrir la app.
      final reopened = HouseholdServiceRepository(null, dbOverride: db);
      final pending = (await reopened.getPendingForPush('u')).single;
      expect(pending.kind, 'gas');
      final payload = householdServicePayload(pending);
      expect(payload.containsKey('deleted_at'), isTrue);
      expect(payload['deleted_at'], isNull);
      expect(payload.containsKey('restore_pending'), isFalse);
      expect(payload['next_due_date'], isNull);

      await reopened.markSynced(pending);
      final done = await byKind('gas');
      expect(done.restorePending, isFalse);
      expect(done.syncStatus, 'synced');
      expect(householdServicePayload(done).containsKey('deleted_at'), isFalse);
    });

    test('no toca los vigentes', () async {
      await repo.restoreBasics('u');

      final agua = await byKind('agua');
      expect(agua.name, 'Acueducto');
      expect(agua.estimatedAmount, 96400);
      expect(agua.syncStatus, 'synced');
      expect(agua.restorePending, isFalse);
    });

    test('pulsar dos veces no cambia nada la segunda', () async {
      await repo.restoreBasics('u');
      final before = await db.query(tableHouseholdServices, orderBy: 'id');
      await repo.restoreBasics('u');

      expect(await db.query(tableHouseholdServices, orderBy: 'id'), before);
    });

    test('eliminarlo otra vez antes de subir quita la marca', () async {
      await repo.restoreBasics('u');
      await repo.delete(basicServiceId('u', 'gas'));

      final pending = (await repo.getPendingForPush('u')).single;
      expect(pending.restorePending, isFalse);
      expect(householdServicePayload(pending)['deleted_at'], isNotNull);
    });

    test('si cambia durante la subida, conserva la marca hasta subir lo nuevo', () async {
      await repo.restoreBasics('u');
      final pushed = (await repo.getPendingForPush('u')).single;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await repo.update((await byKind('gas')).copyWith(name: 'Gas'));
      await repo.markSynced(pushed);

      final pending = (await repo.getPendingForPush('u')).single;
      expect(pending.name, 'Gas');
      expect(pending.restorePending, isTrue);
      expect(householdServicePayload(pending).containsKey('deleted_at'), isTrue);
    });

    test('el pull no pisa una restauración pendiente', () async {
      await repo.restoreBasics('u');
      await repo.upsertFromRemote(
        HouseholdService(
          id: basicServiceId('u', 'gas'),
          userId: 'u',
          name: 'Gas natural',
          kind: 'gas',
          deletedAt: '2027-01-02T00:00:00Z',
        ),
      );

      expect((await byKind('gas')).deletedAt, isNull);
    });
  });

  group('qué se sube', () {
    test('una edición normal omite deleted_at', () async {
      await repo.ensureBasics('u');
      await repo.update((await byKind('agua')).copyWith(name: 'Acueducto'));

      expect(householdServicePayload(await byKind('agua')).containsKey('deleted_at'), isFalse);
    });

    test('lo que la persona vacía viaja como null explícito', () async {
      await repo.insert(
        HouseholdService(
          id: 's',
          userId: 'u',
          name: 'Internet',
          kind: 'internet',
          nextDueDate: DateTime(2027, 1, 22),
          dueDay: 22,
          estimatedAmount: 89900,
          paymentType: 'credit_card',
          paymentRef: 'visa',
          automaticPaymentId: 'auto',
        ),
      );
      final saved = (await repo.getById('s'))!;
      expect(saved.nextDueDate, DateTime(2027, 1, 22));
      await repo.update(
        saved.copyWith(
          nextDueDate: null,
          dueDay: null,
          estimatedAmount: null,
          paymentType: null,
          paymentRef: null,
          automaticPaymentId: null,
        ),
      );

      final payload = householdServicePayload((await repo.getById('s'))!);
      for (final column in [
        'next_due_date',
        'due_day',
        'estimated_amount',
        'payment_type',
        'payment_ref',
        'automatic_payment_id',
      ]) {
        expect(payload.containsKey(column), isTrue, reason: column);
        expect(payload[column], isNull, reason: column);
      }
      expect(payload['reminders_enabled'], isTrue);
    });
  });

  test('eliminar suelta el pago automático y nunca pide borrar la fila', () async {
    await repo.insert(
      const HouseholdService(
        id: 's',
        userId: 'u',
        name: 'Internet',
        kind: 'internet',
        automaticPaymentId: 'auto',
      ),
    );
    expect((await repo.getByAutomaticPayment('auto'))!.id, 's');
    await repo.delete('s');

    expect(await repo.getByAutomaticPayment('auto'), isNull);
    final row = (await repo.getPendingForPush('u')).single;
    expect(pushActionFor(row.syncStatus), PushAction.upsert);
  });

  test('lee lo que manda la nube: booleanos, tipo y frecuencia desconocidos', () async {
    await repo.upsertFromRemote(
      HouseholdService.fromJson({
        'id': 's',
        'user_id': 'u',
        'name': 'Alarma',
        'kind': 'seguridad',
        'frequency': 'semanal',
        'next_due_date': '2027-01-31',
        'due_day': 31,
        'estimated_amount': 50000,
        'reminders_enabled': false,
        'validation_enabled': true,
        'status': 'paused',
      }),
    );

    final s = (await repo.getById('s'))!;
    expect(s.kind, 'seguridad');
    expect(s.frequency, 'mensual');
    expect(s.nextDueDate, DateTime(2027, 1, 31));
    expect(s.remindersEnabled, isFalse);
    expect(s.validationEnabled, isTrue);
    expect(s.isPaused, isTrue);
    expect(s.syncStatus, 'synced');
  });
}
