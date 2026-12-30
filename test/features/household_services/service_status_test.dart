import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/services/process_automatic_payments_service.dart';

import 'fixtures.dart';

void main() {
  final today = DateTime(2027, 1, 14);

  ServiceStage stageOf(ServiceStatus s) => s.stage;

  group('fecha siguiente', () {
    test('el día 31 pasa por febrero y vuelve al 31', () {
      final s = service(due: DateTime(2027, 1, 31));
      final feb = nextDueDateAfter(s, DateTime(2027, 1, 31));
      expect(feb, DateTime(2027, 2, 28));
      expect(nextDueDateAfter(s, feb), DateTime(2027, 3, 31));
    });

    test('bimestral avanza y retrocede dos meses', () {
      expect(
          nextRunDateFor(frequency: 'bimestral', dayOfMonth: 31, from: DateTime(2026, 12, 31)),
          DateTime(2027, 2, 28));
      expect(
          previousRunDateFor(
              frequency: 'bimestral', dayOfMonth: 31, nextRunDate: DateTime(2027, 2, 28)),
          DateTime(2026, 12, 31));
    });

    test('se salta los periodos que ya tienen egreso', () {
      final s = service(due: DateTime(2027, 1, 15));
      final paid = [payment(DateTime(2027, 2, 15), 1)];
      expect(nextUnpaidDueDate(s, DateTime(2027, 1, 15), paid), DateTime(2027, 3, 15));
    });
  });

  group('situación de un servicio', () {
    test('sin fecha está por completar', () {
      expect(stageOf(ServiceStatus.of(service: service(), payments: [], today: today)),
          ServiceStage.toComplete);
    });

    test('vencido desde el día siguiente, no el mismo día', () {
      ServiceStage at(int day) => stageOf(ServiceStatus.of(
          service: service(due: DateTime(2027, 1, day)), payments: [], today: today));
      expect(at(13), ServiceStage.overdue);
      expect(at(14), ServiceStage.toPay);
      expect(at(15), ServiceStage.toPay);
    });

    test('pagado este mes, con la siguiente fecha en otro mes', () {
      final s = ServiceStatus.of(
        service: service(due: DateTime(2027, 2, 8)),
        payments: [payment(DateTime(2027, 1, 8), 45000)],
        today: today,
      );
      expect(s.stage, ServiceStage.paid);
      expect(s.isDueThisMonth, isFalse);
    });

    test('si el pago del periodo llegó de otro teléfono, la fecha vieja no lo deja vencido', () {
      final s = ServiceStatus.of(
        service: service(due: DateTime(2027, 1, 8)),
        payments: [payment(DateTime(2027, 1, 8), 45000)],
        today: today,
      );
      expect(s.stage, ServiceStage.paid);
      expect(s.dueDate, DateTime(2027, 2, 8));
    });

    test('dos egresos de un periodo cuentan como un pago y suman los dos', () {
      final s = ServiceStatus.of(
        service: service(due: DateTime(2027, 2, 8)),
        payments: [
          payment(DateTime(2027, 1, 8), 45000, id: 'x'),
          payment(DateTime(2027, 1, 8), 45000, id: 'y'),
        ],
        today: today,
      );
      final month = ServicesMonth([s]);
      expect(month.paidCount, 1);
      expect(month.count, 1);
      expect(month.paidAmount, 90000);
    });

    test('vinculado se cobra solo en la fecha del auto-pago', () {
      final s = ServiceStatus.of(
        service: service(autoId: 'a1'),
        payments: [],
        today: today,
        autoPayment: auto(nextRun: DateTime(2027, 1, 22)),
      );
      expect(s.stage, ServiceStage.autoCharge);
      expect(s.chargesAlone, isTrue);
      expect(s.expectedAmount, 89900);
    });

    test('un cobro que no se hizo se puede pagar a mano', () {
      final s = ServiceStatus.of(
        service: service(autoId: 'a1', due: DateTime(2027, 1, 10)),
        payments: [],
        today: today,
        autoPayment: auto(nextRun: DateTime(2027, 2, 10)),
      );
      expect(s.stage, ServiceStage.overdue);
      expect(s.chargesAlone, isFalse);
    });

    test('por validar gana, y no suma como pagado', () {
      final s = ServiceStatus.of(
        service: service(autoId: 'a1'),
        payments: [payment(DateTime(2027, 1, 13), 89900, confirmed: false)],
        today: today,
        autoPayment: auto(nextRun: DateTime(2027, 2, 13)),
      );
      final month = ServicesMonth([s]);
      expect(s.stage, ServiceStage.toValidate);
      expect(s.toValidate?.amount, 89900);
      expect([month.paidCount, month.count], [0, 1]);
      expect([month.paidAmount, month.toValidateAmount, month.pendingAmount], [0, 89900, 0]);
    });

    test('el auto-pago en pausa y el servicio en pausa no cuentan por pagar', () {
      final linked = ServiceStatus.of(
        service: service(autoId: 'a1'),
        payments: [],
        today: today,
        autoPayment: auto(nextRun: DateTime(2027, 1, 22), status: 'paused'),
      );
      final manual = ServiceStatus.of(
          service: service(due: DateTime(2027, 1, 1), status: 'paused'), payments: [], today: today);
      expect(ServicesMonth([linked, manual]).count, 0);
      expect(ServicesMonth([linked, manual]).paused, hasLength(2));
    });

    test('con el auto-pago eliminado queda como servicio manual', () {
      final s = ServiceStatus.of(
          service: service(autoId: 'a1', due: DateTime(2027, 1, 22)), payments: [], today: today);
      expect(s.isLinked, isFalse);
      expect(s.stage, ServiceStage.toPay);
    });
  });

  test('totales del mes de la pantalla aprobada', () {
    ServiceStatus toPay(String id, int day, double estimate) => ServiceStatus.of(
        service: service(id: id, due: DateTime(2027, 1, day), estimate: estimate),
        payments: [],
        today: today);
    ServiceStatus paid(String id, int day, double amount) => ServiceStatus.of(
        service: service(id: id, due: DateTime(2027, 2, day)),
        payments: [payment(DateTime(2027, 1, day), amount, serviceId: id)],
        today: today);
    final month = ServicesMonth([
      toPay('energia', 15, 142000),
      paid('arriendo', 5, 320000),
      toPay('agua', 12, 96400),
      paid('celular', 8, 45000),
      toPay('gas', 18, 38500),
      ServiceStatus.of(
        service: service(id: 'internet', autoId: 'a1'),
        payments: [],
        today: today,
        autoPayment: auto(nextRun: DateTime(2027, 1, 22)),
      ),
      toPay('predial', 45, 1), // 14 de febrero: no es de este mes
    ]);
    expect([month.paidCount, month.count], [2, 6]);
    expect([month.paidAmount, month.pendingAmount], [365000, 366800]);
    expect(month.overdue.map((s) => s.service.id), ['agua']);
    expect(month.upcoming.map((s) => s.service.id), ['energia', 'gas', 'internet', 'predial']);
    expect(month.paid.map((s) => s.service.id), ['celular', 'arriendo']);
  });
}
