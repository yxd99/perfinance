import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/features/expenses/movement.dart';

import '../../helpers/payment_spending_sample.dart';

const _names = MovementNames(cards: sampleCardNames, methods: sampleMethodNames, debts: sampleDebtNames);

List<Movement> _sample() => buildMovements(
      expenses: sampleExpenses,
      cardPayments: sampleCardPayments,
      debtPayments: sampleDebtPayments,
      names: _names,
    );

Movement _byId(String id) => _sample().singleWhere((m) => m.id == id);

({double spent, double paid}) _totals(Set<String> filter) =>
    movementTotals(_sample().where((m) => m.matchesAccounts(filter)));

void main() {
  group('totales del diseño', () {
    test('sin filtro: Gastado 1.710.000 y Pagado 1.630.000', () {
      expect(_totals({}), (spent: 1710000.0, paid: 1630000.0));
    });
    test('filtro Débito: lo que salió de esa cuenta', () {
      expect(_totals({'debit'}), (spent: 875000.0, paid: 1225000.0));
    });
    test('filtro Visa: sus compras y los pagos que se le hicieron', () {
      expect(_totals({'visa'}), (spent: 430000.0, paid: 350000.0));
      expect(
        _sample().where((m) => m.matchesAccounts({'visa'})).map((m) => m.id),
        ['visa-25', 'groceries', 'visa-15', 'headphones'],
      );
    });
    test('filtro Sin cuenta: solo los pagos sin origen', () {
      expect(_totals({kNoAccountFilterId}), (spent: 220000.0, paid: 220000.0));
    });
    test('varios filtros no cuentan dos veces el mismo movimiento', () {
      expect(_totals({'debit', 'visa'}), (spent: 1305000.0, paid: 1225000.0));
    });
  });

  group('buildMovements', () {
    test('ordena por fecha, lo más reciente primero', () {
      final list = _sample();
      expect(list, hasLength(14));
      expect(list.first.date, DateTime(2026, 12, 25));
      expect(list.last.id, 'rent');
    });

    test('compra con tarjeta: cuenta en Gastado y no en Pagado', () {
      final m = _byId('headphones');
      expect(m.kind, MovementKind.expense);
      expect(m.parentId, isNull);
      expect(m.accountId, 'visa');
      expect(m.onCreditCard, isTrue);
      expect(m.label, 'Audífonos');
      expect(m.accountLabel, 'Visa');
      expect((m.countsInSpent, m.countsInPaid), (true, false));
    });

    test('pago a tarjeta: solo en Pagado, con la tarjeta como padre', () {
      final m = _byId('visa-25');
      expect(m.kind, MovementKind.cardPayment);
      expect(m.parentId, 'visa');
      expect(m.accountId, 'debit');
      expect(m.label, 'Pago Visa');
      expect(m.accountLabel, 'Débito');
      expect((m.countsInSpent, m.countsInPaid), (false, true));
    });

    test('pago de deuda: en las dos cifras; sin origen dice «Sin cuenta»', () {
      final m = _byId('moto-2');
      expect(m.kind, MovementKind.debtPayment);
      expect(m.parentId, 'moto');
      expect(m.accountId, isNull);
      expect(m.label, 'Pago Préstamo moto');
      expect(m.accountLabel, 'Sin cuenta');
      expect((m.countsInSpent, m.countsInPaid), (true, true));
    });

    test('un ajuste de saldo no es un movimiento', () {
      final list = buildMovements(expenses: const [], cardPayments: [
        CardPayment(id: 'adj', cardId: 'visa', amount: 20000, date: DateTime(2026, 12, 1), isAdjustment: true),
      ]);
      expect(list, isEmpty);
    });

    test('cuenta o tarjeta que ya no existe: sigue contando con un nombre claro', () {
      final list = buildMovements(
        expenses: [
          Expense(id: 'a', userId: 'u', amount: 1, date: DateTime(2026, 12, 3), paymentType: 'payment_method', paymentRef: 'gone'),
          Expense(id: 'b', userId: 'u', amount: 2, date: DateTime(2026, 12, 2), paymentType: 'credit_card', paymentRef: 'old'),
        ],
        cardPayments: [
          CardPayment(id: 'c', cardId: 'old', amount: 4, date: DateTime(2026, 12, 1), paymentMethodId: 'gone'),
        ],
      );
      expect(list.map((m) => m.accountLabel), ['Cuenta eliminada', 'Tarjeta eliminada', 'Cuenta eliminada']);
      expect(list.map((m) => m.label), ['Cuenta eliminada', 'Tarjeta eliminada', 'Pago de tarjeta']);
      expect(movementTotals(list), (spent: 3.0, paid: 5.0));
    });

    test('un egreso de Wallet muestra el comercio sin el prefijo', () {
      final m = buildMovements(expenses: [
        Expense(id: 'w', userId: 'u', amount: 1, date: DateTime(2026, 12, 1), paymentType: 'credit_card', paymentRef: 'visa', description: '[Wallet]: Éxito'),
      ], names: _names).single;
      expect(m.label, 'Éxito');
      expect(m.keyAlias, 'Wallet');
    });
  });

  test('agrupa por día local, días más recientes primero, con las dos cifras del día', () {
    Movement m(String id, DateTime date, {bool onCard = false}) => Movement(
          kind: MovementKind.expense,
          id: id,
          date: date,
          amount: 200,
          label: id,
          accountLabel: '',
          onCreditCard: onCard,
        );
    final groups = groupMovementsByDay([
      m('a', DateTime(2026, 11, 15, 8)),
      m('b', DateTime(2026, 11, 17)),
      m('c', DateTime(2026, 11, 15, 20), onCard: true),
    ]);
    expect(groups.map((g) => g.day), [DateTime(2026, 11, 17), DateTime(2026, 11, 15)]);
    expect(groups.last.movements.map((e) => e.id), ['a', 'c']);
    expect(groups.last.totals, (spent: 400.0, paid: 200.0));
    expect(groupMovementsByDay(const []), isEmpty);
  });
}
