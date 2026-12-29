import 'package:flutter/material.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/features/expenses/movement.dart';

/// «Por qué son distintas»: de Gastado se llega a Pagado.
class SpentPaidBreakdown extends StatelessWidget {
  const SpentPaidBreakdown({
    super.key,
    required this.spent,
    required this.cardPurchases,
    required this.cardPayments,
    required this.paid,
    required this.hideValues,
    required this.noPaymentsNote,
    this.titleStyle,
  });

  factory SpentPaidBreakdown.of(
    List<Movement> movements, {
    required bool hideValues,
    required String noPaymentsNote,
    TextStyle? titleStyle,
  }) {
    final totals = movementTotals(movements);
    double sum(bool Function(Movement) test) => movements.where(test).fold(0, (s, m) => s + m.amount);
    return SpentPaidBreakdown(
      spent: totals.spent,
      cardPurchases: sum((m) => m.onCreditCard),
      cardPayments: sum((m) => m.kind == MovementKind.cardPayment),
      paid: totals.paid,
      hideValues: hideValues,
      noPaymentsNote: noPaymentsNote,
      titleStyle: titleStyle,
    );
  }

  final double spent;
  final double cardPurchases;
  final double cardPayments;
  final double paid;
  final bool hideValues;

  /// Se lee en «Pagos a tarjetas» cuando no hay ninguno.
  final String noPaymentsNote;
  final TextStyle? titleStyle;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;

    Widget row(String sign, String label, double value, {String? note, bool strong = false}) {
      final style = t.bodyMedium?.copyWith(color: c.ink, fontWeight: strong ? FontWeight.w700 : FontWeight.w400);
      return MergeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 20, child: Text(sign, style: style?.copyWith(fontWeight: FontWeight.w700))),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label, style: style),
                    if (note != null) Text(note, style: t.bodySmall?.copyWith(color: c.textMuted)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.36),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '\$${formatCurrencyDisplay(value, hideValues)}',
                    maxLines: 1,
                    style: style?.copyWith(
                      fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
                      fontFeatures: kTabularFigures,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text('Por qué son distintas', style: titleStyle ?? t.titleSmall?.copyWith(color: c.ink)),
        ),
        const SizedBox(height: 4),
        row('', 'Gastado', spent),
        row('−', 'Compras con tarjeta', cardPurchases, note: 'Aún no salen de tus cuentas'),
        row(
          '+',
          'Pagos a tarjetas',
          cardPayments,
          note: cardPayments == 0 ? noPaymentsNote : 'Esas compras ya contaron en gastado',
        ),
        Divider(height: 8, color: c.divider),
        row('=', 'Pagado', paid, strong: true),
      ],
    );
  }
}
