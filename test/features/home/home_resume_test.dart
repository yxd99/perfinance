import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/features/home/home_screen.dart';

import '../household_services/fixtures.dart';
import '../household_services/harness.dart';

void main() {
  testWidgets('al volver a la app se generan los cobros que vencieron entretanto',
      (tester) async {
    // Sin red: no sincroniza, solo genera.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => ['none'],
    );
    final h = await Harness.create();
    await h.pump(tester, const HomeScreen());
    expect(await h.rows('expenses'), isEmpty);

    // Venció con la app en segundo plano.
    final now = DateTime.now();
    await h.addAuto(auto(nextRun: DateTime(now.year, now.month, now.day)));
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();

    expect(await h.rows('expenses'), hasLength(1));
  });
}
