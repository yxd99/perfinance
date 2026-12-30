import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/features/household_services/household_services_screen.dart';

import 'fixtures.dart';
import 'harness.dart';

const _screen = Scaffold(body: HouseholdServicesScreen());

void main() {
  /// Energía por pagar mañana, con la cuenta de siempre.
  Future<Harness> withEnergy() async {
    final h = await Harness.create();
    await h.add(service(due: DateTime(2027, 1, 15), estimate: 142000).copyWith(
          paymentType: 'payment_method',
          paymentRef: 'debito',
        ));
    return h;
  }

  Future<void> openPaymentSheet(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(OutlinedButton, 'Pagar'));
    await tester.pumpAndSettle();
  }

  final register = find.widgetWithText(FilledButton, 'Registrar pago');

  testWidgets('cada sección aparece con su estado', (tester) async {
    final h = await Harness.create();
    await h.add(service(id: 'agua', name: 'Agua', kind: 'agua', due: DateTime(2027, 1, 12), estimate: 96400));
    await h.add(service(due: DateTime(2027, 1, 15), estimate: 142000));
    await h.add(service(id: 'gas', name: 'Gas natural', kind: 'gas'));
    await h.add(service(id: 'tv', name: 'Televisión', kind: 'television', status: 'paused'));
    await h.add(
      service(id: 'admin', name: 'Administración', kind: 'administracion', due: DateTime(2027, 2, 5)),
      [payment(DateTime(2027, 1, 5), 320000, serviceId: 'admin')],
    );
    await h.add(
      service(id: 'net', name: 'Internet', kind: 'internet', due: DateTime(2027, 2, 22)),
      [payment(DateTime(2027, 1, 13), 89900, serviceId: 'net', confirmed: false)],
    );
    await h.pump(tester, _screen);

    for (final title in [
      'VENCIDO',
      'POR VALIDAR',
      'POR PAGAR',
      'POR COMPLETAR',
      'EN PAUSA',
      'PAGADOS EN ENERO',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(find.text('Venció hace 2 días'), findsOneWidget);
    expect(find.text('Vence mañana'), findsOneWidget);
    expect(find.text('Cerca de \$142.000'), findsOneWidget);
    expect(find.text('Valida si se hizo el pago'), findsOneWidget);
    expect(find.text('Se registraron \$89.900 ayer'), findsOneWidget);
    expect(find.text('Sin fecha de pago'), findsOneWidget);
    expect(find.text('Pagado el 5 de enero'), findsOneWidget);
    expect(find.text('1 de 4 pagados'), findsOneWidget);
    expect(find.text('Por validar'), findsOneWidget);
  });

  testWidgets('la primera vez muestra los básicos sin fecha y la explicación', (tester) async {
    final h = await Harness.create();
    await h.services.ensureBasics('u1');
    await h.pump(tester, _screen);

    expect(find.textContaining('Ya dejamos los servicios más comunes.'), findsOneWidget);
    expect(find.text('Completar'), findsNWidgets(4));
    for (final name in ['Energía', 'Agua', 'Gas natural', 'Internet']) {
      expect(find.text(name), findsOneWidget);
    }
  });

  testWidgets('sin servicios se pueden volver a poner los básicos', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, _screen);
    expect(find.text('No tienes servicios'), findsOneWidget);

    await tester.tap(find.text('Volver a poner los básicos'));
    await tester.pumpAndSettle();

    expect((await h.services.getAll('u1')).length, 4);
    expect(find.text('Completar'), findsNWidgets(4));
  });

  testWidgets('pagar crea un solo egreso, mueve la fecha y lo deja pagado', (tester) async {
    final h = await withEnergy();
    await h.pump(tester, _screen);

    await openPaymentSheet(tester);
    expect(find.text('Pagar Energía'), findsOneWidget);
    expect(find.text('Próximo pago: 15 de febrero'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '150000');
    // Doble toque antes de que la hoja alcance a redibujarse.
    await tester.tap(register);
    await tester.tap(register);
    await tester.pumpAndSettle();

    final expenses = await h.expenses.getAll('u1');
    expect(expenses.single.amount, 150000);
    expect(expenses.single.serviceDueDate, DateTime(2027, 1, 15));
    expect((await h.services.getById('s1'))!.nextDueDate, DateTime(2027, 2, 15));
    expect(find.text('PAGADOS EN ENERO'), findsOneWidget);
    expect(find.text('Pagado hoy'), findsOneWidget);
    expect(find.text('Pago registrado. También quedó en Egresos.'), findsOneWidget);

    await tester.tap(find.text('Ver'));
    await tester.pumpAndSettle();
    expect(find.text('Enero está pagado'), findsOneWidget);
  });

  testWidgets('cancelar mientras se guarda no cierra la pantalla de atrás', (tester) async {
    final h = await withEnergy();
    await h.pump(tester, _screen);
    await openPaymentSheet(tester);
    await tester.enterText(find.byType(TextField).last, '150000');
    await tester.tap(register);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();

    expect(find.byType(HouseholdServicesScreen), findsOneWidget);
    expect(find.text('Pago registrado. También quedó en Egresos.'), findsOneWidget);
    expect((await h.expenses.getAll('u1')).single.amount, 150000);
  });

  testWidgets('la hoja trae el valor que se puso en el servicio', (tester) async {
    final h = await withEnergy();
    await h.pump(tester, _screen);
    await openPaymentSheet(tester);
    expect(find.widgetWithText(TextField, '142.000'), findsOneWidget);
    await tester.tap(register);
    await tester.pumpAndSettle();

    expect((await h.expenses.getAll('u1')).single.amount, 142000);
  });

  testWidgets('sin valor en el servicio, el último pago es solo una guía', (tester) async {
    final h = await Harness.create();
    await h.add(service(due: DateTime(2027, 1, 15)), [payment(DateTime(2026, 12, 15), 130000)]);
    await h.pump(tester, _screen);
    await openPaymentSheet(tester);
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.controller!.text, isEmpty);
    expect(field.decoration!.hintText, contains('130.000'));
  });

  testWidgets('al pagar un vencido, el próximo pago se cambia a una fecha posterior a hoy',
      (tester) async {
    final h = await Harness.create();
    await h.add(service(due: DateTime(2026, 11, 15), estimate: 142000));
    await h.pump(tester, _screen);
    await openPaymentSheet(tester);
    // Diciembre sigue sin pagar: no se salta solo.
    expect(find.text('Próximo pago: 15 de diciembre'), findsOneWidget);
    await tester.tap(find.text('Cambiar'));
    await tester.pumpAndSettle();
    final picker = tester.widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker));
    expect(picker.minimumDate, DateTime(2027, 1, 15));
  });

  testWidgets('sin valor no registra nada', (tester) async {
    final h = await withEnergy();
    await h.pump(tester, _screen);
    await openPaymentSheet(tester);
    await tester.enterText(find.byType(TextField).last, '');
    await tester.tap(register);
    await tester.pumpAndSettle();

    expect(find.text('Escribe el valor de la factura.'), findsOneWidget);
    expect(await h.expenses.getAll('u1'), isEmpty);
  });

  testWidgets('un periodo ya pagado desde otro lado no se paga dos veces', (tester) async {
    final h = await withEnergy();
    await h.pump(tester, _screen);
    await openPaymentSheet(tester);
    // Llega por el pull mientras la hoja está abierta.
    await h.expenses.insert(payment(DateTime(2027, 1, 15), 1000));
    await tester.enterText(find.byType(TextField).last, '5000');
    await tester.tap(register);
    await tester.pumpAndSettle();

    expect(find.text('Este pago ya estaba registrado.'), findsOneWidget);
    expect((await h.expenses.getAll('u1')).length, 1);
  });

  testWidgets('ocultar valores tapa los montos', (tester) async {
    final h = await Harness.create(hideValues: true);
    await h.add(service(due: DateTime(2027, 1, 15), estimate: 142000));
    await h.pump(tester, _screen);
    expect(find.textContaining('142.000'), findsNothing);
    expect(find.textContaining('••••'), findsWidgets);
  });

  testWidgets('no se desborda en 320 px con texto al doble', (tester) async {
    final h = await Harness.create();
    await h.add(service(
        id: 'agua',
        name: 'Acueducto y alcantarillado',
        kind: 'agua',
        due: DateTime(2027, 1, 12),
        estimate: 96400000));
    await h.add(
      service(id: 'admin', name: 'Administración', kind: 'administracion', due: DateTime(2027, 2, 5)),
      [payment(DateTime(2027, 1, 5), 320000000, serviceId: 'admin')],
    );
    await h.pump(tester, _screen, size: const Size(320, 640), textScale: 2);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(find.widgetWithText(OutlinedButton, 'Pagar'), 100,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'Pagar'));
    await tester.pumpAndSettle();
    await openPaymentSheet(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('se construye en modo oscuro', (tester) async {
    final h = await withEnergy();
    await h.pump(tester, _screen, theme: AppTheme.dark);
    expect(tester.takeException(), isNull);
  });
}
