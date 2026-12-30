import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/household_services/service_detail_screen.dart';

import 'fixtures.dart';
import 'harness.dart';

/// Servicio vinculado con el cobro del 13 de enero por validar (hoy es 14).
Future<Harness> linked({bool hideValues = false}) async {
  final h = await Harness.create(hideValues: hideValues);
  await h.addAuto(auto(nextRun: DateTime(2027, 2, 13)));
  await h.add(service(name: 'Internet', dueDay: 13, autoId: 'a1'), [
    payment(DateTime(2027, 1, 13), 89900, id: 'c1', confirmed: false),
  ]);
  return h;
}

const question = '¿Se hizo el pago de Internet?';

void main() {
  Future<Map<String, Object?>> charge(Harness h) async =>
      (await h.rows('expenses')).single;

  Future<Harness> open(WidgetTester tester, {bool hideValues = false}) async {
    final h = await linked(hideValues: hideValues);
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    return h;
  }

  testWidgets('la hoja sale al abrir; "Ahora no" la cierra y el botón la reabre',
      (tester) async {
    final h = await open(tester);
    expect(find.text(question), findsOneWidget);
    await tester.tap(find.text('Ahora no'));
    await tester.pumpAndSettle();
    expect(find.text(question), findsNothing);
    expect(find.text('Se registró ayer, 13 de enero · \$89.900'), findsOneWidget);
    expect((await charge(h))['service_validated_at'], isNull);
    await tester.tap(find.text('Validar el cobro'));
    await tester.pumpAndSettle();
    expect(find.text(question), findsOneWidget);
  });

  testWidgets('la hoja sale una vez si el cobro llega con el servicio abierto',
      (tester) async {
    final h = await Harness.create();
    await h.addAuto(auto(nextRun: DateTime(2027, 1, 13)));
    await h.add(service(name: 'Internet', dueDay: 13, autoId: 'a1'));
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'));
    expect(find.text(question), findsNothing);

    Future<void> reload() async {
      ProviderScope.containerOf(tester.element(find.byType(ServiceDetailScreen)))
          .invalidate(expensesListProvider);
      await tester.pumpAndSettle();
    }

    await h.expenses.insert(payment(DateTime(2027, 1, 13), 89900, id: 'c1', confirmed: false));
    await reload();
    expect(find.text(question), findsOneWidget);

    await tester.tap(find.text('Ahora no'));
    await tester.pumpAndSettle();
    await reload();
    expect(find.text(question), findsNothing);
  });

  testWidgets('"Sí, se cobró" confirma el egreso', (tester) async {
    final h = await open(tester);
    await tester.tap(find.text('Sí, se cobró'));
    await tester.pumpAndSettle();
    expect((await charge(h))['service_validated_at'], isNotNull);
    expect(find.text(question), findsNothing);
  });

  testWidgets('"Fue otro valor" corrige el egreso y el auto-pago, sin "Deshacer"',
      (tester) async {
    final h = await open(tester);
    await tester.tap(find.text('Fue otro valor'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '94900');
    await tester.pumpAndSettle();
    expect(find.text('\$5.000 más de lo registrado'), findsOneWidget);
    expect(find.text('Usar este valor desde febrero'), findsOneWidget);
    await tester.tap(find.text('Guardar valor'));
    await tester.pumpAndSettle();

    expect((await charge(h))['amount'], 94900);
    expect((await charge(h))['service_validated_at'], isNotNull);
    expect((await h.rows('expenses')), hasLength(1));
    expect((await h.rows('automatic_payments')).single['amount'], 94900);
    expect(find.text('Pago validado por \$94.900.'), findsOneWidget);
    expect(find.text('Deshacer'), findsNothing);
  });

  testWidgets('"No se cobró" quita el egreso y "Deshacer" lo devuelve igual',
      (tester) async {
    final h = await open(tester);
    await tester.tap(find.text('No se cobró'));
    await tester.pumpAndSettle();
    expect((await h.rows('expenses')).where((r) => r['sync_status'] != 'pending_delete'),
        isEmpty);
    expect(find.text('Quitamos el egreso de \$89.900'), findsOneWidget);
    expect(find.text('Enero está sin pagar'), findsOneWidget);
    expect(find.text('El próximo cobro automático sigue siendo el 13 de febrero.'),
        findsOneWidget);
    expect(find.text('No se cobró'), findsNothing);

    await tester.tap(find.text('Deshacer'));
    await tester.pumpAndSettle();
    final back = await charge(h);
    expect(back['id'], 'c1');
    expect(back['service_validated_at'], isNull);
    expect(back['sync_status'], isNot('pending_delete'));
  });

  testWidgets('un doble toque en "Sí, se cobró" no cierra el detalle', (tester) async {
    await open(tester);
    await tester.tap(find.text('Sí, se cobró'));
    await tester.tap(find.text('Sí, se cobró'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(ServiceDetailScreen), findsOneWidget);
    expect(find.text('AUTO-PAGO VINCULADO'), findsOneWidget);
  });

  testWidgets('el interruptor del detalle cambia validation_enabled', (tester) async {
    final h = await open(tester);
    await tester.tap(find.text('Ahora no'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preguntarme si se hizo el pago'));
    await tester.pumpAndSettle();
    expect((await h.rows('household_services')).single['validation_enabled'], 0);
  });

  testWidgets('"Desvincular" elimina o conserva el auto-pago; los egresos quedan',
      (tester) async {
    for (final keep in [false, true]) {
      final h = await open(tester);
      await tester.tap(find.text('Ahora no'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Desvincular'));
      await tester.pumpAndSettle();
      if (keep) await tester.tap(find.text('Conservarlo aparte'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Desvincular'));
      await tester.pumpAndSettle();

      expect((await h.rows('household_services')).single['automatic_payment_id'], isNull);
      final autos = (await h.rows('automatic_payments'))
          .where((r) => r['sync_status'] != 'pending_delete');
      expect(autos, hasLength(keep ? 1 : 0));
      expect(await h.rows('expenses'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('"Eliminar" un servicio vinculado pregunta por el auto-pago', (tester) async {
    for (final label in ['Eliminar servicio y auto-pago', 'Eliminar solo el servicio']) {
      final h = await open(tester);
      await tester.tap(find.text('Ahora no'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<bool>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();
      expect(
          find.text('Tiene un auto-pago de \$89.900 cada mes. '
              'Los pagos que ya se registraron se quedan en Egresos.'),
          findsOneWidget);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();

      final autos = (await h.rows('automatic_payments'))
          .where((r) => r['sync_status'] != 'pending_delete');
      expect(autos, hasLength(label.contains('y auto') ? 0 : 1));
      expect(await h.rows('expenses'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a 320 px con letra doble, oscuro y valores ocultos no se desborda',
      (tester) async {
    final h = await linked(hideValues: true);
    await h.pump(tester, const ServiceDetailScreen(serviceId: 's1'),
        size: const Size(320, 640), textScale: 2, theme: ThemeData.dark());
    expect(find.textContaining('89.900'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
