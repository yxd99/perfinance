import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/features/household_services/service_history.dart';

import 'fixtures.dart';

void main() {
  test('sin pagos y con uno solo no hay con qué comparar', () {
    expect(ServiceHistory.of([], 'mensual').isEmpty, isTrue);
    final one = ServiceHistory.of([payment(DateTime(2027, 1, 5), 100)], 'mensual');
    expect(one.canCompare, isFalse);
    expect(one.trendOf(0), isNull);
  });

  test('dice cuánto cambió y cómo está frente al promedio, como en el diseño', () {
    final h = ServiceHistory.of([
      payment(DateTime(2026, 7, 15), 105800),
      payment(DateTime(2026, 8, 15), 125500),
      payment(DateTime(2026, 9, 15), 126000),
      payment(DateTime(2026, 10, 15), 141500),
      payment(DateTime(2026, 11, 15), 133200),
      payment(DateTime(2026, 12, 15), 142000),
    ], 'mensual');
    expect(h.average, 129000);
    expect(h.headline(5), r'$8.800 más que en noviembre');
    expect(h.averageLine(5), r'En diciembre, $13.000 sobre tu promedio');
    expect(h.headline(3), r'$15.500 más que en septiembre');
    expect(h.trendOf(4), Trend.down);
    expect(h.gapNote, isNull);
  });

  test('solo las últimas seis barras entran, también en el promedio', () {
    final h = ServiceHistory.of([
      for (var m = 1; m <= 8; m++) payment(DateTime(2026, m, 5), m <= 2 ? 900000 : 100),
    ], 'mensual');
    expect(h.periods, hasLength(6));
    expect(h.average, 100);
    expect(h.headline(5), 'Igual que en julio');
    expect(h.averageLine(5), 'En agosto, casi igual a tu promedio');
  });

  test('un periodo sin pago es un hueco fuera del promedio', () {
    final h = ServiceHistory.of([
      payment(DateTime(2026, 9, 16), 37900),
      payment(DateTime(2026, 11, 18), 41300),
      payment(DateTime(2026, 12, 17), 38500),
    ], 'mensual');
    expect(h.periods.map((p) => p.isGap), [false, true, false, false]);
    expect(h.average.round(), 39233);
    expect(h.gapNote, 'No hay un pago registrado en octubre. No cuenta en el promedio.');
    expect(h.headline(3), r'$2.800 menos que en noviembre');
    expect(h.previousOf(2)!.month.month, 9);
  });

  test('bimestral compara con el periodo anterior, sin huecos falsos', () {
    final h = ServiceHistory.of([
      payment(DateTime(2026, 7, 10), 88700),
      payment(DateTime(2026, 9, 10), 92300),
      payment(DateTime(2026, 11, 10), 96400),
    ], 'bimestral');
    expect(h.periods, hasLength(3));
    expect(h.headline(2), r'$4.100 más que en septiembre');
  });

  test('un pago anual dice el año con el que se compara', () {
    final h = ServiceHistory.of(
        [payment(DateTime(2026, 1, 5), 100), payment(DateTime(2027, 1, 5), 90)], 'anual');
    expect(h.headline(1), r'$10 menos que en enero de 2026');
  });

  test('dos pagos en un periodo suman en su barra y se avisa', () {
    final h = ServiceHistory.of([
      payment(DateTime(2026, 12, 5), 100, id: 'a'),
      payment(DateTime(2027, 1, 5), 100, id: 'b'),
      payment(DateTime(2027, 1, 5), 100, id: 'c'),
    ], 'mensual');
    expect(h.periods.last.amount, 200);
    expect(h.average, 150);
    expect(h.repeatedNotes, ['Enero tiene 2 pagos. Si uno está repetido, elimínalo.']);
  });

  test('un cobro por validar no entra en las barras', () {
    final h = ServiceHistory.of([
      payment(DateTime(2026, 12, 5), 100),
      payment(DateTime(2027, 1, 5), 500, confirmed: false),
    ], 'mensual');
    expect(h.periods, hasLength(1));
  });
}
