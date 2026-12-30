import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/repositories/service_payment_repository.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/household_services/household_services_screen.dart';
import 'package:perfinance/features/household_services/reminder_host.dart';
import 'package:perfinance/features/household_services/service_detail_screen.dart';
import 'package:perfinance/features/household_services/service_form_screen.dart';
import 'package:perfinance/features/household_services/service_reminders.dart';
import 'package:perfinance/features/household_services/service_reminders_provider.dart';
import 'package:perfinance/features/household_services/service_reminders_screen.dart';
import 'package:perfinance/services/reminder_scheduler.dart';
import 'package:perfinance/services/reminder_settings_store.dart';
import 'package:perfinance/services/sync_service.dart';

import 'fixtures.dart';
import 'harness.dart';

final _now = DateTime(2027, 1, 14, 8);

void main() {
  late Harness h;
  final navigator = GlobalKey<NavigatorState>();

  Future<void> pumpHost(WidgetTester tester, {Widget home = const Scaffold()}) => h.pump(
        tester,
        ReminderHost(
          navigatorKey: navigator,
          child: Navigator(
            key: navigator,
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => home),
          ),
        ),
        overrides: [reminderClockProvider.overrideWithValue(() => _now)],
      );

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(ReminderHost)));

  Future<void> changed(WidgetTester tester, Future<void> Function() write) async {
    await write();
    afterServiceWrite(container(tester));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    final button = find.text('Guardar cambios', skipOffstage: false);
    await tester.scrollUntilVisible(button, 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar cambios'));
  }

  final energia = service(due: DateTime(2027, 1, 20));

  const due20 = [
    's1 1-17 Energía vence en 3 días',
    's1 1-20 Energía vence hoy',
    's1 1-21 Energía está vencida',
  ];

  group('cada cambio deja exactamente los avisos del plan', () {
    testWidgets('al abrir la app', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester);
      expect(h.reminders.scheduled, due20);
      expect(h.reminders.pending.values.first.when, DateTime(2027, 1, 17, 9));
      expect(h.reminders.requests, 0, reason: 'el permiso no se pide al abrir');
    });

    testWidgets('pagar', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester);
      await changed(
        tester,
        () => ServicePaymentRepository(null, dbOverride: h.db).registerPayment(
          service: energia,
          dueDate: DateTime(2027, 1, 20),
          amount: 90000,
          date: _now,
          paymentType: 'payment_method',
          paymentRef: 'debito',
        ),
      );
      expect(h.reminders.scheduled, [
        's1 2-17 Energía vence en 3 días',
        's1 2-20 Energía vence hoy',
        's1 2-21 Energía está vencida',
      ]);
    });

    testWidgets('pausar', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester);
      await changed(tester, () => h.services.update(energia.copyWith(status: 'paused')));
      expect(h.reminders.scheduled, isEmpty);
    });

    testWidgets('eliminar', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester);
      await changed(
        tester,
        () => ServicePaymentRepository(null, dbOverride: h.db)
            .deleteService(energia, deleteAutomaticPayment: false),
      );
      expect(h.reminders.scheduled, isEmpty);
    });

    testWidgets('cambiar la fecha', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester);
      await changed(
        tester,
        () => h.services.update(energia.copyWith(nextDueDate: DateTime(2027, 1, 25), dueDay: 25)),
      );
      expect(h.reminders.scheduled, [
        's1 1-22 Energía vence en 3 días',
        's1 1-25 Energía vence hoy',
        's1 1-26 Energía está vencida',
      ]);
    });

    testWidgets('desvincular', (tester) async {
      h = await Harness.create();
      await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
      final linked = service(name: 'Internet', kind: 'internet', autoId: 'a1');
      await h.add(linked);
      await pumpHost(tester);
      expect(h.reminders.scheduled, [
        's1 1-23 Valida si se hizo el pago',
        's1 2-23 Valida si se hizo el pago',
        's1 3-23 Valida si se hizo el pago',
      ]);
      await changed(
        tester,
        () => ServicePaymentRepository(null, dbOverride: h.db)
            .unlink(linked, deleteAutomaticPayment: false),
      );
      expect(h.reminders.scheduled, [
        's1 1-19 Internet vence en 3 días',
        's1 1-22 Internet vence hoy',
        's1 1-23 Internet está vencido',
      ]);
    });

    testWidgets('cambiar los ajustes', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester);
      await ReminderSettingsStore()
          .save(const ReminderSettings(daysBefore: 1, whenOverdue: false, hour: 7, minute: 30));
      container(tester).invalidate(reminderSettingsProvider);
      await tester.pumpAndSettle();
      expect(h.reminders.scheduled,
          ['s1 1-19 Energía vence mañana', 's1 1-20 Energía vence hoy']);
      expect(h.reminders.pending.values.first.when.hour, 7);
    });
  });

  test('dos cambios seguidos no se mezclan', () async {
    final fake = (await Harness.create()).reminders;
    final scheduler = ReminderScheduler(fake);
    PlannedReminder r(String id, int day) => PlannedReminder(
        serviceId: id, when: DateTime(2027, 2, day, 9), title: id, body: '');

    fake.gate = Completer<void>();
    final first = scheduler.replace([r('a', 1), r('a', 2)]);
    await Future<void>.delayed(Duration.zero);
    final second = scheduler.replace([r('b', 3)]);
    fake.gate!.complete();
    await Future.wait([first, second]);

    expect(fake.scheduled, ['b 2-3 b']);
  });

  testWidgets('un fallo del plugin se reporta y no impide guardar', (tester) async {
    h = await Harness.create();
    h.reminders.failSchedule = true;
    await h.add(energia);
    await pumpHost(tester, home: ServiceFormScreen(edit: energia));
    await tester.enterText(find.byType(TextFormField).first, 'Luz');
    await save(tester);
    await tester.pumpAndSettle();

    expect((await h.rows('household_services')).single['name'], 'Luz');
    expect(h.reported, contains('reminders.schedule'));
    expect(find.text('No se pudo guardar. Intenta de nuevo.'), findsNothing);
  });

  group('tocar un aviso abre su servicio', () {
    testWidgets('con la app abierta', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester);
      h.reminders.onTap!('s1');
      await tester.pumpAndSettle();
      expect(find.byType(ServiceDetailScreen), findsOneWidget);
      expect(find.text('Energía'), findsWidgets);
    });

    testWidgets('cuando el aviso abrió la app', (tester) async {
      h = await Harness.create();
      h.reminders.launchId = 's1';
      await h.add(energia);
      await pumpHost(tester);
      expect(find.byType(ServiceDetailScreen), findsOneWidget);
    });
  });

  group('permiso', () {
    testWidgets('negado: muestra el aviso y no programa nada', (tester) async {
      h = await Harness.create();
      h.reminders
        ..allowed = false
        ..grantOnRequest = false;
      await ReminderSettingsStore().markPermissionRequested();
      await h.add(energia);
      await pumpHost(tester, home: const ServiceRemindersScreen());

      expect(find.text('Los avisos están bloqueados en tu teléfono'), findsOneWidget);
      expect(
        find.text('Mientras tanto, los vencimientos se ven en Mes y en Servicios del hogar.'),
        findsOneWidget,
      );
      expect(h.reminders.scheduled, isEmpty);
      await tester.tap(find.text('Abrir ajustes del teléfono'));
      await tester.pumpAndSettle();
      expect(h.reminders.openedSettings, 1);
    });

    testWidgets('se pide al guardar la primera fecha', (tester) async {
      h = await Harness.create();
      h.reminders.allowed = false;
      final agua = service(name: 'Agua', kind: 'agua');
      await h.add(agua);
      await pumpHost(tester);
      unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => ServiceFormScreen(edit: agua.copyWith(nextDueDate: DateTime(2027, 1, 20))))));
      await tester.pumpAndSettle();
      await save(tester);
      await tester.pumpAndSettle();

      expect(find.text('Que no se te pase la fecha'), findsOneWidget);
      expect(
        find.text('Te avisamos 3 días antes y el día límite de cada servicio. '
            'Funciona aunque no tengas conexión.'),
        findsOneWidget,
      );
      expect(h.reminders.requests, 0);
      await tester.tap(find.text('Activar avisos'));
      await tester.pumpAndSettle();
      expect(h.reminders.requests, 1);
      expect(h.reminders.scheduled, hasLength(3));
    });

    testWidgets('«Ahora no» no pide el permiso ni vuelve a preguntar', (tester) async {
      h = await Harness.create();
      h.reminders.allowed = false;
      await h.add(energia);
      await pumpHost(tester);
      for (var i = 0; i < 2; i++) {
        unawaited(navigator.currentState!
            .push(MaterialPageRoute<void>(builder: (_) => ServiceFormScreen(edit: energia))));
        await tester.pumpAndSettle();
        await save(tester);
        await tester.pumpAndSettle();
        if (i == 0) {
          await tester.tap(find.text('Ahora no'));
          await tester.pumpAndSettle();
        }
      }
      expect(find.text('Que no se te pase la fecha'), findsNothing);
      expect(h.reminders.requests, 0);
    });
  });

  test('los ajustes sobreviven a un reinicio', () async {
    await Harness.create();
    const saved = ReminderSettings(
        daysBefore: 5,
        onDueDate: false,
        whenOverdue: false,
        hour: 18,
        minute: 45,
        validateCharges: false,
        showAmount: true);
    await ReminderSettingsStore().save(saved);
    final loaded = await ReminderSettingsStore().load();
    expect(
      [
        loaded.daysBefore,
        loaded.onDueDate,
        loaded.whenOverdue,
        loaded.hour,
        loaded.minute,
        loaded.validateCharges,
        loaded.showAmount,
      ],
      [5, false, false, 18, 45, false, true],
    );
  });

  test('cerrar sesión cancela todos los avisos', () async {
    final h = await Harness.create();
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWith((ref) async => h.db),
      reminderNotificationsProvider.overrideWithValue(h.reminders),
    ]);
    addTearDown(c.dispose);
    await c.read(reminderSchedulerProvider).replace([
      PlannedReminder(serviceId: 's1', when: DateTime(2027, 2), title: 't', body: 'b'),
    ]);
    await c.read(syncServiceProvider).clearLocalDataOnLogout();
    expect(h.reminders.pending, isEmpty);
    expect(h.reminders.cancelledAll, 1);
  });

  group('pantalla de recordatorios', () {
    testWidgets('se abre desde la lista', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester, home: const Scaffold(body: HouseholdServicesScreen()));
      await tester.tap(find.byTooltip('Recordatorios'));
      await tester.pumpAndSettle();
      expect(find.byType(ServiceRemindersScreen), findsOneWidget);
      for (final text in [
        'CUÁNDO AVISAR',
        'Primer aviso',
        '3 días antes',
        'El día límite',
        'Si queda vencido',
        'Un aviso al día siguiente',
        'Hora',
        '9:00 a. m.',
        'COBROS AUTOMÁTICOS',
        'Valida si se hizo el pago',
        'Te preguntamos después de cada cobro',
        'Cuándo',
        'Al día siguiente',
        'QUÉ MUESTRA',
        'Mostrar el valor',
        'Se vería con el teléfono bloqueado',
        'POR SERVICIO',
        'Límite 20 de enero',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
    });

    testWidgets('el interruptor de un servicio se guarda y replantea', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester, home: const ServiceRemindersScreen());
      await tester.tap(find.widgetWithText(SwitchListTile, 'Energía'));
      await tester.pumpAndSettle();
      expect((await h.rows('household_services')).single['reminders_enabled'], 0);
      expect(h.reminders.scheduled, isEmpty);
    });

    testWidgets('en un vinculado el interruptor apaga la validación', (tester) async {
      h = await Harness.create();
      await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
      await h.add(service(name: 'Internet', kind: 'internet', autoId: 'a1'));
      await pumpHost(tester, home: const ServiceRemindersScreen());
      expect(find.text('Se cobra el 22 de enero'), findsOneWidget);
      await tester.tap(find.widgetWithText(SwitchListTile, 'Internet'));
      await tester.pumpAndSettle();
      expect((await h.rows('household_services')).single['validation_enabled'], 0);
      expect(h.reminders.scheduled, isEmpty);
    });

    testWidgets('cambiar el primer aviso queda guardado', (tester) async {
      h = await Harness.create();
      await h.add(energia);
      await pumpHost(tester, home: const ServiceRemindersScreen());
      await tester.tap(find.text('Primer aviso'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 día antes'));
      await tester.pumpAndSettle();
      expect((await ReminderSettingsStore().load()).daysBefore, 1);
      expect(h.reminders.scheduled.first, 's1 1-19 Energía vence mañana');
    });

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      testWidgets('320 px y letra doble, ${theme.brightness.name}', (tester) async {
        h = await Harness.create();
        h.reminders.allowed = false;
        await ReminderSettingsStore().markPermissionRequested();
        await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
        await h.add(energia);
        await h.add(service(id: 's2', name: 'Internet fibra del apartamento', autoId: 'a1'));
        await h.pump(
          tester,
          const ServiceRemindersScreen(),
          size: const Size(320, 640),
          textScale: 2,
          theme: theme,
        );
        await tester.drag(find.byType(ListView), const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('el permiso cabe en 320 px con letra doble', (tester) async {
      h = await Harness.create();
      h.reminders.allowed = false;
      await h.add(energia);
      await h.pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => ServiceFormScreen(edit: energia))),
            child: const Text('abrir'),
          ),
        ),
        size: const Size(320, 640),
        textScale: 2,
        theme: AppTheme.dark,
      );
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      await save(tester);
      await tester.pumpAndSettle();
      expect(find.text('Que no se te pase la fecha'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
