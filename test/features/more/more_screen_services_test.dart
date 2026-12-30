import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/features/auth/account_service.dart';
import 'package:perfinance/features/household_services/household_services_screen.dart';
import 'package:perfinance/features/more/more_screen.dart';

import '../household_services/harness.dart';

void main() {
  testWidgets('Más abre Servicios del hogar, antes de Auto-pagos', (tester) async {
    final h = await Harness.create();
    await h.pump(
      tester,
      const Scaffold(body: MoreScreen()),
      overrides: [
        accountInfoProvider.overrideWith(
          (ref) => const AccountInfo(email: 'ana@gmail.com', name: 'Ana'),
        ),
      ],
    );

    expect(find.text('Energía, agua, gas, internet y más'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Servicios del hogar')).dy,
      lessThan(tester.getTopLeft(find.text('Auto-pagos')).dy),
    );
    await tester.tap(find.text('Servicios del hogar'));
    await tester.pumpAndSettle();
    expect(find.byType(HouseholdServicesScreen), findsOneWidget);
  });
}
