import 'dart:async';

import 'package:perfinance/features/household_services/service_reminders.dart';
import 'package:perfinance/services/reminder_scheduler.dart';

class FakeReminderNotifications implements ReminderNotifications {
  bool allowed = true;

  /// Lo que responde el sistema al pedir permiso.
  bool grantOnRequest = true;
  bool failSchedule = false;
  int requests = 0;
  int cancelledAll = 0;
  int openedSettings = 0;

  /// Si existe, cada programación espera a que se complete.
  Completer<void>? gate;

  /// Servicio del aviso que abrió la app.
  String? launchId;
  void Function(String serviceId)? onTap;

  final Map<int, PlannedReminder> pending = {};

  /// «serviceId mes-día título», en orden de fecha.
  List<String> get scheduled => [
        for (final r in pending.values.toList()..sort((a, b) => a.when.compareTo(b.when)))
          '${r.serviceId} ${r.when.month}-${r.when.day} ${r.title}',
      ];

  @override
  Future<void> initialize(void Function(String serviceId) onTap) async => this.onTap = onTap;

  @override
  Future<String?> launchServiceId() async => launchId;

  @override
  Future<bool> isAllowed() async => allowed;

  @override
  Future<bool> requestPermission() async {
    requests++;
    return allowed = allowed || grantOnRequest;
  }

  @override
  Future<void> openSettings() async => openedSettings++;

  @override
  Future<void> cancelPending() async => pending.clear();

  @override
  Future<void> cancelAll() async {
    cancelledAll++;
    pending.clear();
  }

  @override
  Future<void> schedule(int id, PlannedReminder reminder) async {
    await gate?.future;
    if (failSchedule) throw Exception('plugin');
    pending[id] = reminder;
  }
}
