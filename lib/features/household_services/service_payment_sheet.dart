import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/data/repositories/service_payment_repository.dart';
import 'package:perfinance/features/expenses/widgets/account_picker.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/household_services/service_detail_screen.dart';
import 'package:perfinance/features/household_services/service_status.dart';
import 'package:perfinance/features/household_services/widgets/service_ui.dart';
import 'package:perfinance/features/payments/last_payment_account.dart';

/// Hoja de pago de la factura. El aviso final sale desde quien la abrió, porque
/// al pagar la fila cambia de sección y su contexto desaparece.
Future<void> showServicePaymentSheet(BuildContext context, ServiceStatus status) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final registered = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _PaymentSheet(status: status),
  );
  if (registered == null) return;
  messenger.showSnackBar(
    registered
        ? SnackBar(
            persist: false,
            content: const Text('Pago registrado. También quedó en Egresos.'),
            action: SnackBarAction(
              label: 'Ver',
              onPressed: () => navigator.push(
                MaterialPageRoute<void>(
                  builder: (_) => ServiceDetailScreen(serviceId: status.service.id),
                ),
              ),
            ),
          )
        : const SnackBar(content: Text('Este pago ya estaba registrado.')),
  );
}

class _PaymentSheet extends ConsumerStatefulWidget {
  const _PaymentSheet({required this.status});

  final ServiceStatus status;

  @override
  ConsumerState<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends ConsumerState<_PaymentSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  late DateTime _date = widget.status.today;
  late final DateTime _suggestedNext = nextUnpaidDueDate(
    widget.status.service,
    widget.status.dueDate!,
    widget.status.payments,
  );
  late DateTime _next = _suggestedNext;
  AccountChoice? _picked;
  String? _lastMethodId;
  bool _accountMissing = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Llega escrito el valor que se puso en el servicio; el último pago es solo guía.
    final value = widget.status.autoPayment?.amount ?? widget.status.service.estimatedAmount;
    if (value != null && value > 0) _amount.text = formatCurrency(value);
    _loadLastMethod();
  }

  Future<void> _loadLastMethod() async {
    final id = await LastPaymentAccountStore().read();
    if (mounted) setState(() => _lastMethodId = id);
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  /// La elegida aquí, la del servicio o la del último pago, en ese orden.
  AccountChoice? _account(List<AccountChoice> options) {
    AccountChoice? find(String? id, {bool? isCard}) {
      for (final o in options) {
        if (o.id == id && (isCard == null || o.isCard == isCard)) return o;
      }
      return null;
    }

    final service = widget.status.service;
    return find(_picked?.id, isCard: _picked?.isCard) ??
        find(service.paymentRef, isCard: service.paymentType == 'credit_card') ??
        find(_lastMethodId, isCard: false);
  }

  Future<void> _save(AccountChoice? account) async {
    if (_saving) return;
    final valid = _formKey.currentState!.validate();
    setState(() => _accountMissing = account == null);
    if (!valid || account == null) return;
    _saving = true;
    setState(() => _error = null);
    final container = ProviderScope.containerOf(context);
    final navigator = Navigator.of(context);
    try {
      final registered = await ref.read(servicePaymentRepositoryProvider).registerPayment(
            service: widget.status.service,
            dueDate: widget.status.dueDate!,
            amount: parseCurrency(_amount.text)!,
            date: _date,
            paymentType: account.isCard ? 'credit_card' : 'payment_method',
            paymentRef: account.id,
            nextDueDate: _next == _suggestedNext ? null : _next,
          );
      afterServiceWrite(container);
      if (!account.isCard) await _rememberAccount(account.id);
      // _saving sigue en true: la hoja ya se está cerrando.
      if (mounted) navigator.pop(registered);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.registerPayment');
      _saving = false;
      if (mounted) setState(() => _error = 'No se pudo registrar el pago. Intenta de nuevo.');
    }
  }

  /// El pago ya quedó registrado: si esto falla, solo se pierde la sugerencia.
  Future<void> _rememberAccount(String id) async {
    try {
      await LastPaymentAccountStore().write(id);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.rememberAccount');
    }
  }

  /// PopScope no frena un pop explícito, y el toque puede llegar antes de
  /// redibujar: cerrar aquí haría que _save cerrara también la pantalla de atrás.
  void _cancel() {
    if (!_saving) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final money = watchMoney(ref);
    final status = widget.status;
    final options = watchAccountChoices(ref);
    final account = _account(options);
    final estimate = status.expectedAmount;
    final lastPaid = status.confirmed.isEmpty ? null : status.confirmed.first.amount;
    final muted = t.bodySmall?.copyWith(color: c.textMuted);

    return PopScope(
      canPop: !_saving,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text('Pagar ${status.service.name}', style: t.titleLarge),
                        ),
                      ),
                      TextButton(
                        onPressed: _saving ? null : _cancel,
                        child: const Text('Cancelar'),
                      ),
                    ],
                  ),
                  Text(
                    '${dueLabel(status)}.'
                    '${lastPaid == null ? '' : ' La última vez pagaste ${money(lastPaid)}.'}',
                    style: muted,
                  ),
                  const SizedBox(height: 16),
                  CurrencyTextField(
                    controller: _amount,
                    decoration: InputDecoration(
                      labelText: 'Valor de la factura',
                      hintText: estimate == null ? null : money(estimate),
                      prefixText: '\$ ',
                    ),
                    validator: (v) => (parseCurrency(v ?? '') ?? 0) > 0
                        ? null
                        : 'Escribe el valor de la factura.',
                  ),
                  _DateRow(
                    label: 'Fecha del pago',
                    value: isSameDay(_date, status.today) ? 'Hoy' : formatDayOfMonth(_date),
                    onTap: () async {
                      final picked = await pickServiceDate(
                        context,
                        initial: _date,
                        min: DateTime(status.today.year - 1),
                        max: status.today,
                      );
                      if (mounted) setState(() => _date = picked);
                    },
                  ),
                  const SizedBox(height: 8),
                  Text('¿Con qué pagaste?', style: muted),
                  const SizedBox(height: 6),
                  AccountField(
                    selected: account,
                    errorText: _accountMissing ? 'Elige con qué pagaste.' : null,
                    onTap: () async {
                      final result = await pickServiceAccount(context, ref,
                          options: options, selected: account);
                      if (!mounted || result is! AccountChoice) return;
                      setState(() {
                        _picked = result;
                        _accountMissing = false;
                      });
                    },
                  ),
                  if (_accountMissing)
                    Text('Elige con qué pagaste.', style: t.bodySmall?.copyWith(color: c.danger)),
                  // Un vinculado sigue las fechas de su auto-pago.
                  if (!status.isLinked)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Text('Próximo pago: ${formatDayOfMonth(_next)}', style: t.bodyMedium),
                        TextButton(
                          onPressed: () async {
                            final due = status.dueDate!;
                            // Posterior a hoy, aunque se pague un vencido.
                            final base = due.isAfter(status.today) ? due : status.today;
                            final picked = await pickServiceDate(
                              context,
                              initial: _next,
                              min: DateTime(base.year, base.month, base.day + 1),
                              max: DateTime(base.year + 2, base.month, base.day),
                            );
                            if (mounted) setState(() => _next = picked);
                          },
                          child: const Text('Cambiar'),
                        ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  Text('Queda también en Egresos y suma una sola vez.', style: muted),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(_error!, style: t.bodyMedium?.copyWith(color: c.danger)),
                      ),
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => _save(account),
                    child: const Text('Registrar pago'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DateRow extends StatelessWidget {
  const _DateRow({required this.label, required this.value, required this.onTap});

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Text(label, style: t.bodyMedium),
            Text(value, style: t.bodyMedium?.copyWith(color: context.colors.accent)),
          ],
        ),
      ),
    );
  }
}
