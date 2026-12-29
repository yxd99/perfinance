import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/core/widgets/row_actions_button.dart';

Widget _app(Widget child, {TargetPlatform platform = TargetPlatform.android}) => MaterialApp(
      theme: AppTheme.light.copyWith(platform: platform),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('a la vista: abre las acciones y corre la elegida ($platform)', (tester) async {
      final calls = <String>[];
      await tester.pumpWidget(_app(
        RowActionsButton(
          title: 'Nequi',
          actions: [
            RowAction(label: 'Editar', onSelected: () => calls.add('edit')),
            RowAction(label: 'Eliminar', destructive: true, onSelected: () => calls.add('delete')),
          ],
        ),
        platform: platform,
      ));

      final button = find.bySemanticsLabel('Acciones de Nequi');
      expect(button, findsOneWidget);
      expect(tester.getSize(button).height, greaterThanOrEqualTo(44));

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Editar'), findsOneWidget);
      expect(find.text('Eliminar'), findsOneWidget);

      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();
      expect(calls, ['delete']);
      // La hoja se cierra antes de correr la acción.
      expect(find.text('Editar'), findsNothing);
    });

    testWidgets('cancelar no corre nada ($platform)', (tester) async {
      final calls = <String>[];
      await tester.pumpWidget(_app(
        RowActionsButton(title: 'Nequi', actions: [RowAction(label: 'Editar', onSelected: () => calls.add('edit'))]),
        platform: platform,
      ));
      await tester.tap(find.bySemanticsLabel('Acciones de Nequi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
    });
  }

  testWidgets('hoja de Android con texto grande en 360×640: se desplaza y todo se alcanza', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final calls = <String>[];
    const labels = ['Editar alias', 'Rotar API key', 'Eliminar'];
    await tester.pumpWidget(_app(
      RowActionsButton(
        title: 'AUTOMATIZACIÓN DEL BANCO',
        actions: [for (final l in labels) RowAction(label: l, onSelected: () => calls.add(l))],
      ),
    ));

    for (final label in [...labels, 'Cancelar']) {
      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    }
    expect(calls, labels);
  });
}
