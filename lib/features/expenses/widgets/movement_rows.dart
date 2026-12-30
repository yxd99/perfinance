import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/core/widgets/row_actions_button.dart';
import 'package:perfinance/features/accounts/account_hue_provider.dart';
import 'package:perfinance/features/expenses/movement.dart';
import 'package:perfinance/features/expenses/widgets/account_note_chip.dart';
import 'package:perfinance/features/payments/payment_history_row.dart';
import 'package:perfinance/features/payments/payment_sheet.dart';

/// Filas de movimientos, compartidas por Egresos y el detalle de una cuenta.
const double _trailingWidth = 48;

/// Monto y, si solo suma en una de las dos cifras, en cuál.
class _Amount extends StatelessWidget {
  const _Amount({required this.amount, this.note, this.ownLine = false});

  final String amount;
  final String? note;

  /// Debajo del título y alineado con él, con todo el ancho de la columna.
  final bool ownLine;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    // Con texto grande el monto se ajusta para no sacar el título de la fila.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: ownLine ? double.infinity : MediaQuery.sizeOf(context).width * 0.36,
      ),
      child: Column(
        crossAxisAlignment: ownLine ? CrossAxisAlignment.start : CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              amount,
              maxLines: 1,
              style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600, fontFeatures: kTabularFigures),
            ),
          ),
          if (note != null)
            Text(
              note!,
              textAlign: ownLine ? TextAlign.start : TextAlign.end,
              style: t.bodySmall?.copyWith(color: c.textMuted),
            ),
        ],
      ),
    );
  }
}

/// Encabezado de día; muestra las dos cifras solo cuando difieren.
class MovementDayHeader extends StatelessWidget {
  const MovementDayHeader({super.key, required this.label, required this.totals, required this.hideValues});

  final String label;
  final ({double spent, double paid}) totals;
  final bool hideValues;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    String money(double v) => '\$${formatCurrencyDisplay(v, hideValues)}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            Expanded(child: Text(label, style: t.titleSmall?.copyWith(color: c.ink))),
            const SizedBox(width: 8),
            Flexible(
              flex: 3,
              child: Text(
                totals.spent == totals.paid
                    ? money(totals.spent)
                    : 'Gastado ${money(totals.spent)} · Pagado ${money(totals.paid)}',
                textAlign: TextAlign.end,
                style: t.bodySmall?.copyWith(color: c.textMuted, fontFeatures: kTabularFigures),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pago a una tarjeta o deuda; tocarlo abre su hoja de edición.
class PaymentMovementRow extends StatelessWidget {
  const PaymentMovementRow({super.key, required this.movement, required this.methodNames, required this.hideValues});

  final Movement movement;

  /// null mientras cargan las cuentas.
  final Map<String, String>? methodNames;
  final bool hideValues;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final source = paymentSourceText(movement.accountId, methodNames) ?? '';
    final amount = '\$${formatCurrencyDisplay(movement.amount, hideValues)}';
    final note = movement.countsInSpent ? null : 'Solo en Pagado';
    void open() => showEditPaymentSheet(
          context,
          kind: movement.kind,
          parentId: movement.parentId!,
          paymentId: movement.id,
        );

    return Semantics(
      container: true,
      button: true,
      label: '${movement.label}, $source, ${hideValues ? 'monto oculto' : amount}. '
          '${note == null ? '' : '$note. '}Editar el pago',
      excludeSemantics: true,
      onTap: open,
      child: InkWell(
        onTap: open,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle),
                  child: Icon(CupertinoIcons.arrow_up_right, size: 15, color: c.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(movement.label, style: t.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Text(
                        source,
                        style: t.bodySmall?.copyWith(color: c.textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _Amount(amount: amount, note: note),
                SizedBox(
                  width: _trailingWidth,
                  child: Icon(CupertinoIcons.chevron_right, size: 18, color: c.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Fila de un egreso.
class ExpenseMovementRow extends ConsumerWidget {
  const ExpenseMovementRow({
    super.key,
    required this.movement,
    required this.hideValues,
    required this.onTap,
    this.confirmDelete,
    this.onDeleted,
    this.serviceIcon,
  });

  final Movement movement;
  final bool hideValues;
  final VoidCallback onTap;

  /// Sin borrado la fila solo se edita.
  final Future<bool> Function()? confirmDelete;
  final VoidCallback? onDeleted;

  /// Solo en el pago de un servicio del hogar: va antes de la cuenta.
  final IconData? serviceIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final title = movement.label;
    final amount = '\$${formatCurrencyDisplay(movement.amount, hideValues)}';
    final note = movement.onCreditCard ? 'Solo en Gastado' : null;
    // Con texto grande el monto baja a su propia línea para que el marcador y la
    // cuenta se alcancen a leer.
    final largeText = MediaQuery.textScalerOf(context).scale(100) > 115;
    final confirm = confirmDelete;
    final deleted = onDeleted;
    final canDelete = confirm != null && deleted != null;

    final content = Material(
      color: c.canvas,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: Center(child: AccountNoteChip(color: ref.accountHue(context, movement.accountId!))),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, style: t.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      LayoutBuilder(
                        builder: (context, constraints) => Row(
                          children: [
                            if (movement.keyAlias case final alias?) ...[
                              // El marcador cede antes que la cuenta.
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: clampDouble(constraints.maxWidth - 6 - 64, 0, 150),
                                ),
                                child: _KeyMarker(alias),
                              ),
                              const SizedBox(width: 6),
                            ],
                            if (serviceIcon case final icon?) ...[
                              Icon(icon, size: 13, color: c.accent),
                              const SizedBox(width: 4),
                            ],
                            Expanded(
                              child: Text.rich(
                                TextSpan(children: [
                                  if (serviceIcon != null) ...[
                                    TextSpan(
                                      text: 'Servicio',
                                      style: TextStyle(color: c.accent, fontWeight: FontWeight.w600),
                                    ),
                                    const TextSpan(text: ' · '),
                                  ],
                                  TextSpan(text: movement.accountLabel),
                                ]),
                                style: t.bodySmall?.copyWith(color: c.textMuted),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (largeText) _Amount(amount: amount, note: note, ownLine: true),
                    ],
                  ),
                ),
                if (!largeText) ...[const SizedBox(width: 12), _Amount(amount: amount, note: note)],
                if (canDelete)
                  RowActionsButton(
                    title: title,
                    actions: [
                      RowAction(label: 'Editar', icon: CupertinoIcons.pencil, onSelected: onTap),
                      RowAction(
                        label: 'Eliminar',
                        icon: CupertinoIcons.trash,
                        destructive: true,
                        onSelected: () async {
                          if (await confirm()) deleted();
                        },
                      ),
                    ],
                  )
                else
                  const SizedBox(width: _trailingWidth),
              ],
            ),
          ),
        ),
      ),
    );
    if (!canDelete) return content;

    return Semantics(
      container: true,
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Eliminar egreso'): () async {
          if (await confirm()) deleted();
        },
      },
      child: Dismissible(
        key: ValueKey('dismiss-${movement.id}'),
        direction: DismissDirection.endToStart,
        confirmDismiss: (_) => confirm(),
        onDismissed: (_) => deleted(),
        background: Container(
          color: c.danger,
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Icon(CupertinoIcons.trash, color: c.onDanger, semanticLabel: 'Eliminar'),
        ),
        child: content,
      ),
    );
  }
}

class _KeyMarker extends StatelessWidget {
  const _KeyMarker(this.alias);

  final String alias;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: c.divider),
      ),
      child: Text(
        alias,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: c.textMuted),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
