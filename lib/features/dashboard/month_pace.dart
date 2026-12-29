import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/features/expenses/movement.dart';

/// Lógica pura del primer viewport del Mes: cuánto se gastó, contra qué se compara
/// y cómo se dice. Sin Flutter ni Riverpod para poder testearla sola.

const List<String> _monthNames = [
  'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
  'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre',
];

/// Nombre del mes en español con mayúscula inicial (1 = enero).
String monthNameEs(int month) => _monthNames[month - 1];

int _daysIn(int year, int month) => DateTime(year, month + 1, 0).day;

/// Gasto de una cuenta (tarjeta o medio de pago) en el mes.
class AccountSpend {
  const AccountSpend({
    required this.paymentType,
    required this.paymentRef,
    required this.total,
    required this.count,
  });

  final String paymentType;
  final String paymentRef;
  final double total;
  final int count;

  bool get isCreditCard => paymentType == 'credit_card';
}

/// Plata que salió de una cuenta en el mes; [accountId] null es «Sin cuenta».
class AccountPaid {
  const AccountPaid({
    required this.accountId,
    required this.total,
    required this.expenseCount,
    required this.paymentCount,
  });

  final String? accountId;
  final double total;
  final int expenseCount;
  final int paymentCount;
}

/// Resumen del gasto de un mes contra el mes anterior.
class MonthSpend {
  const MonthSpend({
    required this.month,
    required this.total,
    required this.count,
    required this.toSameDay,
    required this.lastMonthTotal,
    required this.lastMonthToSameDay,
    required this.dayOfMonth,
    required this.daysInMonth,
    required this.isInProgress,
    required this.byAccount,
    this.paid = 0,
    this.cardPurchases = 0,
    this.cardPayments = 0,
    this.debtPayments = 0,
    this.paidByAccount = const [],
  });

  /// Primer día del mes resumido.
  final DateTime month;

  /// Gastado: egresos y pagos a deudas con fecha en el mes.
  final double total;

  /// Cantidad de egresos, sin contar pagos.
  final int count;

  /// Gastado del mes hasta [dayOfMonth] inclusive.
  final double toSameDay;

  /// Todo el mes anterior.
  final double lastMonthTotal;

  /// Mes anterior hasta el mismo día (recortado a su último día).
  final double lastMonthToSameDay;

  /// Día transcurrido: hoy si es el mes en curso, el último si ya cerró.
  final int dayOfMonth;
  final int daysInMonth;

  /// True si es el mes en curso y todavía no terminó.
  final bool isInProgress;

  /// Cuentas con egresos en el mes, de mayor a menor gasto.
  final List<AccountSpend> byAccount;

  /// Pagado: [total] menos [cardPurchases] más [cardPayments].
  final double paid;
  final double cardPurchases;
  final double cardPayments;
  final double debtPayments;

  /// «Salió de tus cuentas», de mayor a menor y «Sin cuenta» al final.
  final List<AccountPaid> paidByAccount;

  /// «Con tarjeta de crédito».
  List<AccountSpend> get byCard => [for (final a in byAccount) if (a.isCreditCard) a];
}

/// Calcula el mes de [month] con todos los egresos y pagos locales.
MonthSpend computeMonthSpend(
  List<Expense> expenses,
  DateTime month,
  DateTime today, {
  List<CardPayment> cardPayments = const [],
  List<DebtPayment> debtPayments = const [],
}) {
  final start = DateTime(month.year, month.month, 1);
  final end = DateTime(month.year, month.month + 1, 1);
  final prevStart = DateTime(month.year, month.month - 1, 1);
  final daysInMonth = _daysIn(month.year, month.month);
  final daysInPrev = _daysIn(prevStart.year, prevStart.month);

  final isCurrent = today.year == month.year && today.month == month.month;
  final isFuture = start.isAfter(today);
  final dayOfMonth = isCurrent ? today.day : (isFuture ? 0 : daysInMonth);
  final isInProgress = isCurrent && today.day < daysInMonth;

  final sameDayEnd = DateTime(month.year, month.month, dayOfMonth + 1);
  final prevDay = dayOfMonth > daysInPrev ? daysInPrev : dayOfMonth;
  final prevSameDayEnd = DateTime(prevStart.year, prevStart.month, prevDay + 1);

  var total = 0.0;
  var count = 0;
  var toSameDay = 0.0;
  var lastTotal = 0.0;
  var lastToSameDay = 0.0;
  var paid = 0.0;
  var cardPurchases = 0.0;
  var cardPaid = 0.0;
  var debtPaid = 0.0;
  final totals = <(bool, String), double>{};
  final counts = <(bool, String), int>{};
  final outTotals = <String?, double>{};
  final outExpenses = <String?, int>{};
  final outPayments = <String?, int>{};

  // Los totales son hasta ahora: un movimiento con fecha futura no cuenta
  // todavía, igual que en Egresos con el filtro «Mes».
  final spentEnd = end.isAfter(today) ? today : end;
  final movements = buildMovements(expenses: expenses, cardPayments: cardPayments, debtPayments: debtPayments);
  for (final m in movements) {
    final d = m.date;
    if (!d.isBefore(start) && !d.isAfter(spentEnd) && d.isBefore(end)) {
      final isExpense = m.kind == MovementKind.expense;
      if (m.countsInSpent) {
        total += m.amount;
        if (d.isBefore(sameDayEnd)) toSameDay += m.amount;
      }
      if (m.countsInPaid) {
        paid += m.amount;
        outTotals[m.accountId] = (outTotals[m.accountId] ?? 0) + m.amount;
        final rows = isExpense ? outExpenses : outPayments;
        rows[m.accountId] = (rows[m.accountId] ?? 0) + 1;
      }
      if (m.onCreditCard) cardPurchases += m.amount;
      if (m.kind == MovementKind.cardPayment) cardPaid += m.amount;
      if (m.kind == MovementKind.debtPayment) debtPaid += m.amount;
      if (isExpense) {
        count++;
        final key = (m.onCreditCard, m.accountId!);
        totals[key] = (totals[key] ?? 0) + m.amount;
        counts[key] = (counts[key] ?? 0) + 1;
      }
    } else if (m.countsInSpent && !d.isBefore(prevStart) && d.isBefore(start)) {
      lastTotal += m.amount;
      if (d.isBefore(prevSameDayEnd)) lastToSameDay += m.amount;
    }
  }

  final byAccount = totals.entries.map((entry) {
    final (onCard, ref) = entry.key;
    return AccountSpend(
      paymentType: onCard ? 'credit_card' : 'payment_method',
      paymentRef: ref,
      total: entry.value,
      count: counts[entry.key]!,
    );
  }).toList()
    ..sort((a, b) => b.total.compareTo(a.total));

  final paidByAccount = [
    for (final entry in outTotals.entries)
      AccountPaid(
        accountId: entry.key,
        total: entry.value,
        expenseCount: outExpenses[entry.key] ?? 0,
        paymentCount: outPayments[entry.key] ?? 0,
      ),
  ]..sort((a, b) {
      if ((a.accountId == null) != (b.accountId == null)) return a.accountId == null ? 1 : -1;
      return b.total.compareTo(a.total);
    });

  return MonthSpend(
    month: start,
    total: total,
    count: count,
    toSameDay: toSameDay,
    lastMonthTotal: lastTotal,
    lastMonthToSameDay: lastToSameDay,
    dayOfMonth: dayOfMonth,
    daysInMonth: daysInMonth,
    isInProgress: isInProgress,
    byAccount: byAccount,
    paid: paid,
    cardPurchases: cardPurchases,
    cardPayments: cardPaid,
    debtPayments: debtPaid,
    paidByAccount: paidByAccount,
  );
}

/// Relleno del anillo: lo gastado este mes sobre todo el mes anterior, en [0, 1].
/// Sin mes anterior no hay escala y el anillo queda vacío.
double ringFraction(MonthSpend s) {
  if (s.lastMonthTotal <= 0) return 0;
  final f = s.total / s.lastMonthTotal;
  return f > 1 ? 1 : (f < 0 ? 0 : f);
}

/// Lo que dice el centro del anillo. Con mes anterior, el porcentaje que llena el
/// anillo («85%» «de octubre»), sin tope aunque el arco ya esté completo; sin mes
/// anterior no hay escala y el centro muestra el día del mes.
class RingLabel {
  const RingLabel({required this.value, required this.caption, required this.spoken});

  final String value;
  final String caption;

  /// Frase para VoiceOver.
  final String spoken;
}

RingLabel ringLabel(MonthSpend s) {
  if (s.lastMonthTotal > 0) {
    final prev = DateTime(s.month.year, s.month.month - 1, 1);
    final prevName = monthNameEs(prev.month).toLowerCase();
    final pct = (s.total / s.lastMonthTotal * 100).round();
    return RingLabel(value: '$pct%', caption: 'de $prevName', spoken: '$pct% de lo gastado en $prevName');
  }
  return RingLabel(
    value: '${s.dayOfMonth}',
    caption: 'de ${s.daysInMonth} días',
    spoken: 'Día ${s.dayOfMonth} de ${s.daysInMonth}',
  );
}

/// Día del mes en una línea aparte cuando el centro del anillo ya no lo muestra.
/// Solo en el mes en curso: en un mes cerrado no aporta.
String? ringDayLine(MonthSpend s) {
  if (s.lastMonthTotal <= 0 || !s.isInProgress) return null;
  return 'Día ${s.dayOfMonth} de ${s.daysInMonth}';
}

/// Frase de ritmo bajo el monto. En el mes en curso compara contra el mes anterior
/// hasta el mismo día; en un mes cerrado, totales contra totales.
String paceSentence(MonthSpend s) {
  final prev = DateTime(s.month.year, s.month.month - 1, 1);
  final prevName = monthNameEs(prev.month).toLowerCase();

  String compare(double current, double base, String suffix) {
    final pct = ((current - base) / base * 100).round();
    if (pct == 0) return 'Igual que $suffix';
    return pct > 0 ? '$pct% más que $suffix' : '${-pct}% menos que $suffix';
  }

  if (s.total == 0 && s.paid == 0 && s.toSameDay == 0) {
    return 'Todavía no hay movimientos en ${monthNameEs(s.month.month).toLowerCase()}';
  }

  if (s.isInProgress) {
    if (s.lastMonthToSameDay > 0) {
      return compare(s.toSameDay, s.lastMonthToSameDay, 'a esta altura de $prevName');
    }
    if (s.lastMonthTotal > 0) {
      final pct = (s.total / s.lastMonthTotal * 100).round();
      return '$pct% de lo que gastaste en $prevName';
    }
    return 'Sin gastos en $prevName para comparar';
  }
  if (s.lastMonthTotal > 0) return compare(s.total, s.lastMonthTotal, 'en $prevName');
  return 'Sin gastos en $prevName para comparar';
}

/// Estado del próximo corte de una tarjeta si cae dentro de una semana; si no, null.
String? cutOffStatus(int cutOffDay, DateTime today) {
  final day = DateTime(today.year, today.month, today.day);
  int clamp(int y, int m) {
    final last = _daysIn(y, m);
    return cutOffDay > last ? last : (cutOffDay < 1 ? 1 : cutOffDay);
  }

  var next = DateTime(day.year, day.month, clamp(day.year, day.month));
  if (next.isBefore(day)) {
    final nm = DateTime(day.year, day.month + 1, 1);
    next = DateTime(nm.year, nm.month, clamp(nm.year, nm.month));
  }
  final days = next.difference(day).inDays;
  if (days > 7) return null;
  if (days == 0) return 'Corte hoy';
  if (days == 1) return 'Corte mañana';
  return 'Corte en $days días';
}
