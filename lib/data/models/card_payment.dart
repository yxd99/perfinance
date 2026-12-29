class CardPayment {
  final String id;
  final String cardId;
  final double amount;
  final DateTime date;
  /// Cuenta de origen; null = "Sin cuenta".
  final String? paymentMethodId;

  /// Ajuste de saldo: cambia la deuda de la tarjeta, pero no es plata pagada.
  final bool isAdjustment;
  final String syncStatus;
  final String? updatedAt;
  final String? createdAt;

  CardPayment({
    required this.id,
    required this.cardId,
    required this.amount,
    required this.date,
    this.paymentMethodId,
    this.isAdjustment = false,
    this.syncStatus = 'synced',
    this.updatedAt,
    this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'card_id': cardId,
        'amount': amount,
        'date': date.toIso8601String(),
        'payment_method_id': paymentMethodId,
        'is_adjustment': isAdjustment,
        'sync_status': syncStatus,
        'updated_at': updatedAt,
        'created_at': createdAt,
      };

  factory CardPayment.fromJson(Map<String, dynamic> json) {
    return CardPayment(
      id: json['id'] as String,
      cardId: json['card_id'] as String,
      amount: (json['amount'] as num).toDouble(),
      date: DateTime.parse(json['date'] as String),
      paymentMethodId: json['payment_method_id'] as String?,
      isAdjustment: json['is_adjustment'] == true || json['is_adjustment'] == 1,
      syncStatus: json['sync_status'] as String? ?? 'synced',
      updatedAt: json['updated_at'] as String?,
      createdAt: json['created_at'] as String?,
    );
  }
}
