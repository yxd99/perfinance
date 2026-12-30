import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/repositories/automatic_payment_repository.dart';
import 'package:perfinance/features/household_services/service_detail_screen.dart';

import 'fixtures.dart';
import 'harness.dart';

void main() {
  const offline =
      'Auto-pago vinculado. Sin conexión no pudimos traer sus pagos anteriores.';

  Future<Harness> manual() async {
    final h = await Harness.create();
    await h.add(service(name: 'Internet', due: DateTime(2027, 1, 22), dueDay: 22), [
      payment(DateTime(2026, 12, 22), 89900, id: 'p1'),
    ]);
    return h;
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.text('Vincular con Auto-pagos'));
    await tester.pumpAndSettle();
  }

  testWidgets('"Crear un auto-pago nuevo" abre el formulario lleno y vincula', (tester) async {
    final h = await manual();
    await h.services.update((await h.services.getAll('u1'))
        .single
        .copyWith(paymentType: 'credit_card', paymentRef: 'visa'));
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    await openSheet(tester);
    await tester.tap(find.text('Crear un auto-pago nuevo'));
    await tester.pumpAndSettle();
    expect(find.text('Tomamos los datos del servicio'), findsOneWidget);
    await tester.tap(find.text('Crear y vincular'));
    await tester.pumpAndSettle();

    final autos = await h.rows('automatic_payments');
    expect(autos, hasLength(1));
    expect(autos.single['description'], 'Internet');
    expect(autos.single['amount'], 89900);
    expect(autos.single['next_run_date'].toString(), startsWith('2027-01-22'));
    expect(autos.single['sync_status'], 'pending_insert');
    final s = (await h.rows('household_services')).single;
    expect(s['automatic_payment_id'], autos.single['id']);
    expect(s['next_due_date'], isNull);
    expect(s['validation_enabled'], 1);
    expect(find.text('AUTO-PAGO VINCULADO'), findsOneWidget);
  });

  group('con un pago pendiente', () {
    const sheet = 'Crear un auto-pago nuevo';

    Future<Harness> overdue(WidgetTester tester) async {
      final h = await Harness.create();
      await h.add(service(name: 'Internet', due: DateTime(2027, 1, 10), dueDay: 10, estimate: 89900)
          .copyWith(paymentType: 'credit_card', paymentRef: 'visa'));
      await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
      await openSheet(tester);
      expect(find.text('Hay un pago pendiente'), findsOneWidget);
      expect(find.textContaining('10 de enero'), findsWidgets);
      expect(find.text(sheet), findsNothing);
      return h;
    }

    Future<void> tapLast(WidgetTester tester, String text) async {
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    testWidgets('"Continuar sin registrar" abre la hoja y no crea egresos', (tester) async {
      final h = await overdue(tester);
      await tapLast(tester, 'Continuar sin registrar');
      expect(find.text(sheet), findsOneWidget);
      expect(await h.rows('expenses'), isEmpty);
    });

    testWidgets('"Cancelar" no sigue', (tester) async {
      await overdue(tester);
      await tapLast(tester, 'Cancelar');
      expect(find.text(sheet), findsNothing);
    });

    testWidgets('también avisa si además hay un cobro por validar', (tester) async {
      final h = await Harness.create();
      await h.add(service(name: 'Internet', due: DateTime(2027, 1, 10), dueDay: 10), [
        payment(DateTime(2026, 12, 10), 89900, id: 'p1', confirmed: false),
      ]);
      await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
      // La hoja para validar se abre sola; la persona la cierra.
      await tester.tapAt(const Offset(200, 10));
      await tester.pumpAndSettle();
      await openSheet(tester);
      expect(find.text('Hay un pago pendiente'), findsOneWidget);
      expect(find.text(sheet), findsNothing);
    });

    testWidgets('registrar el pago sigue con la vinculación', (tester) async {
      final h = await overdue(tester);
      await tapLast(tester, 'Registrar el pago');
      await tester.enterText(find.byType(TextFormField).last, '89900');
      await tapLast(tester, 'Registrar pago');
      expect(await h.rows('expenses'), hasLength(1));
      expect(find.text(sheet), findsOneWidget);
    });

    testWidgets('cancelar el registro no sigue con la vinculación', (tester) async {
      final h = await overdue(tester);
      await tapLast(tester, 'Registrar el pago');
      await tapLast(tester, 'Cancelar');
      expect(await h.rows('expenses'), isEmpty);
      expect(find.text(sheet), findsNothing);
      expect(find.text('Hay un pago pendiente'), findsNothing);
    });
  });

  testWidgets('"Usar uno que ya tienes" vincula y sin conexión lo avisa', (tester) async {
    final h = await manual();
    h.online = false;
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    await openSheet(tester);
    await tester.tap(find.text('Usar uno que ya tienes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Internet').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vincular con Internet'));
    await tester.pumpAndSettle();

    expect((await h.rows('household_services')).single['automatic_payment_id'], 'a1');
    expect(find.text(offline), findsOneWidget);
    expect(h.sync.fullSyncs, 0);
  });

  testWidgets('si la sincronización falla el vínculo queda y lo avisa', (tester) async {
    final h = await manual();
    h.sync.failSync = true;
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    await openSheet(tester);
    await tester.tap(find.text('Usar uno que ya tienes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Internet').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vincular con Internet'));
    await tester.pumpAndSettle();

    expect((await h.rows('household_services')).single['automatic_payment_id'], 'a1');
    expect(find.text(offline), findsOneWidget);
  });

  testWidgets('el período pagado a mano no se vuelve a cobrar', (tester) async {
    final h = await manual();
    await h.expenses.insert(payment(DateTime(2027, 1, 22), 89900, id: 'p2'));
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    await openSheet(tester);
    await tester.tap(find.text('Usar uno que ya tienes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Internet').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vincular con Internet'));
    await tester.pumpAndSettle();

    final a = (await h.rows('automatic_payments')).single;
    expect(a['next_run_date'].toString(), startsWith('2027-02-22'));
  });

  testWidgets('un auto-pago de otro servicio no se ofrece', (tester) async {
    final h = await manual();
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
    await h.add(service(id: 's2', name: 'Agua', autoId: 'a1'));
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    await openSheet(tester);
    await tester.tap(find.text('Usar uno que ya tienes'));
    await tester.pumpAndSettle();

    expect(find.text('Vincular con Internet'), findsNothing);
    expect((await h.rows('household_services'))
        .where((r) => r['automatic_payment_id'] == 'a1'), hasLength(1));
  });

  testWidgets('con conexión trae los pagos anteriores del auto-pago', (tester) async {
    final h = await Harness.create();
    await h.add(service(name: 'Internet', due: DateTime(2027, 1, 22), dueDay: 22));
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
    final old = DateTime(2026, 12, 22);
    await h.expenses.insert(Expense(
      id: automaticExpenseId('a1', old),
      userId: 'u1',
      paymentType: 'credit_card',
      paymentRef: 'visa',
      amount: 89900,
      description: 'Internet',
      date: old,
    ));
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    await openSheet(tester);
    await tester.tap(find.text('Usar uno que ya tienes'));
    await tester.pumpAndSettle();
    expect(find.text('1 egreso. Solo los meses que Internet no tenga'), findsOneWidget);
    await tester.tap(find.text('Vincular con Internet'));
    await tester.pumpAndSettle();

    expect(h.sync.fullSyncs, 1);
    expect((await h.rows('expenses')).single['service_id'], 's1');
    expect(find.text(offline), findsNothing);
  });

  testWidgets('"Traer pagos anteriores" los trae y la fila desaparece', (tester) async {
    final h = await Harness.create();
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
    await h.add(service(
        name: 'Internet', due: DateTime(2027, 1, 22), dueDay: 22, autoId: 'a1'));
    final old = DateTime(2026, 12, 22);
    await h.expenses.insert(Expense(
      id: automaticExpenseId('a1', old),
      userId: 'u1',
      paymentType: 'credit_card',
      paymentRef: 'visa',
      amount: 89900,
      description: 'Internet',
      date: old,
    ));
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    await tester.scrollUntilVisible(find.text('Traer pagos anteriores'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Traer pagos anteriores'));
    await tester.pumpAndSettle();

    expect(h.sync.fullSyncs, 1);
    expect((await h.rows('expenses')).single['service_id'], 's1');
    expect(find.text('Traer pagos anteriores'), findsNothing);
  });

  testWidgets('si otro servicio tomó el auto-pago, lo avisa y no vincula', (tester) async {
    final h = await manual();
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    await openSheet(tester);
    await tester.tap(find.text('Usar uno que ya tienes'));
    await tester.pumpAndSettle();
    // Llega de otro teléfono con la pantalla ya abierta.
    await h.add(service(id: 's2', name: 'Agua', autoId: 'a1'));
    await tester.tap(find.text('Vincular con Internet'));
    await tester.pumpAndSettle();

    expect(find.text('Otro servicio ya usa este auto-pago.'), findsOneWidget);
    final rows = await h.rows('household_services');
    expect(rows.singleWhere((r) => r['id'] == 's1')['automatic_payment_id'], isNull);
  });
}
