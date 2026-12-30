import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/repositories/automatic_payment_repository.dart';
import 'package:perfinance/features/household_services/service_form_screen.dart';

import 'fixtures.dart';
import 'harness.dart';

void main() {
  final name = find.widgetWithText(TextFormField, 'Nombre');

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('crear propone el nombre según el tipo y guarda en SQLite', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, const ServiceFormScreen());

    await tapText(tester, 'Gas');
    expect(find.widgetWithText(TextFormField, 'Gas natural'), findsOneWidget);
    await tapText(tester, 'Próxima fecha límite de pago');
    await tapText(tester, 'Listo');
    await tapText(tester, 'Guardar servicio');

    final saved = (await h.services.getAll('u1')).single;
    expect(saved.name, 'Gas natural');
    expect(saved.kind, 'gas');
    // La primera fecha que se puede escoger es mañana.
    expect(saved.nextDueDate, DateTime(2027, 1, 15));
    expect(saved.dueDay, 15);
  });

  testWidgets('la próxima fecha de pago siempre es posterior a hoy', (tester) async {
    final h = await Harness.create();
    final s = service(due: DateTime(2027, 1, 13));
    await h.add(s);
    await h.pump(tester, ServiceFormScreen(edit: s));

    await tapText(tester, 'Próxima fecha límite de pago');
    final picker = tester.widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker));
    expect(picker.minimumDate, DateTime(2027, 1, 15));
    await tapText(tester, 'Listo');
    await tapText(tester, 'Guardar cambios');
    expect((await h.services.getById('s1'))!.nextDueDate, DateTime(2027, 1, 15));
  });

  testWidgets('editar un servicio vencido sin tocar la fecha la conserva', (tester) async {
    final h = await Harness.create();
    final s = service(due: DateTime(2027, 1, 13));
    await h.add(s);
    await h.pump(tester, ServiceFormScreen(edit: s));

    await tester.enterText(name, 'Luz');
    await tapText(tester, 'Guardar cambios');
    final saved = (await h.services.getById('s1'))!;
    expect(saved.name, 'Luz');
    expect(saved.nextDueDate, DateTime(2027, 1, 13));
  });

  testWidgets('el nombre escrito no se reemplaza al cambiar de tipo', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, const ServiceFormScreen());
    await tester.enterText(name, 'Aseo del edificio');
    await tapText(tester, 'Aseo');
    expect(find.widgetWithText(TextFormField, 'Aseo del edificio'), findsOneWidget);
  });

  testWidgets('el nombre es obligatorio', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, const ServiceFormScreen());
    await tapText(tester, 'Guardar servicio');
    expect(find.text('Escribe un nombre.'), findsOneWidget);
    expect(await h.services.getAll('u1'), isEmpty);
  });

  testWidgets('editar permite borrar fecha, valor y cuenta, y pausar', (tester) async {
    final h = await Harness.create();
    final s = service(due: DateTime(2027, 1, 15), estimate: 142000).copyWith(
      paymentType: 'payment_method',
      paymentRef: 'debito',
    );
    await h.add(s);
    await h.pump(tester, ServiceFormScreen(edit: s));

    await tester.tap(find.byTooltip('Quitar fecha'));
    await tester.enterText(find.widgetWithText(TextFormField, '142.000'), '');
    await tapText(tester, 'Débito');
    await tapText(tester, 'Sin cuenta');
    await tapText(tester, 'Pausar servicio');
    await tapText(tester, 'Guardar cambios');

    final saved = (await h.services.getById('s1'))!;
    expect(saved.nextDueDate, isNull);
    expect(saved.estimatedAmount, isNull);
    expect(saved.paymentType, isNull);
    expect(saved.paymentRef, isNull);
    expect(saved.status, 'paused');
  });

  testWidgets('reactivar un servicio no cobra los periodos que pasaron en pausa', (tester) async {
    final h = await Harness.create();
    await h.addAuto(auto(nextRun: DateTime(2026, 11, 22)));
    final s = service(autoId: 'a1', status: 'paused');
    await h.add(s);
    await h.pump(tester, ServiceFormScreen(edit: s));

    await tapText(tester, 'Pausar servicio');
    await tapText(tester, 'Guardar cambios');

    expect((await h.services.getById('s1'))!.status, 'active');
    final next = DateTime.parse((await h.rows('automatic_payments')).single['next_run_date'] as String);
    final now = DateTime.now();
    expect(next.isBefore(DateTime(now.year, now.month, now.day)), isFalse);
  });

  testWidgets('eliminar pide confirmación y deja los pagos en Egresos', (tester) async {
    final h = await Harness.create();
    final s = service(name: 'Gas natural', kind: 'gas', due: DateTime(2027, 1, 18));
    await h.add(s, [payment(DateTime(2026, 12, 18), 38500)]);
    await h.pump(tester, ServiceFormScreen(edit: s));

    await tapText(tester, 'Eliminar servicio');
    expect(find.text('¿Eliminar Gas natural?'), findsOneWidget);
    expect(
      find.text('Se quita de tus servicios y deja de avisarte. '
          'Los pagos que ya registraste se quedan en Egresos.'),
      findsOneWidget,
    );
    await tapText(tester, 'Eliminar');

    expect(await h.services.getAll('u1'), isEmpty);
    expect((await h.expenses.getAll('u1')).length, 1);
  });

  testWidgets('un vinculado no edita fecha, frecuencia, valor ni cuenta', (tester) async {
    final h = await Harness.create();
    await h.db.insert(
      'automatic_payments',
      AutomaticPaymentRepository.newRow(auto(nextRun: DateTime(2027, 1, 22))),
    );
    final s = service(name: 'Internet', kind: 'internet', autoId: 'a1');
    await h.add(s);
    await h.pump(tester, ServiceFormScreen(edit: s));

    expect(name, findsOneWidget);
    expect(find.text('Próxima fecha límite de pago'), findsNothing);
    expect(find.text('Se paga'), findsNothing);
    expect(find.text('Valor aproximado (opcional)'), findsNothing);
    expect(find.text('Lo pagas con (opcional)'), findsNothing);
  });

  testWidgets('no se desborda en 320 px con texto al doble', (tester) async {
    final h = await Harness.create();
    final s = service(due: DateTime(2027, 1, 15), estimate: 142000);
    await h.add(s);
    await h.pump(tester, ServiceFormScreen(edit: s), size: const Size(320, 640), textScale: 2);
    await tester.drag(find.byType(ListView).first, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
