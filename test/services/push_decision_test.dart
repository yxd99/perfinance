import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/services/push_decision.dart';

void main() {
  test('insert y update suben la fila, delete la borra y synced no hace nada', () {
    expect(pushActionFor('pending_insert'), PushAction.upsert);
    expect(pushActionFor('pending_update'), PushAction.upsert);
    expect(pushActionFor('pending_delete'), PushAction.delete);
    expect(pushActionFor('synced'), PushAction.skip);
  });

  CreditCard card({String? deletedAt}) => CreditCard(
        id: 'c',
        userId: 'u',
        alias: 'a',
        cutOffDay: 1,
        managementFee: 0,
        syncStatus: 'pending_update',
        deletedAt: deletedAt,
      );

  test('no envía columnas locales ni un deleted_at vacío que deshaga un borrado', () {
    final payload = remotePayload(card().toJson());
    for (final key in ['sync_status', 'updated_at', 'created_at', 'deleted_at']) {
      expect(payload.containsKey(key), isFalse, reason: key);
    }
    expect(payload['alias'], 'a');
  });

  test('una fila borrada envía deleted_at', () {
    final payload = remotePayload(card(deletedAt: '2026-12-01T00:00:00Z').toJson());
    expect(payload['deleted_at'], '2026-12-01T00:00:00Z');
  });

  test('los pagos envían la cuenta aunque sea null y el ajuste como booleano', () {
    final date = DateTime(2026, 1, 1);
    final cardPayment = remotePayload(
      CardPayment(id: 'x', cardId: 'c', amount: 1, date: date, isAdjustment: true).toJson(),
    );
    expect(cardPayment.containsKey('payment_method_id'), isTrue);
    expect(cardPayment['is_adjustment'], isTrue);
    final debtPayment = remotePayload(
      DebtPayment(id: 'x', debtId: 'd', amount: 1, date: date, paymentMethodId: 'pm').toJson(),
    );
    expect(debtPayment['payment_method_id'], 'pm');
  });
}
