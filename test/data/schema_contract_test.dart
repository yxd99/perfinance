import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/debt.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/models/min_payment_config.dart';
import 'package:perfinance/data/models/payment_method.dart';
import 'package:perfinance/data/models/receivable.dart';
import 'package:perfinance/data/models/receivable_payment.dart';
import 'package:perfinance/services/pending_changes.dart';

/// Columnas de Supabase por tabla. Lo genera `scripts/export-app-schema.sh` de
/// `perfinance-supabase`, donde viven las migraciones.
final _schema = jsonDecode(File('test/fixtures/schema.json').readAsStringSync()) as Map<String, dynamic>;

Map<String, Set<String>> _remoteColumns() => (_schema['tables'] as Map<String, dynamic>)
    .map((table, columns) => MapEntry(table, (columns as List).cast<String>().toSet()));

/// Migraciones del otro repo, si está en esta máquina. En CI no está.
final _migrations =
    Directory('${Platform.environment['PERFINANCE_SUPABASE_DIR'] ?? '../perfinance-supabase'}/supabase/migrations');

void main() {
  // Lo que el push envía a Supabase: toJson() menos sync_status (solo local).
  final date = DateTime(2026, 1, 1);
  final pushed = <String, Map<String, dynamic>>{
    'credit_cards': CreditCard(
      id: 'x',
      userId: 'u',
      alias: 'a',
      cutOffDay: 1,
      managementFee: 0,
    ).toJson(),
    'payment_methods': PaymentMethod(id: 'x', userId: 'u', name: 'n', type: 'other').toJson(),
    'expenses': Expense(
      id: 'x',
      userId: 'u',
      amount: 1,
      date: date,
      paymentType: 'credit_card',
      paymentRef: 'r',
    ).toJson(),
    'household_services':
        HouseholdService(id: 'x', userId: 'u', name: 'n', kind: 'agua').toJson(),
    'card_payments': CardPayment(id: 'x', cardId: 'c', amount: 1, date: date).toJson(),
    'min_payment_configs': MinPaymentConfig(
      id: 'x',
      cardId: 'c',
      amount: 1,
      year: 2026,
      month: 1,
    ).toJson(),
    'debts': Debt(
      id: 'x',
      userId: 'u',
      name: 'n',
      totalAmount: 1,
      numberOfInstallments: 1,
      dueDate: date,
    ).toJson(),
    'debt_payments': DebtPayment(id: 'x', debtId: 'd', amount: 1, date: date).toJson(),
    'automatic_payments': AutomaticPayment(
      id: 'x',
      userId: 'u',
      paymentType: 'credit_card',
      paymentRef: 'r',
      amount: 1,
      description: 'd',
      nextRunDate: date,
    ).toJson(),
    'receivables': Receivable(id: 'x', userId: 'u', debtorName: 'n', totalAmount: 1).toJson(),
    'receivable_payments': ReceivablePayment(
      id: 'x',
      receivableId: 'r',
      amount: 1,
      date: date,
    ).toJson(),
  };

  test(
    'schema.json corresponde a la última migración de la app',
    () {
      // Las *_admin_* no cambian las tablas que sincroniza la app.
      final names = _migrations
          .listSync()
          .map((f) => f.uri.pathSegments.last)
          .where((n) => n.endsWith('.sql') && !n.contains('_admin_'))
          .toList()
        ..sort();
      expect(
        _schema['lastMigration'],
        names.last.split('_').first,
        reason: 'Regenera test/fixtures/schema.json con scripts/export-app-schema.sh de perfinance-supabase',
      );
    },
    skip: _migrations.existsSync() ? false : 'perfinance-supabase no está en esta máquina',
  );

  test('schema.json tiene todas las tablas que se suben', () {
    expect(_remoteColumns().keys.toSet(), pushedTables.toSet());
    expect(pushed.keys.toSet(), pushedTables.toSet());
  });

  group('cada columna que el push envía existe en Supabase', () {
    final remote = _remoteColumns();
    pushed.forEach((table, json) {
      test(table, () {
        final sent = json.keys.toSet()..remove('sync_status');
        final missing = sent.difference(remote[table] ?? const {});

        expect(
          missing,
          isEmpty,
          reason: 'schema.json no tiene $table.$missing: crea la migración en perfinance-supabase y regenera el archivo',
        );
      });
    });
  });
}
