import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/services/sync_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

class FakeSyncService implements SyncService {
  var pushes = 0;

  @override
  Future<void> pushPendingIfOnline() async => pushes++;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Base en memoria sin isolate: dentro de `testWidgets` el isolate de ffi no
/// responde al reloj simulado.
Future<Database> openWidgetTestDatabase() async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfiNoIsolate.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: appSchemaVersion,
      singleInstance: false,
      onCreate: createAppSchema,
      onUpgrade: upgradeAppSchema,
    ),
  );
  addTearDown(db.close);
  return db;
}

Future<void> seedCard(Database db, {String id = 'visa', String alias = 'Visa'}) => db.insert(tableCreditCards, {
  'id': id,
  'user_id': 'u1',
  'alias': alias,
  'cut_off_day': 30,
  'management_fee': 0,
  'sync_status': 'synced',
});

Future<void> seedAccounts(Database db) async {
  for (final (id, name, type) in [('debito', 'Débito', 'debito'), ('efectivo', 'Efectivo', 'efectivo')]) {
    await db.insert(tablePaymentMethods, {
      'id': id,
      'user_id': 'u1',
      'name': name,
      'type': type,
      'sync_status': 'synced',
    });
  }
}

Future<void> seedCardPurchase(Database db, double amount, {String cardId = 'visa'}) => db.insert(tableExpenses, {
  'id': 'purchase-$amount',
  'user_id': 'u1',
  'amount': amount,
  'date': DateTime.now().toIso8601String(),
  'payment_type': 'credit_card',
  'payment_ref': cardId,
  'sync_status': 'synced',
});

Future<void> seedCardPayment(
  Database db,
  String id,
  double amount, {
  String? account,
  bool adjustment = false,
  String cardId = 'visa',
  DateTime? date,
}) => db.insert(tableCardPayments, {
  'id': id,
  'card_id': cardId,
  'amount': amount,
  'date': (date ?? DateTime.now()).toIso8601String(),
  'payment_method_id': account,
  'is_adjustment': adjustment ? 1 : 0,
  'sync_status': 'synced',
});

Future<void> seedDebt(Database db, {String status = 'active'}) => db.insert(tableDebts, {
  'id': 'curso',
  'user_id': 'u1',
  'name': 'Curso de inglés',
  'total_amount': 900000,
  'number_of_installments': 6,
  'due_date': '2099-02-05',
  'status': status,
  'sync_status': 'synced',
});

Future<void> seedDebtPayment(Database db, String id, double amount, {String? account}) =>
    db.insert(tableDebtPayments, {
      'id': id,
      'debt_id': 'curso',
      'amount': amount,
      'date': DateTime.now().toIso8601String(),
      'payment_method_id': account,
      'sync_status': 'synced',
    });

Future<List<Map<String, Object?>>> cardPayments(Database db) => db.query(tableCardPayments);
Future<List<Map<String, Object?>>> debtPayments(Database db) => db.query(tableDebtPayments);
Future<String> debtStatus(Database db) async => (await db.query(tableDebts)).single['status'] as String;

/// Pantalla alta para que las listas construyan todas sus filas.
void useTallPhone(WidgetTester tester, {Size size = const Size(390, 1800)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget paymentsApp(Database db, Widget home, {List<Override> overrides = const [], FakeSyncService? sync}) {
  return ProviderScope(
    overrides: [
      databaseProvider.overrideWith((ref) async => db),
      authStateProvider.overrideWith(
        (ref) => Stream.value(const User(id: 'u1', appMetadata: {}, userMetadata: {}, aud: '', createdAt: '')),
      ),
      syncServiceProvider.overrideWithValue(sync ?? FakeSyncService()),
      ...overrides,
    ],
    child: MaterialApp(theme: AppTheme.light, home: home),
  );
}

/// Un botón que abre algo desde fuera de las pantallas de detalle.
Widget opener(Future<void> Function(BuildContext context) open) => Scaffold(
  body: Builder(
    builder: (context) => TextButton(onPressed: () => open(context), child: const Text('abrir')),
  ),
);
