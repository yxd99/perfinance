import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/debt.dart';
import 'package:perfinance/data/models/receivable.dart';
import 'package:perfinance/data/repositories/credit_card_repository.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';
import 'package:perfinance/data/repositories/receivable_repository.dart';

import '../../helpers/db_helper.dart';
import '../../helpers/history_seed.dart';

const _deletedAt = '2026-12-01T10:00:00+00:00';

CreditCard _card({String? deletedAt}) => CreditCard(
      id: 'card',
      userId: 'u',
      alias: 'Visa',
      cutOffDay: 15,
      managementFee: 0,
      isActive: deletedAt == null,
      deletedAt: deletedAt,
    );

Debt _debt({String? deletedAt}) => Debt(
      id: 'debt',
      userId: 'u',
      name: 'Moto',
      totalAmount: 1000,
      numberOfInstallments: 10,
      dueDate: DateTime(2026, 12, 1),
      status: deletedAt == null ? DebtStatus.active : DebtStatus.hidden,
      deletedAt: deletedAt,
    );

Receivable _receivable({String? deletedAt}) => Receivable(
      id: 'recv',
      userId: 'u',
      debtorName: 'Ana',
      totalAmount: 1000,
      status: deletedAt == null ? ReceivableStatus.active : ReceivableStatus.hidden,
      deletedAt: deletedAt,
    );

void main() {
  late dynamic db;
  late CreditCardRepository cards;
  late DebtRepository debts;
  late ReceivableRepository receivables;

  setUp(() async {
    db = await openTestDatabase();
    cards = CreditCardRepository(null, dbOverride: db);
    debts = DebtRepository(null, dbOverride: db);
    receivables = ReceivableRepository(null, dbOverride: db);
  });
  tearDown(() async => db.close());

  test('el pull guarda deleted_at y la fila no aparece en las lecturas', () async {
    await seedHistory(db);
    await cards.upsertFromRemote(_card(deletedAt: _deletedAt));
    await debts.upsertFromRemote(_debt(deletedAt: _deletedAt));
    await receivables.upsertFromRemote(_receivable(deletedAt: _deletedAt));

    for (final (table, id) in [(tableCreditCards, 'card'), (tableDebts, 'debt'), (tableReceivables, 'recv')]) {
      expect((await rowById(db, table, id))['deleted_at'], _deletedAt, reason: table);
    }
    expect(await cards.getAll('u', includeInactive: true), isEmpty);
    expect(await cards.getById('card'), isNull);
    expect(await debts.getAll('u'), isEmpty);
    expect(await debts.getById('debt'), isNull);
    expect(await receivables.getAll('u'), isEmpty);
    expect(await receivables.getAll('u', status: ReceivableStatus.hidden), isEmpty);
    expect(await receivables.getById('recv'), isNull);
    // Sus pagos siguen ahí.
    expect(await idsIn(db, tableCardPayments), ['cp1', 'cp2']);
    expect(await idsIn(db, tableDebtPayments), ['dp1', 'dp2']);
    expect(await idsIn(db, tableReceivablePayments), ['rp1', 'rp2']);
  });

  test('un dispositivo nuevo recibe la fila ya borrada y conoce su nombre', () async {
    await cards.upsertFromRemote(_card(deletedAt: _deletedAt));
    await debts.upsertFromRemote(_debt(deletedAt: _deletedAt));
    await receivables.upsertFromRemote(_receivable(deletedAt: _deletedAt));

    expect(await cards.getNames('u'), {'card': 'Visa'});
    expect(await debts.getNames('u'), {'debt': 'Moto'});
    expect(await receivables.getNames('u'), {'recv': 'Ana'});
    expect(await cards.getNames('otro'), isEmpty);
  });

  test('el pull no pisa una fila local con cambios pendientes', () async {
    await seedHistory(db, syncStatus: 'pending_update');
    await cards.upsertFromRemote(_card(deletedAt: _deletedAt));
    await debts.upsertFromRemote(_debt(deletedAt: _deletedAt));
    await receivables.upsertFromRemote(_receivable(deletedAt: _deletedAt));

    expect((await cards.getAll('u')).single.deletedAt, isNull);
    expect((await debts.getAll('u')).single.deletedAt, isNull);
    expect((await receivables.getAll('u')).single.deletedAt, isNull);
  });

  test('un borrado pendiente de subir sobrevive al pull de la fila viva', () async {
    await seedHistory(db);
    await cards.delete('card');
    await cards.upsertFromRemote(_card());

    final pending = (await cards.getPendingForPush('u')).single;
    expect(pending.deletedAt, isNotNull);
  });
}
