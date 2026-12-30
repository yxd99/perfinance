import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/household_services/service_detail_screen.dart';
import 'package:perfinance/features/household_services/service_reminders.dart';
import 'package:perfinance/features/household_services/service_reminders_provider.dart';
import 'package:perfinance/services/reminder_scheduler.dart';

/// Mantiene los avisos del teléfono al día y abre el servicio al tocar uno.
class ReminderHost extends ConsumerStatefulWidget {
  const ReminderHost({super.key, required this.navigatorKey, required this.child});

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  ConsumerState<ReminderHost> createState() => _ReminderHostState();
}

class _ReminderHostState extends ConsumerState<ReminderHost> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    ref.listenManual(
      authStateProvider,
      (_, user) {
        if (user.isLoading || !user.hasValue) return;
        final reopened = ref
            .read(reminderSchedulerProvider)
            .userChanged(signedIn: user.requireValue != null);
        if (reopened) ref.invalidate(plannedRemindersProvider);
      },
      fireImmediately: true,
    );
    ref.listenManual<AsyncValue<List<PlannedReminder>>>(
      plannedRemindersProvider,
      (_, plan) {
        if (plan.isLoading || !plan.hasValue) return;
        ref.read(reminderSchedulerProvider).replace(plan.requireValue);
      },
      fireImmediately: true,
    );
    _start();
  }

  Future<void> _start() async {
    try {
      final notifications = ref.read(reminderNotificationsProvider);
      await notifications.initialize(_open);
      final launchedBy = await notifications.launchServiceId();
      if (launchedBy == null || !mounted) return;
      await ref.read(authStateProvider.future);
      // El navegador aún no existe en el primer arranque.
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) await _open(launchedBy);
    } catch (e, st) {
      if (mounted) ref.read(reminderReportProvider)(e, st, 'reminders.start');
    }
  }

  Future<void> _open(String serviceId) async {
    if (!mounted || await ref.read(authStateProvider.future) == null) return;
    widget.navigatorKey.currentState?.push(
      MaterialPageRoute<void>(builder: (_) => ServiceDetailScreen(serviceId: serviceId)),
    );
  }

  /// Pudo cambiar el día, la zona horaria o el permiso mientras la app no estaba.
  void _onResume() {
    ref.invalidate(todayProvider);
    ref.invalidate(reminderAllowedProvider);
    ref.invalidate(plannedRemindersProvider);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
