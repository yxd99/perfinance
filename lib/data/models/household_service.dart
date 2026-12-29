/// Tipos que la app conoce. El servidor no los restringe: uno desconocido se
/// muestra como [householdOtherKind], sin cambiar lo guardado.
const householdOtherKind = 'otro';

const serviceFrequencies = ['mensual', 'bimestral', 'trimestral', 'semestral', 'anual'];

const Object _keep = Object();

/// Servicio del hogar: qué se paga, cada cuánto y su próxima fecha límite. Los
/// pagos no viven aquí: son egresos con `service_id`.
class HouseholdService {
  final String id;
  final String userId;
  final String name;
  final String kind;
  final String frequency;
  final DateTime? nextDueDate; // null: por completar, o vinculado sin cobro fallido
  final int? dueDay; // 1..31, fuente de verdad del día: evita que 31 se vuelva 28
  final double? estimatedAmount;
  final String? paymentType; // 'credit_card' | 'payment_method', junto con paymentRef
  final String? paymentRef;
  final bool remindersEnabled;
  final bool validationEnabled;
  final String status; // 'active' | 'paused'
  final String? automaticPaymentId;
  final String? deletedAt;

  /// Solo local: la persona lo restauró y la nube aún no lo aceptó.
  final bool restorePending;
  final String syncStatus;
  final String? updatedAt;
  final String? createdAt;

  const HouseholdService({
    required this.id,
    required this.userId,
    required this.name,
    required this.kind,
    this.frequency = 'mensual',
    this.nextDueDate,
    this.dueDay,
    this.estimatedAmount,
    this.paymentType,
    this.paymentRef,
    this.remindersEnabled = true,
    this.validationEnabled = true,
    this.status = 'active',
    this.automaticPaymentId,
    this.deletedAt,
    this.restorePending = false,
    this.syncStatus = 'synced',
    this.updatedAt,
    this.createdAt,
  });

  bool get isPaused => status == 'paused';

  HouseholdService copyWith({
    String? name,
    String? kind,
    String? frequency,
    Object? nextDueDate = _keep,
    Object? dueDay = _keep,
    Object? estimatedAmount = _keep,
    Object? paymentType = _keep,
    Object? paymentRef = _keep,
    bool? remindersEnabled,
    bool? validationEnabled,
    String? status,
    Object? automaticPaymentId = _keep,
  }) {
    return HouseholdService(
      id: id,
      userId: userId,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      frequency: frequency ?? this.frequency,
      nextDueDate: identical(nextDueDate, _keep) ? this.nextDueDate : nextDueDate as DateTime?,
      dueDay: identical(dueDay, _keep) ? this.dueDay : dueDay as int?,
      estimatedAmount:
          identical(estimatedAmount, _keep)
              ? this.estimatedAmount
              : (estimatedAmount as num?)?.toDouble(),
      paymentType: identical(paymentType, _keep) ? this.paymentType : paymentType as String?,
      paymentRef: identical(paymentRef, _keep) ? this.paymentRef : paymentRef as String?,
      remindersEnabled: remindersEnabled ?? this.remindersEnabled,
      validationEnabled: validationEnabled ?? this.validationEnabled,
      status: status ?? this.status,
      automaticPaymentId: identical(automaticPaymentId, _keep)
          ? this.automaticPaymentId
          : automaticPaymentId as String?,
      deletedAt: deletedAt,
      restorePending: restorePending,
      syncStatus: syncStatus,
      updatedAt: updatedAt,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'user_id': userId,
        'name': name,
        'kind': kind,
        'frequency': frequency,
        'next_due_date': nextDueDate?.toIso8601String().substring(0, 10),
        'due_day': dueDay,
        'estimated_amount': estimatedAmount,
        'payment_type': paymentType,
        'payment_ref': paymentRef,
        'reminders_enabled': remindersEnabled,
        'validation_enabled': validationEnabled,
        'status': status,
        'automatic_payment_id': automaticPaymentId,
        'deleted_at': deletedAt,
        'sync_status': syncStatus,
        'updated_at': updatedAt,
        'created_at': createdAt,
      };

  factory HouseholdService.fromJson(Map<String, dynamic> json) {
    final due = json['next_due_date']?.toString();
    final frequency = json['frequency'] as String?;
    return HouseholdService(
      id: json['id'] as String,
      userId: json['user_id'] as String,
      name: json['name'] as String,
      kind: json['kind'] as String,
      frequency: serviceFrequencies.contains(frequency) ? frequency! : 'mensual',
      nextDueDate: due == null ? null : DateTime.parse(due.substring(0, 10)),
      dueDay: (json['due_day'] as num?)?.toInt(),
      estimatedAmount: (json['estimated_amount'] as num?)?.toDouble(),
      paymentType: json['payment_type'] as String?,
      paymentRef: json['payment_ref'] as String?,
      remindersEnabled: _flag(json['reminders_enabled']),
      validationEnabled: _flag(json['validation_enabled']),
      status: json['status'] as String? ?? 'active',
      automaticPaymentId: json['automatic_payment_id'] as String?,
      deletedAt: json['deleted_at']?.toString(),
      restorePending: json['restore_pending'] == 1,
      syncStatus: json['sync_status'] as String? ?? 'synced',
      updatedAt: json['updated_at']?.toString(),
      createdAt: json['created_at']?.toString(),
    );
  }

  /// La nube manda booleanos y SQLite guarda 0 o 1; sin valor es sí.
  static bool _flag(Object? value) => value is bool ? value : value != 0;
}
