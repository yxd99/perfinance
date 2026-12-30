import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/household_services/service_reminders.dart';
import 'package:perfinance/services/reminder_scheduler.dart';
import 'package:perfinance/services/reminder_settings_store.dart';

final reminderClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final reminderSettingsProvider =
    FutureProvider<ReminderSettings>((ref) => ReminderSettingsStore().load());

final reminderAllowedProvider = FutureProvider<bool>((ref) async {
  try {
    return await ref.watch(reminderNotificationsProvider).isAllowed();
  } catch (e, st) {
    ref.read(reminderReportProvider)(e, st, 'reminders.isAllowed');
    return false;
  }
});

/// El plan vigente: se recalcula cuando cambian los servicios, los ajustes o el permiso.
final plannedRemindersProvider = FutureProvider<List<PlannedReminder>>((ref) async {
  ref.watch(reminderAllowedProvider);
  final month = ref.watch(servicesMonthProvider.future);
  final settings = ref.watch(reminderSettingsProvider.future);
  return planReminders(
    services: (await month).all,
    settings: await settings,
    now: ref.read(reminderClockProvider)(),
  );
});

/// Pide el permiso del sistema y vuelve a planear con la respuesta.
Future<void> requestReminderPermission(ProviderContainer container) async {
  try {
    await ReminderSettingsStore().markPermissionRequested();
    await container.read(reminderNotificationsProvider).requestPermission();
  } catch (e, st) {
    container.read(reminderReportProvider)(e, st, 'reminders.requestPermission');
  }
  container.invalidate(reminderAllowedProvider);
}
