import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/providers/hide_values_provider.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/features/credit_cards/credit_card_form_screen.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/expenses/widgets/account_picker.dart';
import 'package:perfinance/features/household_services/service_kind.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/features/savings/payment_method_form_screen.dart';
import 'package:perfinance/features/savings/savings_provider.dart';

/// Con texto muy grande las filas apilan lo que normalmente va al lado.
bool isLargeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) > 13;

/// Montos de este módulo: respetan «Ocultar valores».
String Function(num) watchMoney(WidgetRef ref) {
  final hide = ref.watch(hideValuesProvider).valueOrNull ?? false;
  return (value) => '\$${formatCurrencyDisplay(value, hide)}';
}

/// Igual que [watchMoney], para avisos que se arman fuera de `build`.
String Function(num) watchMoneyOf(ProviderContainer container) {
  final hide = container.read(hideValuesProvider).valueOrNull ?? false;
  return (value) => '\$${formatCurrencyDisplay(value, hide)}';
}

String _inDays(int days) => switch (days) {
      0 => 'hoy',
      1 => 'mañana',
      _ => 'en $days días',
    };

/// «Vence mañana», «Venció hace 2 días», «Se cobra en 8 días».
String dueLabel(ServiceStatus status) {
  final days = daysBetween(status.today, status.dueDate!);
  if (days < 0) return days == -1 ? 'Venció ayer' : 'Venció hace ${-days} días';
  return '${status.chargesAlone ? 'Se cobra' : 'Vence'} ${_inDays(days)}';
}

/// «hoy», «ayer» o «el 8 de enero».
String pastDayLabel(DateTime date, DateTime today) => switch (daysBetween(date, today)) {
      0 => 'hoy',
      1 => 'ayer',
      _ => 'el ${formatDayOfMonth(date)}',
    };

/// Ícono del tipo de servicio sobre su fondo tintado.
class ServiceIcon extends StatelessWidget {
  const ServiceIcon({super.key, required this.kind, this.danger = false, this.size = 36});

  final String kind;
  final bool danger;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: danger ? c.dangerSoft : c.accentSoft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(serviceKindOf(kind).icon, size: size * 0.55, color: danger ? c.danger : c.accent),
      ),
    );
  }
}

Future<bool> _confirm(BuildContext context, {required String title, required String message}) async {
  final c = context.colors;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 44),
            backgroundColor: c.danger,
            foregroundColor: c.onDanger,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

Future<bool> confirmDeleteService(BuildContext context, String name) => _confirm(
      context,
      title: '¿Eliminar $name?',
      message: 'Se quita de tus servicios y deja de avisarte. '
          'Los pagos que ya registraste se quedan en Egresos.',
    );

Future<bool> confirmDeletePayment(BuildContext context) => _confirm(
      context,
      title: '¿Eliminar este pago?',
      message: 'También se quita de Egresos.',
    );

/// Rueda de fechas. Tocar fuera confirma, como en el formulario de egresos.
Future<DateTime> pickServiceDate(
  BuildContext context, {
  required DateTime initial,
  required DateTime min,
  required DateTime max,
}) async {
  var picked = initial.isBefore(min) ? min : (initial.isAfter(max) ? max : initial);
  final first = picked;
  await showCupertinoModalPopup<void>(
    context: context,
    builder: (ctx) {
      final c = ctx.colors;
      return Container(
        color: c.surface,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: CupertinoButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text('Listo', style: TextStyle(color: c.accent, fontWeight: FontWeight.w600)),
                ),
              ),
              SizedBox(
                height: 216,
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.date,
                  initialDateTime: first,
                  minimumDate: min,
                  maximumDate: max,
                  onDateTimeChanged: (d) => picked = d,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
  return dayOf(picked);
}

/// Tarjetas activas y cuentas de ahorro que se pueden elegir.
List<AccountChoice> watchAccountChoices(WidgetRef ref) => [
      for (final c in ref.watch(creditCardsListProvider).valueOrNull ?? const [])
        if (c.isActive) AccountChoice(c.id, c.alias, isCard: true),
      for (final m in ref.watch(paymentMethodsListProvider).valueOrNull ?? const [])
        AccountChoice(m.id, m.name, isCard: false),
    ];

/// Abre la hoja de cuentas y, si piden una nueva, su formulario. Devuelve una
/// [AccountChoice], [NoAccountChoice] o null si no eligieron.
Future<Object?> pickServiceAccount(
  BuildContext context,
  WidgetRef ref, {
  required List<AccountChoice> options,
  AccountChoice? selected,
  bool showNoAccount = false,
}) async {
  FocusScope.of(context).unfocus();
  final result = await showAccountPicker(
    context,
    options: options,
    selected: selected,
    showNoAccount: showNoAccount,
  );
  if (result is! AccountPickerAdd || !context.mounted) return result;
  final isCard = result == AccountPickerAdd.card;
  final id = await Navigator.of(context).push<String>(
    MaterialPageRoute(
      builder: (_) => isCard ? const CreditCardFormScreen() : const PaymentMethodFormScreen(),
    ),
  );
  if (id == null || !context.mounted) return null;
  ref.invalidate(isCard ? creditCardsListProvider : paymentMethodsListProvider);
  return AccountChoice(id, '', isCard: isCard);
}
