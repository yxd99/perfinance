import 'package:shared_preferences/shared_preferences.dart';

/// Recuerda la cuenta del último pago de tarjeta o deuda. Va aparte de la de
/// los egresos: se suele pagar desde una cuenta distinta a la de comprar.
class LastPaymentAccountStore {
  static const _key = 'last_payment_method_id';

  Future<String?> read() async => (await SharedPreferences.getInstance()).getString(_key);

  Future<void> write(String methodId) async => (await SharedPreferences.getInstance()).setString(_key, methodId);
}
