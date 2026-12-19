import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Anota en la nube que la cuenta usó la app (`user_activity`). El servidor
/// escribe como mucho una vez cada 5 minutos. Nunca lanza ni se espera: si
/// falla, la app sigue igual.
Future<void> reportAppActivity() => recordAppActivity(
      hasSession: () => Supabase.instance.client.auth.currentSession != null,
      isOnline: () async {
        final list = await Connectivity().checkConnectivity();
        return list.isEmpty || list.any((r) => r != ConnectivityResult.none);
      },
      send: () => Supabase.instance.client.rpc<void>('record_app_activity'),
    );

/// Lógica de [reportAppActivity] sin depender de Supabase.
Future<void> recordAppActivity({
  required bool Function() hasSession,
  required Future<bool> Function() isOnline,
  required Future<void> Function() send,
  Duration timeout = const Duration(seconds: 10),
}) async {
  try {
    if (!hasSession() || !await isOnline()) return;
    await send().timeout(timeout);
  } catch (e, st) {
    ErrorReporter.capture(e, st, operation: 'activity.record');
  }
}
