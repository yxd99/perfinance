import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/repositories/card_payment_repository.dart';
import 'package:perfinance/data/repositories/debt_payment_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';

/// Pagos propios a tarjetas y deudas, incluidos los de las que se borraron. Los
/// de deudas reflejadas viven aparte y no entran.
class Payments {
  const Payments({this.cardPayments = const [], this.debtPayments = const []});

  final List<CardPayment> cardPayments;
  final List<DebtPayment> debtPayments;
}

/// Hay que invalidarlo después de cada cambio en un pago.
final paymentsProvider = FutureProvider<Payments>((ref) async {
  final user = await ref.watch(authStateProvider.future);
  if (user == null) return const Payments();
  return Payments(
    cardPayments: await ref.read(cardPaymentRepositoryProvider).getAllForUser(user.id),
    debtPayments: await ref.read(debtPaymentRepositoryProvider).getAllForUser(user.id),
  );
});
