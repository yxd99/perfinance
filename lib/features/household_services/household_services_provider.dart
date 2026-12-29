import 'package:perfinance/data/repositories/service_payment_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/automatic_payments/automatic_payments_provider.dart';
import 'package:perfinance/features/dashboard/dashboard_provider.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/services/sync_service.dart';

/// Hoy, sin hora. Es un provider para poder fijarlo en las pruebas.
final todayProvider = Provider<DateTime>((ref) => dayOf(DateTime.now()));

final householdServicesListProvider = FutureProvider<List<HouseholdService>>((ref) async {
  final user = await ref.watch(authStateProvider.future);
  if (user == null) return [];
  return ref.read(householdServiceRepositoryProvider).getAll(user.id);
});

/// Tipo de cada servicio, también de los eliminados: sus pagos siguen en Egresos.
final serviceKindIdsProvider = FutureProvider<Map<String, String>>((ref) async {
  // Cambia junto con la lista.
  await ref.watch(householdServicesListProvider.future);
  final user = await ref.watch(authStateProvider.future);
  if (user == null) return const {};
  final all = await ref
      .read(householdServiceRepositoryProvider)
      .getAll(user.id, includeDeleted: true);
  return {for (final s in all) s.id: s.kind};
});

/// Todos los pagos de cada servicio, de cualquier mes.
final servicePaymentsProvider = FutureProvider<Map<String, List<Expense>>>((ref) async {
  final expenses = await ref.watch(expensesListProvider.future);
  final byService = <String, List<Expense>>{};
  for (final e in expenses) {
    if (e.serviceId == null || e.serviceDueDate == null) continue;
    byService.putIfAbsent(e.serviceId!, () => []).add(e);
  }
  return byService;
});

final servicesMonthProvider = FutureProvider<ServicesMonth>((ref) async {
  final today = ref.watch(todayProvider);
  final services = await ref.watch(householdServicesListProvider.future);
  final payments = await ref.watch(servicePaymentsProvider.future);
  final autos = {
    for (final a in await ref.watch(automaticPaymentsListProvider.future)) a.id: a,
  };
  return ServicesMonth([
    for (final s in services)
      ServiceStatus.of(
        service: s,
        payments: payments[s.id] ?? const [],
        today: today,
        autoPayment: autos[s.automaticPaymentId],
      ),
  ]);
});

/// Null si el servicio ya no existe.
final serviceStatusProvider = FutureProvider.family<ServiceStatus?, String>((ref, id) async {
  final month = await ref.watch(servicesMonthProvider.future);
  for (final status in month.all) {
    if (status.service.id == id) return status;
  }
  return null;
});

/// Egresos de un auto-pago que se pueden pasar a un servicio: (servicio, auto-pago).
final previousPaymentsProvider =
    FutureProvider.family<List<Expense>, (String, String)>((ref, ids) async {
  final services = await ref.watch(householdServicesListProvider.future);
  final autos = await ref.watch(automaticPaymentsListProvider.future);
  final service = services.where((s) => s.id == ids.$1).firstOrNull;
  final auto = autos.where((a) => a.id == ids.$2).firstOrNull;
  if (service == null || auto == null) return const [];
  return ref.watch(servicePaymentRepositoryProvider).previousPayments(service, auto);
});

/// Todo lo que cambia cuando cambia un servicio o uno de sus pagos.
void refreshServices(void Function(ProviderOrFamily provider) invalidate) {
  invalidate(todayProvider);
  invalidate(previousPaymentsProvider);
  invalidate(householdServicesListProvider);
  invalidate(servicePaymentsProvider);
  invalidate(servicesMonthProvider);
  invalidate(serviceStatusProvider);
  invalidate(expensesListProvider);
  invalidate(automaticPaymentsListProvider);
  invalidate(dashboardDebtProvider);
  invalidate(dashboardUsageProvider);
  invalidate(dashboardComparisonProvider);
  invalidate(dashboardAutomaticPaymentsSummaryProvider);
  invalidate(pendingChangesCountProvider);
}

/// Después de escribir: refresca las pantallas y sube si hay conexión. Recibe el
/// contenedor porque la pantalla que escribió puede haberse cerrado.
void afterServiceWrite(ProviderContainer container) {
  refreshServices(container.invalidate);
  container.read(syncServiceProvider).pushPendingIfOnline().catchError(
        (Object e, StackTrace st) => ErrorReporter.capture(e, st, operation: 'services.push'),
      );
}
