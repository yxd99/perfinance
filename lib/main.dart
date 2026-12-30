import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/config/supabase_config.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/router/app_router.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/features/household_services/reminder_host.dart';
import 'package:perfinance/services/app_activity.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!SupabaseConfig.isConfigured) {
    throw StateError(
      'Faltan SUPABASE_URL y/o SUPABASE_ANON_KEY. '
      'Ejemplo: flutter run --dart-define-from-file=dart_defines.json '
      'o --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=... '
      '(plantilla en dart_defines.json.example).',
    );
  }
  await ErrorReporter.init(() async {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      anonKey: SupabaseConfig.anonKey,
    );
    final auth = Supabase.instance.client.auth;
    await ErrorReporter.setUser(
      id: auth.currentUser?.id,
      email: auth.currentUser?.email,
    );
    auth.onAuthStateChange.listen((state) {
      final user = state.session?.user;
      ErrorReporter.setUser(id: user?.id, email: user?.email);
      // Al abrir la app con sesión y al iniciar sesión.
      if (state.event == AuthChangeEvent.initialSession || state.event == AuthChangeEvent.signedIn) {
        reportAppActivity();
      }
    });
    runApp(
      ProviderScope(
        observers: [ErrorReporterProviderObserver()],
        child: const PerfinanceApp(),
      ),
    );
  });
}

class PerfinanceApp extends ConsumerStatefulWidget {
  const PerfinanceApp({super.key});

  @override
  ConsumerState<PerfinanceApp> createState() => _PerfinanceAppState();
}

class _PerfinanceAppState extends ConsumerState<PerfinanceApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: reportAppActivity);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    return ReminderHost(
      navigatorKey: router.routerDelegate.navigatorKey,
      child: MaterialApp.router(
        title: 'Perfinance',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        routerConfig: router,
      ),
    );
  }
}
