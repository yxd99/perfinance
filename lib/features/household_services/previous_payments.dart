import 'package:perfinance/core/observability/error_reporter.dart';

/// Trae los pagos anteriores de un auto-pago solo después de sincronizar, para
/// no completar egresos que otro teléfono ya cambió. Devuelve null si no se
/// pudo sincronizar: el vínculo queda hecho y los pagos se traen después.
Future<int?> syncThenBring({
  required Future<bool> Function() isOnline,
  required Future<void> Function() sync,
  required Future<int> Function() bring,
  required Future<void> Function() push,
  Duration timeout = const Duration(seconds: 30),
}) async {
  try {
    if (!await isOnline()) return null;
    await sync().timeout(timeout);
  } catch (e, st) {
    ErrorReporter.capture(e, st, operation: 'household_services.sync_before_link');
    return null;
  }
  final brought = await bring();
  if (brought > 0) await push();
  return brought;
}
