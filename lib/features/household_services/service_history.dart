import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/services/process_automatic_payments_service.dart';

/// Barras que muestra el histórico.
const int historyPeriods = 6;

/// Por debajo de esta diferencia con el promedio se dice "casi igual".
const double _almostSame = 0.02;

/// Un periodo del histórico. Sin pagos es un hueco: no cuenta en el promedio.
class HistoryPeriod {
  const HistoryPeriod(this.month, this.payments);
  final DateTime month;
  final List<Expense> payments;

  bool get isGap => payments.isEmpty;
  double get amount => payments.fold(0, (sum, p) => sum + p.amount);
}

enum Trend { up, down, same }

class ServiceHistory {
  ServiceHistory._(this.periods);

  /// Últimos periodos hasta el pago más reciente. Los cobros por validar no
  /// entran: todavía no se sabe si se hicieron.
  factory ServiceHistory.of(Iterable<Expense> payments, String frequency) {
    final byMonth = <DateTime, List<Expense>>{};
    for (final p in payments) {
      if (p.serviceDueDate == null || p.isUnconfirmedServiceCharge) continue;
      final due = p.serviceDueDate!;
      byMonth.putIfAbsent(DateTime(due.year, due.month), () => []).add(p);
    }
    final months = byMonth.keys.toList()..sort();
    final step = monthsPerPeriod(frequency);
    final periods = <HistoryPeriod>[];
    for (final month in months) {
      // Los huecos salen de la distancia entre dos pagos, así un cambio de
      // frecuencia no inventa periodos entre los pagos anteriores.
      if (periods.isNotEmpty) {
        final last = periods.last.month;
        var gap = DateTime(last.year, last.month + step);
        while (_monthsBetween(gap, month) >= step) {
          periods.add(HistoryPeriod(gap, const []));
          gap = DateTime(gap.year, gap.month + step);
        }
      }
      periods.add(HistoryPeriod(month, byMonth[month]!));
    }
    final from = periods.length > historyPeriods ? periods.length - historyPeriods : 0;
    return ServiceHistory._(periods.sublist(from));
  }

  /// Del más antiguo al más reciente; el último siempre tiene pago.
  final List<HistoryPeriod> periods;

  Iterable<HistoryPeriod> get _paid => periods.where((p) => !p.isGap);

  bool get isEmpty => periods.isEmpty;
  bool get canCompare => _paid.length > 1;

  double get average =>
      isEmpty ? 0 : _paid.fold(0.0, (sum, p) => sum + p.amount) / _paid.length;

  /// Periodo pagado anterior al de [index]; null si es el primero.
  HistoryPeriod? previousOf(int index) {
    for (var i = index - 1; i >= 0; i--) {
      if (!periods[i].isGap) return periods[i];
    }
    return null;
  }

  Trend? trendOf(int index) {
    final previous = previousOf(index);
    if (previous == null || periods[index].isGap) return null;
    final diff = (periods[index].amount - previous.amount).round();
    return diff == 0 ? Trend.same : (diff > 0 ? Trend.up : Trend.down);
  }

  /// "$8.800 más que en noviembre".
  String headline(int index, {String Function(num) money = formatPesos}) {
    final period = periods[index];
    if (period.isGap) return 'Sin pago en ${_name(period.month, null)}';
    final previous = previousOf(index);
    if (previous == null) return 'Es el primer pago que ves aquí';
    final name = _name(previous.month, period.month);
    final diff = (period.amount - previous.amount).round();
    if (diff == 0) return 'Igual que en $name';
    return '${money(diff.abs())} ${diff > 0 ? 'más' : 'menos'} que en $name';
  }

  /// "En diciembre, $13.000 sobre tu promedio".
  String averageLine(int index, {String Function(num) money = formatPesos}) {
    final period = periods[index];
    if (period.isGap) return 'No cuenta en el promedio';
    final name = capitalizeFirst('en ${_name(period.month, null)}');
    final diff = period.amount - average;
    if (diff.abs() < average * _almostSame) return '$name, casi igual a tu promedio';
    return '$name, ${money(diff.abs().round())} ${diff > 0 ? 'sobre' : 'bajo'} tu promedio';
  }

  /// Aviso de los huecos, o null si no hay.
  String? get gapNote {
    final names = [for (final p in periods) if (p.isGap) _name(p.month, null)];
    if (names.isEmpty) return null;
    if (names.length == 1) {
      return 'No hay un pago registrado en ${names.single}. No cuenta en el promedio.';
    }
    final last = names.removeLast();
    return 'No hay pagos registrados en ${names.join(', ')} y $last. No cuentan en el promedio.';
  }

  /// Avisos de periodos con más de un pago.
  List<String> get repeatedNotes => [
        for (final p in periods)
          if (p.payments.length > 1)
            '${capitalizeFirst(monthName(p.month))} tiene ${p.payments.length} pagos. '
                'Si uno está repetido, elimínalo.',
      ];

  static int _monthsBetween(DateTime a, DateTime b) =>
      (b.year - a.year) * 12 + b.month - a.month;

  /// El año solo se dice cuando hace falta: un pago anual compara enero con enero.
  static String _name(DateTime month, DateTime? comparedWith) =>
      comparedWith != null && _monthsBetween(month, comparedWith) >= 12
          ? '${monthName(month)} de ${month.year}'
          : monthName(month);
}
