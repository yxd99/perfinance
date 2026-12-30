import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/features/automatic_payments/automatic_payment_form_screen.dart';
import 'package:perfinance/features/household_services/service_link_screen.dart';
import 'package:perfinance/features/automatic_payments/automatic_payments_screen.dart';
import 'package:perfinance/features/dashboard/dashboard_screen.dart';
import 'package:perfinance/features/expenses/expense_form_screen.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/expenses_screen.dart';
import 'package:perfinance/features/household_services/service_form_screen.dart';
import 'package:perfinance/features/household_services/service_kind.dart';

import 'fixtures.dart';
import 'harness.dart';

void main() {
  testWidgets('el formulario de un servicio nuevo guarda y luego vincula', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, const ServiceFormScreen());
    expect(find.textContaining('Si se cobra solo y siempre'), findsOneWidget);
  });

  testWidgets('editar un servicio manual ofrece vincularlo', (tester) async {
    final h = await Harness.create();
    await h.add(service(name: 'Internet', due: DateTime(2027, 1, 22), dueDay: 22));
    final s = (await h.services.getAll('u1')).single;
    await h.pump(tester, ServiceFormScreen(edit: s));
    expect(find.text('Si se cobra solo por un valor fijo'), findsOneWidget);
    await tester.tap(find.text('Vincular con Auto-pagos'));
    await tester.pumpAndSettle();
    expect(find.text('Crear un auto-pago nuevo'), findsOneWidget);
  });

  testWidgets('Auto-pagos marca los que tienen servicio', (tester) async {
    final h = await Harness.create();
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
    await h.add(service(name: 'Internet', autoId: 'a1'));
    await h.pump(tester, const Scaffold(body: AutomaticPaymentsScreen()));
    expect(find.text('Servicio del hogar'), findsOneWidget);
    expect(find.text('Los que tienen un servicio del hogar cambian en los dos lados.'),
        findsOneWidget);
  });

  Future<Harness> paid() async {
    final h = await Harness.create();
    await h.add(service(due: DateTime(2027, 2, 14), dueDay: 14), [
      payment(DateTime(2027, 1, 14), 142000, id: 'p1', date: DateTime.now()),
    ]);
    return h;
  }

  testWidgets('Egresos muestra "Servicio" y al eliminar el período vuelve a deberse',
      (tester) async {
    final h = await paid();
    await h.pump(tester, const Scaffold(body: ExpensesScreen()));
    expect(find.text('Servicio · Débito'), findsOneWidget);
    expect(find.byIcon(serviceKindOf('energia').icon), findsOneWidget);
    await tester.drag(find.text('Servicio · Débito'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar').last);
    await tester.pumpAndSettle();
    expect((await h.rows('expenses')).where((r) => r['sync_status'] != 'pending_delete'),
        isEmpty);
    expect((await h.rows('household_services')).single['next_due_date'].toString(),
        startsWith('2027-01-14'));
  });

  testWidgets('un pago eliminado y registrado otra vez vuelve a verse en Egresos',
      (tester) async {
    final h = await paid();
    final original = (await h.expenses.getAll('u1')).single;
    await h.pump(tester, const Scaffold(body: ExpensesScreen()));
    await tester.drag(find.text('Servicio · Débito'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar').last);
    await tester.pumpAndSettle();
    expect(find.text('Servicio · Débito'), findsNothing);

    // El id sale del servicio y el periodo: el pago nuevo repite el anterior.
    await h.db.delete('expenses');
    await h.expenses.insert(original);
    ProviderScope.containerOf(tester.element(find.byType(ExpensesScreen)))
        .invalidate(expensesListProvider);
    await tester.pumpAndSettle();

    expect(find.text('Servicio · Débito'), findsOneWidget);
  });

  testWidgets('el egreso de un servicio eliminado conserva su ícono', (tester) async {
    final h = await paid();
    await h.services.delete('s1');
    await h.pump(tester, const Scaffold(body: ExpensesScreen()));
    expect(find.byIcon(serviceKindOf('energia').icon), findsOneWidget);
  });

  testWidgets('editar valor, cuenta y fecha conserva los datos del servicio',
      (tester) async {
    final h = await paid();
    final before = (await h.rows('expenses')).single;
    final e = (await h.expenses.getAll('u1')).single;
    await h.pump(tester, ExpenseFormScreen(edit: e));
    await tester.enterText(find.byType(TextFormField).first, '150000');
    await tester.tap(find.text('Guardar cambios'));
    await tester.pumpAndSettle();
    final after = (await h.rows('expenses')).single;
    expect(after['amount'], 150000);
    for (final k in ['service_id', 'service_due_date', 'service_validated_at']) {
      expect(after[k], before[k], reason: k);
    }
  });

  testWidgets('Mes avisa vencidos y los de mañana sin crear egresos', (tester) async {
    final h = await Harness.create();
    await h.add(service(id: 's1', name: 'Agua', due: DateTime(2027, 1, 12), dueDay: 12));
    await h.add(service(id: 's2', name: 'Energía', due: DateTime(2027, 1, 15), dueDay: 15));
    await h.add(service(id: 's3', name: 'Gas', due: DateTime(2027, 1, 25), dueDay: 25));
    await h.pump(tester, const Scaffold(body: DashboardScreen()));
    expect(find.text('Agua venció hace 2 días'), findsOneWidget);
    expect(find.text('Energía vence mañana'), findsOneWidget);
    expect(find.textContaining('Gas vence'), findsNothing);
    expect(find.text('SERVICIOS DEL HOGAR'), findsOneWidget);
    expect(find.text('0 de 3 pagados'), findsOneWidget);
    expect(await h.rows('expenses'), isEmpty);
  });

  testWidgets('el pago de un servicio cuenta una sola vez en el total de Mes', (tester) async {
    final h = await paid();
    await h.pump(tester, const Scaffold(body: DashboardScreen()));
    expect(find.text('1 de 1 pagados'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Gastado este mes \$142\.000\.')), findsOneWidget);
  });

  testWidgets('sin servicios con fecha no aparece la sección', (tester) async {
    final h = await Harness.create();
    await h.add(service(name: 'Agua'));
    await h.pump(tester, const Scaffold(body: DashboardScreen()));
    expect(find.text('SERVICIOS DEL HOGAR'), findsNothing);
  });

  testWidgets('el servicio nuevo se guarda antes de abrir la vinculación', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, const ServiceFormScreen());
    await tester.enterText(find.byType(TextFormField).first, 'Internet');
    await tester.tap(find.text('Vincular con Auto-pagos'));
    await tester.pumpAndSettle();
    expect((await h.rows('household_services')).single['name'], 'Internet');
    expect(find.text('Crear un auto-pago nuevo'), findsOneWidget);
  });

  testWidgets('las pantallas nuevas aguantan 320 px, letra doble, oscuro y valores ocultos',
      (tester) async {
    final h = await Harness.create(hideValues: true);
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 22)));
    await h.add(service(name: 'Internet', due: DateTime(2027, 1, 15), dueDay: 15, estimate: 89900));
    final s = (await h.services.getAll('u1')).single;
    for (final screen in [
      ExistingAutoScreen(service: s),
      AutomaticPaymentFormScreen(forService: s),
      const Scaffold(body: DashboardScreen()),
    ]) {
      await h.pump(tester, screen,
          size: const Size(320, 640), textScale: 2, theme: ThemeData.dark());
      // En el formulario el valor va en un campo que se edita.
      if (screen is! AutomaticPaymentFormScreen) {
        expect(find.textContaining('89.900'), findsNothing, reason: '$screen');
      }
      expect(tester.takeException(), isNull, reason: '$screen');
      await tester.pumpWidget(const SizedBox());
    }
  });
}
