import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/features/expenses/expense_list_formatting.dart';

enum MovementKind { expense, cardPayment, debtPayment }

/// Valor de filtro para los movimientos sin cuenta de origen.
const String kNoAccountFilterId = 'sin_cuenta';

/// Nombres por id. Tarjetas y deudas incluyen las borradas.
class MovementNames {
  const MovementNames({this.cards = const {}, this.methods = const {}, this.debts = const {}});

  final Map<String, String> cards;
  final Map<String, String> methods;
  final Map<String, String> debts;

  String card(String id) => cards[id] ?? 'Tarjeta eliminada';

  String account(String? methodId) => methodId == null ? 'Sin cuenta' : methods[methodId] ?? 'Cuenta eliminada';
}

/// Un egreso o un pago, tal como se lista y se suma.
class Movement {
  const Movement({
    required this.kind,
    required this.id,
    required this.date,
    required this.amount,
    required this.label,
    required this.accountLabel,
    this.parentId,
    this.accountId,
    this.onCreditCard = false,
    this.keyAlias,
  });

  final MovementKind kind;

  /// Id del egreso o del pago, según [kind].
  final String id;

  /// Tarjeta o deuda que recibe el pago; null en un egreso.
  final String? parentId;

  final DateTime date;
  final double amount;
  final String label;

  /// Tarjeta de la compra o cuenta de la que salió; null es «Sin cuenta».
  final String? accountId;
  final String accountLabel;

  /// Compra con tarjeta de crédito: todavía no salió plata.
  final bool onCreditCard;

  /// Alias de la API key que creó el egreso; null si se registró en la app.
  final String? keyAlias;

  bool get countsInSpent => kind != MovementKind.cardPayment;
  bool get countsInPaid => !onCreditCard;

  /// Una tarjeta trae sus compras y los pagos que se le hicieron; una cuenta, lo
  /// que salió de ella. Vacío no filtra.
  bool matchesAccounts(Set<String> ids) {
    if (ids.isEmpty) return true;
    if (kind == MovementKind.cardPayment && ids.contains(parentId)) return true;
    return ids.contains(accountId ?? kNoAccountFilterId);
  }
}

/// Une egresos y pagos, lo más reciente primero. Los ajustes de saldo no son
/// movimientos. No recorta fechas: eso lo decide quien suma o filtra.
List<Movement> buildMovements({
  required List<Expense> expenses,
  List<CardPayment> cardPayments = const [],
  List<DebtPayment> debtPayments = const [],
  MovementNames names = const MovementNames(),
}) {
  Movement fromExpense(Expense e) {
    final onCard = e.paymentType == 'credit_card';
    final account = onCard ? names.card(e.paymentRef) : names.account(e.paymentRef);
    final text = expenseRowText(e.description, account);
    return Movement(
      kind: MovementKind.expense,
      id: e.id,
      date: e.date,
      amount: e.amount,
      label: text.title,
      accountId: e.paymentRef,
      accountLabel: account,
      onCreditCard: onCard,
      keyAlias: text.keyAlias,
    );
  }

  final all = [
    for (final e in expenses) fromExpense(e),
    for (final p in cardPayments)
      if (!p.isAdjustment)
        Movement(
          kind: MovementKind.cardPayment,
          id: p.id,
          parentId: p.cardId,
          date: p.date,
          amount: p.amount,
          label: 'Pago ${names.cards[p.cardId] ?? 'de tarjeta'}',
          accountId: p.paymentMethodId,
          accountLabel: names.account(p.paymentMethodId),
        ),
    for (final p in debtPayments)
      Movement(
        kind: MovementKind.debtPayment,
        id: p.id,
        parentId: p.debtId,
        date: p.date,
        amount: p.amount,
        label: 'Pago ${names.debts[p.debtId] ?? 'de deuda'}',
        accountId: p.paymentMethodId,
        accountLabel: names.account(p.paymentMethodId),
      ),
  ];

  // Con la misma fecha se conserva el orden recibido.
  final order = List.generate(all.length, (i) => i)
    ..sort((a, b) {
      final byDate = all[b].date.compareTo(all[a].date);
      return byDate != 0 ? byDate : a.compareTo(b);
    });
  return [for (final i in order) all[i]];
}

/// Gastado y Pagado de los movimientos recibidos.
({double spent, double paid}) movementTotals(Iterable<Movement> movements) {
  var spent = 0.0;
  var paid = 0.0;
  for (final m in movements) {
    if (m.countsInSpent) spent += m.amount;
    if (m.countsInPaid) paid += m.amount;
  }
  return (spent: spent, paid: paid);
}

/// Movimientos de un mismo día (hora local).
class MovementDayGroup {
  MovementDayGroup(this.day, this.movements);
  final DateTime day;
  final List<Movement> movements;

  ({double spent, double paid}) get totals => movementTotals(movements);
}

/// Agrupa por día local, días más recientes primero; dentro del día se
/// conserva el orden recibido.
List<MovementDayGroup> groupMovementsByDay(List<Movement> movements) {
  final byDay = <DateTime, List<Movement>>{};
  for (final m in movements) {
    final d = m.date.toLocal();
    byDay.putIfAbsent(DateTime(d.year, d.month, d.day), () => []).add(m);
  }
  final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
  return [for (final d in days) MovementDayGroup(d, byDay[d]!)];
}
