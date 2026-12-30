import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/features/household_services/service_reminders.dart';
import 'package:perfinance/features/household_services/service_status.dart';

import 'fixtures.dart';

void main() {
  final now = DateTime(2027, 1, 10, 8);

  List<PlannedReminder> plan(
    HouseholdService s, {
    AutomaticPayment? autoPayment,
    List<Expense> payments = const [],
    ReminderSettings settings = const ReminderSettings(),
    DateTime? at,
  }) =>
      planReminders(
        services: [
          ServiceStatus.of(
              service: s, payments: payments, today: at ?? now, autoPayment: autoPayment),
        ],
        settings: settings,
        now: at ?? now,
      );

  test('avisa tres días antes, el día límite y al día siguiente, a las 9', () {
    final r = plan(service(name: 'Gas natural', kind: 'gas', due: DateTime(2027, 1, 18)));
    expect(r.map((e) => e.when),
        [DateTime(2027, 1, 15, 9), DateTime(2027, 1, 18, 9), DateTime(2027, 1, 19, 9)]);
    expect(r.map((e) => e.title),
        ['Gas natural vence en 3 días', 'Gas natural vence hoy', 'Gas natural está vencido']);
    expect(r.map((e) => e.body), [
      'Lunes 18 de enero.',
      'Toca para registrar el pago.',
      'La fecha límite era el 18 de enero.',
    ]);
  });

  test('concuerda el género y no lo adivina con un nombre propio', () {
    expect(plan(service(name: 'Agua', kind: 'agua', due: DateTime(2027, 1, 12))).last.title,
        'Agua está vencida');
    expect(plan(service(name: 'Natillera', kind: 'otro', due: DateTime(2027, 1, 12))).last.title,
        'Natillera venció ayer');
  });

  test('no programa lo que ya pasó', () {
    final due = service(due: DateTime(2027, 1, 10));
    expect(plan(due), hasLength(2));
    expect(plan(due, at: DateTime(2027, 1, 10, 9)), hasLength(1));
  });

  test('el valor va solo si se elige mostrarlo', () {
    final s = service(due: DateTime(2027, 1, 18), estimate: 142000);
    expect(plan(s).any((r) => r.body.contains(r'$')), isFalse);
    expect(plan(s, settings: const ReminderSettings(showAmount: true)).first.body,
        r'Cerca de $142.000. Lunes 18 de enero.');
  });

  test('respeta cada interruptor', () {
    final s = service(due: DateTime(2027, 1, 18));
    const off = ReminderSettings(daysBefore: 0, onDueDate: false, whenOverdue: false);
    expect(plan(s, settings: off), isEmpty);
    expect(plan(service(due: DateTime(2027, 1, 18), reminders: false)), isEmpty);
    expect(plan(service(due: DateTime(2027, 1, 18), status: 'paused')), isEmpty);
    expect(plan(service()), isEmpty);
  });

  test('un servicio que se cobra solo pregunta al día siguiente y no avisa la fecha límite', () {
    final s = service(name: 'Internet', kind: 'internet', autoId: 'a1');
    final r = plan(s, autoPayment: auto(nextRun: DateTime(2027, 1, 22)));
    expect(r.map((e) => e.when),
        [DateTime(2027, 1, 23, 9), DateTime(2027, 2, 23, 9), DateTime(2027, 3, 23, 9)]);
    expect(r.first.title, 'Valida si se hizo el pago');
    expect(r.first.body, 'Internet se cobraba ayer, 22 de enero. Toca para confirmarlo.');
  });

  test('sin validación, o con el auto-pago en pausa, no pregunta', () {
    final a = auto(nextRun: DateTime(2027, 1, 22));
    expect(plan(service(autoId: 'a1', validation: false), autoPayment: a), isEmpty);
    expect(
        plan(service(autoId: 'a1'),
            autoPayment: a, settings: const ReminderSettings(validateCharges: false)),
        isEmpty);
    expect(
        plan(service(autoId: 'a1'),
            autoPayment: auto(nextRun: DateTime(2027, 1, 22), status: 'paused')),
        isEmpty);
  });

  test('la pregunta por un cobro ya registrado sigue pendiente', () {
    final r = plan(
      service(autoId: 'a1'),
      autoPayment: auto(nextRun: DateTime(2027, 2, 10)),
      payments: [payment(DateTime(2027, 1, 10), 89900, confirmed: false)],
    );
    expect(r.first.when, DateTime(2027, 1, 11, 9));
  });

  test('un cobro que no se hizo vuelve a avisar como pago a mano', () {
    final r = plan(
      service(autoId: 'a1', due: DateTime(2027, 1, 12)),
      autoPayment: auto(nextRun: DateTime(2027, 2, 12)),
    );
    expect(r.map((e) => e.title), contains('Energía vence hoy'));
  });

  test('no pasa del límite de avisos del sistema y deja los más cercanos', () {
    final many = [
      for (var i = 0; i < 40; i++)
        ServiceStatus.of(
            service: service(id: 's$i', due: DateTime(2027, 1, 15 + i)),
            payments: const [],
            today: now),
    ];
    final r = planReminders(services: many, settings: const ReminderSettings(), now: now);
    expect(r, hasLength(maxPlannedReminders));
    expect(r.first.when, DateTime(2027, 1, 12, 9));
  });
}
