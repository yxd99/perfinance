import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/features/automatic_payments/automatic_payments_provider.dart';

import '../household_services/fixtures.dart';
import '../household_services/harness.dart';

void main() {
  final yesterday = DateTime.now().subtract(const Duration(days: 1));

  Future<ProviderContainer> containerWith(WidgetTester tester, {required String status}) async {
    final h = await Harness.create();
    await h.addAuto(auto(nextRun: DateTime(yesterday.year, yesterday.month, yesterday.day)));
    await h.add(service(name: 'Internet', autoId: 'a1', status: status));
    await h.pump(tester, const SizedBox());
    return ProviderScope.containerOf(tester.element(find.byType(SizedBox).first));
  }

  testWidgets('el auto-pago de un servicio en pausa no es un cobro atrasado', (tester) async {
    final c = await containerWith(tester, status: 'paused');
    expect(await c.read(overdueAutomaticPaymentsProvider.future), isEmpty);
  });

  testWidgets('el auto-pago de un servicio en pausa no suma en el resumen', (tester) async {
    final c = await containerWith(tester, status: 'paused');
    final summary = await c.read(dashboardAutomaticPaymentsSummaryProvider.future);
    expect(summary.totalPerMonth, 0);
    expect(summary.byAccount, isEmpty);
  });

  testWidgets('el de un servicio activo sigue contando', (tester) async {
    final c = await containerWith(tester, status: 'active');
    expect(await c.read(overdueAutomaticPaymentsProvider.future), hasLength(1));
  });
}
