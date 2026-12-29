import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/household_service.dart';

HouseholdService service({
  String id = 's1',
  String name = 'Energía',
  String kind = 'energia',
  String frequency = 'mensual',
  DateTime? due,
  int? dueDay,
  double? estimate,
  String status = 'active',
  String? autoId,
  bool reminders = true,
  bool validation = true,
}) =>
    HouseholdService(
      id: id,
      userId: 'u1',
      name: name,
      kind: kind,
      frequency: frequency,
      nextDueDate: due,
      dueDay: dueDay ?? due?.day,
      estimatedAmount: estimate,
      status: status,
      automaticPaymentId: autoId,
      remindersEnabled: reminders,
      validationEnabled: validation,
    );

Expense payment(
  DateTime due,
  double amount, {
  String? id,
  String serviceId = 's1',
  DateTime? date,
  bool confirmed = true,
}) =>
    Expense(
      id: id ?? '$serviceId-$due-$amount',
      userId: 'u1',
      amount: amount,
      date: date ?? due,
      paymentType: 'payment_method',
      paymentRef: 'debito',
      serviceId: serviceId,
      serviceDueDate: due,
      serviceValidatedAt: confirmed ? '2027-01-01T00:00:00Z' : null,
    );

AutomaticPayment auto({
  String id = 'a1',
  required DateTime nextRun,
  double amount = 89900,
  String status = 'active',
  String frequency = 'mensual',
}) =>
    AutomaticPayment(
      id: id,
      userId: 'u1',
      paymentType: 'credit_card',
      paymentRef: 'visa',
      amount: amount,
      description: 'Internet',
      nextRunDate: nextRun,
      paymentDayOfMonth: nextRun.day,
      frequency: frequency,
      status: status,
    );
