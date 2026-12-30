import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/household_services/reminder_host.dart';
import 'package:perfinance/features/household_services/service_reminders.dart';
import 'package:perfinance/features/household_services/service_reminders_provider.dart';
import 'package:perfinance/services/reminder_scheduler.dart';
import 'package:perfinance/services/sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import 'fixtures.dart';
import 'harness.dart';

class _User extends Fake implements User {
  @override
  String get id => 'u1';
}

class _FakePlugin extends Fake implements FlutterLocalNotificationsPlugin {
  final List<String> calls = [];
  bool failInit = false;
  Completer<void>? initGate;

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback? onDidReceiveBackgroundNotificationResponse,
  }) async {
    calls.add('initialize');
    await initGate?.future;
    if (failInit) throw Exception('init');
    return true;
  }

  @override
  Future<void> cancelAllPendingNotifications() async => calls.add('cancelPending');

  @override
  Future<void> cancelAll() async => calls.add('cancelAll');

  @override
  Future<NotificationAppLaunchDetails?> getNotificationAppLaunchDetails() async {
    calls.add('launchDetails');
    return null;
  }

  @override
  T? resolvePlatformSpecificImplementation<T extends FlutterLocalNotificationsPlatform>() {
    calls.add('resolve');
    return null;
  }
}

final _reminder = PlannedReminder(
  serviceId: 's1',
  when: DateTime(2027, 1, 17, 9),
  title: 'Energía vence en 3 días',
  body: '',
);

void main() {
  group('el plugin', () {
    test('si falla al iniciar, la siguiente llamada lo reintenta', () async {
      final plugin = _FakePlugin()..failInit = true;
      final notifications = PluginReminderNotifications(plugin);
      await expectLater(notifications.initialize((_) {}), throwsException);
      plugin.failInit = false;
      await notifications.cancelPending();
      expect(plugin.calls, ['initialize', 'initialize', 'cancelPending']);
    });

    test('ninguna llamada se adelanta a la inicialización', () async {
      final plugin = _FakePlugin()..initGate = Completer<void>();
      final notifications = PluginReminderNotifications(plugin);
      final calls = Future.wait<Object?>([
        notifications.cancelPending(),
        notifications.cancelAll(),
        notifications.isAllowed(),
        notifications.launchServiceId(),
        notifications.requestPermission(),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(plugin.calls, ['initialize']);
      plugin.initGate!.complete();
      await calls;
      expect(plugin.calls.where((c) => c == 'initialize'), hasLength(1));
      expect(plugin.calls, containsAll(['cancelPending', 'cancelAll', 'resolve', 'launchDetails']));
    });
  });

  test('el id de un aviso es el mismo entre arranques', () async {
    final fake = (await Harness.create()).reminders;
    await ReminderScheduler(fake).replace([_reminder]);
    expect(fake.pending.keys.single, 617999999);
  });

  group('cerrar sesión', () {
    test('cancela los avisos aunque falle un paso anterior, sin ocultar el error', () async {
      final h = await Harness.create();
      final c = ProviderContainer(overrides: [
        databaseProvider.overrideWith((ref) async => throw StateError('db')),
        reminderNotificationsProvider.overrideWithValue(h.reminders),
      ]);
      addTearDown(c.dispose);
      await expectLater(c.read(syncServiceProvider).clearLocalDataOnLogout(), throwsStateError);
      expect(h.reminders.cancelledAll, 1);
    });

    testWidgets('no vuelve a programar hasta que empiece otra sesión', (tester) async {
      final h = await Harness.create();
      await h.add(service(due: DateTime(2027, 1, 20)));
      final auth = StreamController<User?>()..add(_User());
      addTearDown(auth.close);
      await _pumpHost(tester, h,
          [authStateProvider.overrideWith((ref) => auth.stream)]);
      expect(h.reminders.pending, hasLength(3));

      final container = ProviderScope.containerOf(tester.element(find.byType(ReminderHost)));
      await container.read(reminderSchedulerProvider).endSession();
      // Entre limpiar y salir: un replanteo y una sesión que se renueva.
      container.invalidate(plannedRemindersProvider);
      await tester.pumpAndSettle();
      _resume(tester);
      auth.add(_User());
      await tester.pumpAndSettle();
      expect(h.reminders.pending, isEmpty);

      auth.add(null);
      await tester.pumpAndSettle();
      auth.add(_User());
      await tester.pumpAndSettle();
      expect(h.reminders.pending, hasLength(3));
    });
  });

  testWidgets('al volver a la app se programa con el permiso dado en ajustes', (tester) async {
    final h = await Harness.create();
    h.reminders.allowed = false;
    await h.add(service(due: DateTime(2027, 1, 20)));
    await _pumpHost(tester, h, const []);
    expect(h.reminders.pending, isEmpty);
    h.reminders.allowed = true;
    _resume(tester);
    await tester.pumpAndSettle();
    expect(h.reminders.pending, hasLength(3));
  });
}

Future<void> _pumpHost(WidgetTester tester, Harness h, List<Override> overrides) => h.pump(
      tester,
      ReminderHost(navigatorKey: GlobalKey<NavigatorState>(), child: const Scaffold()),
      overrides: [
        reminderClockProvider.overrideWithValue(() => DateTime(2027, 1, 14, 8)),
        ...overrides,
      ],
    );

/// La app pasa a segundo plano y vuelve.
void _resume(WidgetTester tester) {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}
