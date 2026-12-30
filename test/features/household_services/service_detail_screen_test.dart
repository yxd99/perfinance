import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/features/household_services/service_detail_screen.dart';

import 'fixtures.dart';
import 'harness.dart';

const _screen = ServiceDetailScreen(serviceId: 's1');

void main() {
  /// Un pago por mes en 2026; el servicio vence el 15 de enero de 2027.
  Future<Harness> withPayments(Map<int, double> byMonth) async {
    final h = await Harness.create();
    await h.add(service(due: DateTime(2027, 1, 15), estimate: 142000), [
      for (final e in byMonth.entries) payment(DateTime(2026, e.key, 14), e.value),
    ]);
    return h;
  }

  const six = {7: 110000.0, 8: 118000.0, 9: 126000.0, 10: 141500.0, 11: 133200.0, 12: 142000.0};

  testWidgets('sin pagos explica qué verá', (tester) async {
    final h = await withPayments({});
    await h.pump(tester, _screen);
    expect(find.text('Vence mañana'), findsOneWidget);
    expect(find.text('Viernes 15 de enero · cerca de \$142.000'), findsOneWidget);
    expect(find.text('Todavía no hay pagos'), findsOneWidget);
    expect(find.text('Registrar pago'), findsOneWidget);
    expect(find.text('Sin elegir'), findsOneWidget);
  });

  testWidgets('con un solo pago no compara', (tester) async {
    final h = await withPayments({12: 142000});
    await h.pump(tester, _screen);
    expect(find.text('Este es tu primer pago'), findsOneWidget);
    expect(find.text('Con el segundo te decimos si subió o bajó'), findsOneWidget);
  });

  testWidgets('con seis pagos compara, lista tres y despliega el resto', (tester) async {
    final h = await withPayments(six);
    await h.pump(tester, _screen);
    expect(find.text('\$8.800 más que en noviembre'), findsOneWidget);
    expect(find.text('Diciembre'), findsOneWidget);
    expect(find.text('Septiembre'), findsNothing);

    await tester.tap(find.text('Ver los 6 pagos'));
    await tester.pumpAndSettle();
    expect(find.text('Septiembre'), findsOneWidget);
    expect(find.text('Julio'), findsOneWidget);
  });

  testWidgets('tocar una barra cambia la comparación', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await withPayments(six);
    await h.pump(tester, _screen);
    await tester.tap(find.bySemanticsLabel(RegExp('^Octubre, ')));
    await tester.pumpAndSettle();
    expect(find.text('\$15.500 más que en septiembre'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('avisa de un mes sin pago', (tester) async {
    final h = await withPayments({9: 37900, 11: 41300, 12: 38500});
    await h.pump(tester, _screen);
    expect(
      find.text('No hay un pago registrado en octubre. No cuenta en el promedio.'),
      findsOneWidget,
    );
  });

  testWidgets('avisa de dos pagos en enero', (tester) async {
    final h = await Harness.create();
    await h.add(service(due: DateTime(2027, 2, 15)), [
      payment(DateTime(2027, 1, 15), 100000),
      payment(DateTime(2027, 1, 16), 100000),
    ]);
    await h.pump(tester, _screen);
    expect(find.text('Enero tiene 2 pagos. Si uno está repetido, elimínalo.'), findsOneWidget);
    expect(find.text('Enero'), findsNWidgets(2));
    expect(find.text('Enero está pagado'), findsOneWidget);
    expect(find.text('El próximo vence el 15 de febrero'), findsOneWidget);
    expect(find.text('Registrar pago'), findsNothing);
  });

  testWidgets('eliminar el pago devuelve el servicio a por pagar', (tester) async {
    final h = await Harness.create();
    await h.add(service(due: DateTime(2027, 2, 15)), [payment(DateTime(2027, 1, 15), 100000)]);
    await h.pump(tester, _screen);
    expect(find.text('Enero está pagado'), findsOneWidget);

    await tester.tap(find.byIcon(CupertinoIcons.ellipsis_circle));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Eliminar'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
    await tester.pumpAndSettle();

    expect(await h.expenses.getAll('u1'), isEmpty);
    expect((await h.services.getById('s1'))!.nextDueDate, DateTime(2027, 1, 15));
    expect(find.text('Vence mañana'), findsOneWidget);
  });

  testWidgets('vencido', (tester) async {
    final h = await Harness.create();
    await h.add(service(frequency: 'bimestral', due: DateTime(2027, 1, 12), estimate: 96400));
    await h.pump(tester, _screen);
    expect(find.text('Venció hace 2 días'), findsOneWidget);
    expect(find.text('Martes 12 de enero · cerca de \$96.400'), findsOneWidget);
    expect(find.text('Cada 2 meses'), findsOneWidget);
  });

  testWidgets('no se desborda en 320 px con texto al doble', (tester) async {
    final h = await withPayments(six);
    await h.pump(tester, _screen, size: const Size(320, 640), textScale: 2);
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('se construye en modo oscuro', (tester) async {
    final h = await withPayments(six);
    await h.pump(tester, _screen, theme: AppTheme.dark);
    expect(tester.takeException(), isNull);
  });
}
