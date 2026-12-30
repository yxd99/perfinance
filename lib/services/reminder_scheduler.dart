import 'dart:convert';

import 'package:app_settings/app_settings.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/features/household_services/service_reminders.dart';
import 'package:timezone/timezone.dart' as tz;

/// Lo que la app le pide al sistema de notificaciones del teléfono.
abstract class ReminderNotifications {
  Future<void> initialize(void Function(String serviceId) onTap);

  /// Servicio del aviso que abrió la app, si la abrió uno.
  Future<String?> launchServiceId();
  Future<bool> isAllowed();
  Future<bool> requestPermission();
  Future<void> openSettings();

  /// Quita los avisos por salir; los ya entregados se quedan.
  Future<void> cancelPending();
  Future<void> cancelAll();
  Future<void> schedule(int id, PlannedReminder reminder);
}

class PluginReminderNotifications implements ReminderNotifications {
  PluginReminderNotifications([FlutterLocalNotificationsPlugin? plugin])
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  Future<void>? _ready;
  void Function(String serviceId)? _onTap;

  /// Inicializa una sola vez; si falla, la siguiente llamada lo reintenta.
  Future<void> _ensureReady() => _ready ??= _start().catchError((Object e, StackTrace st) {
        _ready = null;
        Error.throwWithStackTrace(e, st);
      });

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  IOSFlutterLocalNotificationsPlugin? get _ios =>
      _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  Future<void> _start() async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_launcher_monochrome'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        final id = response.payload;
        if (id != null) _onTap?.call(id);
      },
    );
  }

  @override
  Future<void> initialize(void Function(String serviceId) onTap) {
    _onTap = onTap;
    return _ensureReady();
  }

  @override
  Future<String?> launchServiceId() async {
    await _ensureReady();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return details.notificationResponse?.payload;
  }

  @override
  Future<bool> isAllowed() async {
    await _ensureReady();
    final android = _android;
    if (android != null) return await android.areNotificationsEnabled() ?? false;
    return (await _ios?.checkPermissions())?.isEnabled ?? false;
  }

  @override
  Future<bool> requestPermission() async {
    await _ensureReady();
    final android = _android;
    if (android != null) return await android.requestNotificationsPermission() ?? false;
    return await _ios?.requestPermissions(alert: true, badge: true, sound: true) ?? false;
  }

  @override
  Future<void> openSettings() =>
      AppSettings.openAppSettings(type: AppSettingsType.notification);

  @override
  Future<void> cancelPending() async {
    await _ensureReady();
    await _plugin.cancelAllPendingNotifications();
  }

  @override
  Future<void> cancelAll() async {
    await _ensureReady();
    await _plugin.cancelAll();
  }

  @override
  Future<void> schedule(int id, PlannedReminder reminder) async {
    await _ensureReady();
    await _plugin.zonedSchedule(
      id: id,
      title: reminder.title,
      body: reminder.body,
      payload: reminder.serviceId,
      // El instante ya viene en la zona del teléfono; se agenda en UTC.
      scheduledDate: tz.TZDateTime.from(reminder.when.toUtc(), tz.UTC),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'service_reminders',
          'Recordatorios',
          channelDescription: 'Vencimientos de los servicios del hogar',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      ),
      // Sin permiso de alarma exacta.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }
}

typedef ReminderReport = void Function(Object error, StackTrace stackTrace, String operation);

/// FNV-1a de 31 bits: `String.hashCode` puede cambiar entre arranques.
int _idOf(PlannedReminder r) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode('${r.serviceId}|${r.when.toIso8601String()}|${r.title}')) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

/// Deja en el teléfono exactamente los avisos del último plan, de a un plan a la vez.
class ReminderScheduler {
  ReminderScheduler(this._notifications, {ReminderReport? report})
      : _report = report ?? _capture;

  final ReminderNotifications _notifications;
  final ReminderReport _report;
  Future<void> _queue = Future.value();
  int _version = 0;

  /// Entre el cierre de sesión y la siguiente no se programa nada.
  bool _closed = false;
  bool _signedOut = false;

  static void _capture(Object error, StackTrace stackTrace, String operation) {
    ErrorReporter.capture(error, stackTrace, operation: operation);
  }

  Future<void> replace(List<PlannedReminder> plan) {
    if (_closed) return Future.value();
    final version = ++_version;
    return _run('reminders.schedule', () async {
      if (version != _version) return;
      await _notifications.cancelPending();
      if (plan.isEmpty || !await _notifications.isAllowed()) return;
      for (final reminder in plan) {
        // Llegó un plan más nuevo: este ya no sirve.
        if (version != _version) return;
        await _notifications.schedule(_idOf(reminder), reminder);
      }
    });
  }

  Future<void> cancelAll() {
    _version++;
    return _run('reminders.cancelAll', _notifications.cancelAll);
  }

  Future<void> endSession() {
    _closed = true;
    _signedOut = false;
    return cancelAll();
  }

  /// Devuelve true cuando empieza otra sesión y hay que volver a planear.
  bool userChanged({required bool signedIn}) {
    if (!signedIn) {
      _signedOut = true;
      return false;
    }
    if (!_closed || !_signedOut) return false;
    _closed = false;
    return true;
  }

  Future<void> _run(String operation, Future<void> Function() action) =>
      _queue = _queue.then((_) => action()).catchError(
            (Object e, StackTrace st) => _report(e, st, operation),
          );
}

final reminderNotificationsProvider =
    Provider<ReminderNotifications>((ref) => PluginReminderNotifications());

final reminderReportProvider = Provider<ReminderReport>((ref) => ReminderScheduler._capture);

final reminderSchedulerProvider = Provider<ReminderScheduler>(
  (ref) => ReminderScheduler(
    ref.watch(reminderNotificationsProvider),
    report: ref.watch(reminderReportProvider),
  ),
);
