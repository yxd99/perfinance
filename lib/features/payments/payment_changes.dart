import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/providers/hide_values_provider.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/data/repositories/card_payment_repository.dart';
import 'package:perfinance/data/repositories/debt_payment_repository.dart';
import 'package:perfinance/features/credit_cards/credit_card_payments_provider.dart';
import 'package:perfinance/features/dashboard/dashboard_provider.dart';
import 'package:perfinance/features/debts/debts_provider.dart';
import 'package:perfinance/features/expenses/movement.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:perfinance/services/sync_service.dart';

/// Parte del nombre de la operación que se reporta.
String paymentArea(MovementKind kind) => kind == MovementKind.cardPayment ? 'credit_cards' : 'debts';

/// Refresca lo que depende de los pagos y sube el cambio. Recibe el contenedor
/// porque quien lo llama puede haberse cerrado mientras se guardaba.
void refreshAfterPaymentChange(ProviderContainer container, {required MovementKind kind, required String parentId}) {
  container.invalidate(paymentsProvider);
  container.invalidate(dashboardDebtProvider);
  if (kind == MovementKind.cardPayment) {
    container.invalidate(cardPaymentsByCardProvider(parentId));
    container.invalidate(dashboardMinPaymentSummaryProvider);
  } else {
    container.invalidate(debtsListProvider);
    container.invalidate(filteredDebtsWithPaidProvider);
  }
  container.read(syncServiceProvider).pushPendingIfOnline().catchError(
        (Object e, StackTrace st) => ErrorReporter.capture(e, st, operation: '${paymentArea(kind)}.push'),
      );
}

/// Pide confirmar y elimina un pago. Devuelve null si se canceló y false si no
/// se pudo eliminar (ya reportado).
Future<bool?> confirmAndDeletePayment(
  BuildContext context, {
  required MovementKind kind,
  required String parentId,
  required String paymentId,
  required double amount,
  required DateTime date,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final hideValues = container.read(hideValuesProvider).value ?? false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Eliminar pago'),
      content: Text(
        '¿Eliminar el pago de \$${formatCurrencyDisplay(amount, hideValues)} del ${formatDisplayDate(date)}?',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: ctx.colors.danger, foregroundColor: ctx.colors.onDanger),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (ok != true) return null;
  try {
    if (kind == MovementKind.cardPayment) {
      await container.read(cardPaymentRepositoryProvider).markPendingDelete(paymentId);
    } else {
      await container.read(debtPaymentRepositoryProvider).delete(paymentId);
    }
  } catch (e, st) {
    ErrorReporter.capture(
      e,
      st,
      operation: '${paymentArea(kind)}.delete_payment',
      details: {'payment_id': paymentId},
    );
    return false;
  }
  refreshAfterPaymentChange(container, kind: kind, parentId: parentId);
  return true;
}
