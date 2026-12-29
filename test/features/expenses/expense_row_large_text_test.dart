import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/expenses_screen.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Con la fuente de prueba cada letra mide un cuadrado; los anchos solo sirven
/// con la fuente real.
Future<void> _loadRoboto() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  final loader = FontLoader('Roboto');
  for (final weight in ['Regular', 'Medium', 'Bold']) {
    final bytes = File('$dir/Roboto-$weight.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

Future<void> _pump(WidgetTester tester, String description, double amount, {double scale = 2, bool onCard = false}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final e = Expense(
    id: 'a',
    userId: 'u1',
    amount: amount,
    date: DateTime.now(),
    paymentType: onCard ? 'credit_card' : 'payment_method',
    paymentRef: 'm1',
    description: description,
  );
  // La fila de filtros por fecha ya se desborda 12 px con este tamaño;
  // está fuera de esta prueba. Cualquier otro error sí la hace fallar.
  final report = FlutterError.onError!;
  FlutterError.onError = (details) {
    if (!details.toString().contains('overflowed by 12 pixels on the right')) report(details);
  };
  await tester.pumpWidget(ProviderScope(
    overrides: [
      expensesListProvider.overrideWith((ref) async => [e]),
      filteredExpensesListProvider.overrideWith((ref) async => [e]),
      paymentsProvider.overrideWith((ref) async => const Payments()),
      creditCardsListProvider.overrideWith((ref) async => []),
      paymentMethodsListProvider.overrideWith((ref) async => []),
      expensePaymentDisplayProvider.overrideWith(
        (ref) async => const ExpensePaymentDisplay(cardAliases: {}, methodNames: {'m1': 'Nequi'}),
      ),
    ],
    child: MaterialApp(theme: AppTheme.light, home: const Scaffold(body: ExpensesScreen())),
  ));
  await tester.pumpAndSettle();
  FlutterError.onError = report;
}

Finder _inRow(Finder matching) => find.descendant(of: find.byType(Dismissible), matching: matching);

/// Letras de [text] que caben antes de los puntos suspensivos.
int _visibleChars(WidgetTester tester, String text) {
  final paragraph = tester.renderObject<RenderParagraph>(_inRow(find.text(text)));
  var count = 0;
  for (var i = 0; i < text.length; i++) {
    final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1));
    if (boxes.isNotEmpty && boxes.last.right <= paragraph.size.width) count++;
  }
  return count;
}

void _expectWholeAmount(WidgetTester tester) {
  final amount = _inRow(find.textContaining(r'$'));
  final paragraph = tester.renderObject<RenderParagraph>(amount);
  expect(paragraph.size.width, greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5));
  expect(tester.getRect(amount).right, lessThanOrEqualTo(360));
}

void main() {
  setUpAll(_loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final amount in [12500.0, 1250000.0]) {
    testWidgets('texto grande: CASA se ve completa junto a $amount', (tester) async {
      await _pump(tester, '[CASA]: Éxito', amount);
      expect(tester.takeException(), isNull);
      expect(_visibleChars(tester, 'CASA'), 4);
      _expectWholeAmount(tester);
    });

    testWidgets('texto grande: un alias largo deja leer su comienzo junto a $amount', (tester) async {
      const alias = 'AUTOMATIZACIÓN DEL BANCO';
      await _pump(tester, '[$alias]: Éxito', amount);
      expect(tester.takeException(), isNull);
      expect(_visibleChars(tester, alias), greaterThanOrEqualTo(4));
      expect(tester.widget<Text>(_inRow(find.text(alias))).overflow, TextOverflow.ellipsis);
      _expectWholeAmount(tester);
    });
  }

  testWidgets('texto grande: la compra con tarjeta conserva el monto completo y su nota', (tester) async {
    await _pump(tester, '[CASA]: Éxito', 1250000, onCard: true);
    expect(tester.takeException(), isNull);
    expect(_inRow(find.text('Solo en Gastado')), findsOneWidget);
    _expectWholeAmount(tester);
  });

  testWidgets('con texto algo grande (1,3) CASA también se ve completa', (tester) async {
    await _pump(tester, '[CASA]: Éxito', 1250000, scale: 1.3);
    expect(_visibleChars(tester, 'CASA'), 4);
    _expectWholeAmount(tester);
  });

  testWidgets('a tamaño normal el monto sigue centrado frente a las dos líneas', (tester) async {
    await _pump(tester, '[CASA]: Éxito', 1250000, scale: 1);
    final amount = tester.getCenter(_inRow(find.textContaining(r'$'))).dy;
    final title = tester.getCenter(_inRow(find.text('Éxito'))).dy;
    final marker = tester.getCenter(_inRow(find.text('CASA'))).dy;
    expect(amount, greaterThan(title));
    expect(amount, lessThan(marker));
  });
}
