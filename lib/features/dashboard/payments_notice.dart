import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/expenses/expenses_screen.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Aviso de una sola vez: los pagos ahora cuentan en el mes. Los que no tienen
/// cuenta son los anteriores a esa función, y pueden estar también como egreso.
bool shouldShowPaymentsNotice({required bool seen, required Payments payments}) =>
    !seen &&
    (payments.cardPayments.any((p) => !p.isAdjustment && p.paymentMethodId == null) ||
        payments.debtPayments.any((p) => p.paymentMethodId == null));

String _seenKey(String userId) => 'payments_notice_seen_$userId';

/// Id del usuario al que hay que avisarle; null si no toca.
final paymentsNoticeProvider = FutureProvider<String?>((ref) async {
  try {
    final user = await ref.watch(authStateProvider.future);
    if (user == null) return null;
    final payments = await ref.watch(paymentsProvider.future);
    final prefs = await SharedPreferences.getInstance();
    final seen = prefs.getBool(_seenKey(user.id)) ?? false;
    return shouldShowPaymentsNotice(seen: seen, payments: payments) ? user.id : null;
  } catch (e, st) {
    ErrorReporter.capture(e, st, operation: 'dashboard.payments_notice');
    return null;
  }
});

class PaymentsNoticeCard extends ConsumerWidget {
  const PaymentsNoticeCard({super.key});

  Future<void> _dismiss(ProviderContainer container, String userId) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_seenKey(userId), true);
      container.invalidate(paymentsNoticeProvider);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'dashboard.dismiss_payments_notice');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(paymentsNoticeProvider).valueOrNull;
    if (userId == null) return const SizedBox.shrink();
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final container = ProviderScope.containerOf(context, listen: false);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.divider),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Tus pagos de tarjetas y deudas ahora cuentan en el mes. '
              'Si también los registraste como egreso, elimina ese egreso para no contarlos dos veces.',
              style: t.bodyMedium?.copyWith(color: c.ink),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const Scaffold(body: ExpensesScreen())),
                    );
                    _dismiss(container, userId);
                  },
                  child: const Text('Ver egresos'),
                ),
                TextButton(onPressed: () => _dismiss(container, userId), child: const Text('Entendido')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
