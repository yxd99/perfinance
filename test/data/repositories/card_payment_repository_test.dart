import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/repositories/card_payment_repository.dart';
import 'package:perfinance/data/repositories/credit_card_repository.dart';

import '../../helpers/db_helper.dart';
import '../../helpers/history_seed.dart';

CardPayment _payment({
  String id = 'new',
  double amount = 300,
  String? paymentMethodId = 'pm-1',
  bool isAdjustment = false,
  DateTime? date,
}) =>
    CardPayment(
      id: id,
      cardId: 'card',
      amount: amount,
      date: date ?? DateTime(2026, 11, 2),
      paymentMethodId: paymentMethodId,
      isAdjustment: isAdjustment,
    );

void main() {
  late dynamic db;
  late CardPaymentRepository repo;

  setUp(() async {
    db = await openTestDatabase();
    repo = CardPaymentRepository(null, dbOverride: db);
    await seedHistory(db);
  });
  tearDown(() async => db.close());

  Future<CardPayment> read(String id) async => (await repo.getByCardId('card')).singleWhere((p) => p.id == id);

  test('insert guarda la cuenta de origen y si es ajuste', () async {
    await repo.insert(_payment(isAdjustment: true));
    final p = await read('new');
    expect(p.paymentMethodId, 'pm-1');
    expect(p.isAdjustment, isTrue);
    expect(p.syncStatus, 'pending_insert');
  });

  test('un pago sin cuenta queda "Sin cuenta" y no es ajuste', () async {
    final p = await read('cp1');
    expect(p.paymentMethodId, isNull);
    expect(p.isAdjustment, isFalse);
  });

  test('update cambia monto, fecha y cuenta y deja el pago por subir', () async {
    await repo.update(_payment(id: 'cp1', amount: 750, date: DateTime(2026, 9, 1)));
    final p = await read('cp1');
    expect(p.amount, 750);
    expect(p.date, DateTime(2026, 9, 1));
    expect(p.paymentMethodId, 'pm-1');
    expect(p.syncStatus, 'pending_update');
    expect((await repo.getPendingForPush()).map((p) => p.id), ['cp1']);
  });

  test('update puede quitar la cuenta', () async {
    await repo.insert(_payment());
    await repo.update(_payment(paymentMethodId: null));
    expect((await read('new')).paymentMethodId, isNull);
  });

  test('editar un pago nunca subido lo deja pending_insert', () async {
    await repo.insert(_payment());
    await repo.update(_payment(amount: 10));
    expect((await read('new')).syncStatus, 'pending_insert');
  });

  test('el pull guarda cuenta y ajuste sin pisar cambios pendientes', () async {
    await repo.upsertFromRemote(_payment(id: 'cp1', isAdjustment: true));
    final pulled = await read('cp1');
    expect(pulled.paymentMethodId, 'pm-1');
    expect(pulled.isAdjustment, isTrue);
    expect(pulled.syncStatus, 'synced');

    await repo.update(_payment(id: 'cp2', amount: 1));
    await repo.upsertFromRemote(_payment(id: 'cp2', amount: 999, paymentMethodId: null));
    final kept = await read('cp2');
    expect(kept.amount, 1);
    expect(kept.paymentMethodId, 'pm-1');
  });

  test('getAllForUser incluye tarjetas borradas y excluye pagos borrados y de otros usuarios', () async {
    await db.insert(tableCreditCards, {'id': 'otra', 'user_id': 'u2', 'alias': 'x', 'cut_off_day': 1});
    await db.insert(tableCardPayments, {'id': 'ajeno', 'card_id': 'otra', 'amount': 1.0, 'date': '2026-10-01'});
    await repo.markPendingDelete('cp1');
    await CreditCardRepository(null, dbOverride: db).delete('card');

    expect((await repo.getAllForUser('u')).map((p) => p.id), ['cp2']);
  });
}
