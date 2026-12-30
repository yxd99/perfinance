import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/payment_method.dart';
import 'package:perfinance/data/repositories/automatic_payment_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/automatic_payments/automatic_payment_form_screen.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:perfinance/services/sync_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

class _FakeUser extends Fake implements User {
  @override
  String get id => 'user-1';
}

class _FakeSync extends Fake implements SyncService {
  @override
  Future<void> pushPendingIfOnline() async {}
}

void main() {
  late Database db;
  late AutomaticPaymentRepository repo;

  AutomaticPayment payment(String status) => AutomaticPayment(
        id: 'auto-1',
        userId: 'user-1',
        paymentType: 'payment_method',
        paymentRef: 'method-1',
        amount: 89900,
        description: 'Internet',
        nextRunDate: DateTime(2020, 1, 22),
        paymentDayOfMonth: 22,
        status: status,
      );

  Future<void> open(WidgetTester tester, String status) async {
    sqfliteFfiInit();
    db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: appSchemaVersion,
        singleInstance: false,
        onCreate: createAppSchema,
      ),
    );
    addTearDown(() => db.close());
    repo = AutomaticPaymentRepository(null, dbOverride: db);
    await repo.insert(payment(status));
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWith((ref) async => db),
        authStateProvider.overrideWith((ref) => Stream.value(_FakeUser())),
        syncServiceProvider.overrideWithValue(_FakeSync()),
        creditCardsListProvider.overrideWith((ref) async => []),
        paymentMethodsListProvider.overrideWith(
          (ref) async => [PaymentMethod(id: 'method-1', userId: 'user-1', type: 'cash', name: 'Efectivo')],
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: AutomaticPaymentFormScreen(edit: payment(status)),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<AutomaticPayment> save(WidgetTester tester) async {
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    return (await repo.getAll('user-1')).single;
  }

  testWidgets('editar un pago en pausa lo deja en pausa', (tester) async {
    await open(tester, 'paused');
    expect(find.text('En pausa'), findsOneWidget);
    expect(find.text('No genera egresos'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Internet casa');

    final saved = await save(tester);

    expect(saved.description, 'Internet casa');
    expect(saved.status, 'paused');
    expect(saved.nextRunDate, DateTime(2020, 1, 22));
  });

  testWidgets('apagar "En pausa" lo reactiva sin fechas ya pasadas', (tester) async {
    await open(tester, 'paused');
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    final saved = await save(tester);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    expect(saved.status, 'active');
    expect(saved.nextRunDate.day, 22);
    expect(saved.nextRunDate.isBefore(today), isFalse);
    expect(saved.nextRunDate.difference(today).inDays, lessThanOrEqualTo(31));
  });

  testWidgets('un pago activo no muestra el interruptor y sigue activo', (tester) async {
    await open(tester, 'active');
    expect(find.text('En pausa'), findsNothing);

    expect((await save(tester)).status, 'active');
  });
}
