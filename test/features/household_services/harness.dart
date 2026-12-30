import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/repositories/automatic_payment_repository.dart';
import 'package:perfinance/services/connectivity_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/models/payment_method.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/services/reminder_scheduler.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:perfinance/services/sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import 'fake_reminders.dart';

final testToday = DateTime(2027, 1, 14);

class _FakeUser extends Fake implements User {
  @override
  String get id => 'u1';
}

class FakeSync extends Fake implements SyncService {
  /// La sincronización completa falla, como sin señal.
  bool failSync = false;
  int fullSyncs = 0;

  @override
  Future<void> pushPendingIfOnline() async {}

  @override
  Future<void> syncNow({bool silent = false}) async {
    fullSyncs++;
    if (failSync) throw Exception('sin red');
  }
}

class Harness {
  Harness(this.db)
      : services = HouseholdServiceRepository(null, dbOverride: db),
        expenses = ExpenseRepository(null, dbOverride: db);

  final Database db;
  final HouseholdServiceRepository services;
  final ExpenseRepository expenses;
  final FakeSync sync = FakeSync();
  bool online = true;
  final FakeReminderNotifications reminders = FakeReminderNotifications();

  /// Operaciones que reportó el programador de avisos.
  final List<String> reported = [];

  Future<void> addAuto(AutomaticPayment a) =>
      AutomaticPaymentRepository(null, dbOverride: db).insert(a);

  Future<List<Map<String, Object?>>> rows(String table) => db.query(table);

  static Future<Harness> create({bool hideValues = false}) async {
    SharedPreferences.setMockInitialValues({'hide_values': hideValues});
    sqfliteFfiInit();
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: appSchemaVersion,
        singleInstance: false,
        onCreate: createAppSchema,
      ),
    );
    addTearDown(db.close);
    return Harness(db);
  }

  Future<void> add(HouseholdService s, [List<Expense> payments = const []]) async {
    await services.insert(s);
    for (final p in payments) {
      await expenses.insert(p);
    }
  }

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    Size size = const Size(400, 2400),
    double textScale = 1,
    ThemeData? theme,
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWith((ref) async => db),
        authStateProvider.overrideWith((ref) => Stream.value(_FakeUser())),
        syncServiceProvider.overrideWithValue(sync),
        reminderNotificationsProvider.overrideWithValue(reminders),
        reminderReportProvider.overrideWithValue((e, st, operation) => reported.add(operation)),
        isOnlineProvider.overrideWith((ref) => online),
        todayProvider.overrideWith((ref) => testToday),
        creditCardsListProvider.overrideWith(
          (ref) async => [
            CreditCard(id: 'visa', userId: 'u1', alias: 'Visa', cutOffDay: 5, managementFee: 0),
          ],
        ),
        paymentMethodsListProvider.overrideWith(
          (ref) async => [PaymentMethod(id: 'debito', userId: 'u1', type: 'debit', name: 'Débito')],
        ),
        ...overrides,
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    ));
    await tester.pumpAndSettle();
  }
}
