import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/providers/hide_values_provider.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/utils/date_utils.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/models/payment_method.dart';
import 'package:perfinance/data/repositories/card_payment_repository.dart';
import 'package:perfinance/data/repositories/credit_card_repository.dart';
import 'package:perfinance/data/repositories/debt_payment_repository.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/data/repositories/min_payment_config_repository.dart';
import 'package:perfinance/features/accounts/account_hue_provider.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/expenses/movement.dart';
import 'package:perfinance/features/expenses/widgets/account_note_chip.dart';
import 'package:perfinance/features/expenses/widgets/account_picker.dart';
import 'package:perfinance/features/payments/last_payment_account.dart';
import 'package:perfinance/features/payments/payment_changes.dart';
import 'package:perfinance/features/payments/payment_history_row.dart';
import 'package:perfinance/features/savings/payment_method_form_screen.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:perfinance/services/card_debt_reconciliation_service.dart';
import 'package:uuid/uuid.dart';

const paymentAmountKey = ValueKey('payment-amount');
const paymentAccountFieldKey = ValueKey('payment-account-field');
const paymentDateKey = ValueKey('payment-date');

/// Hoja para registrar un pago a la tarjeta o deuda [parentId].
Future<void> showNewPaymentSheet(
  BuildContext context, {
  required MovementKind kind,
  required String parentId,
  double? initialAmount,
  String? title,
}) {
  assert(kind != MovementKind.expense);
  return _openSheet(
    context,
    _PaymentSheet(mode: _Mode.create, kind: kind, parentId: parentId, initialAmount: initialAmount, title: title),
  );
}

/// Hoja para editar o eliminar un pago. Sirve desde cualquier pantalla, también
/// si la tarjeta o la deuda ya se eliminaron.
Future<void> showEditPaymentSheet(
  BuildContext context, {
  required MovementKind kind,
  required String parentId,
  required String paymentId,
}) {
  assert(kind != MovementKind.expense);
  return _openSheet(
    context,
    _PaymentSheet(mode: _Mode.edit, kind: kind, parentId: parentId, paymentId: paymentId),
  );
}

/// El «Pagar» de una deuda: registra lo que falta y la marca como pagada, las
/// dos cosas o ninguna. Sin saldo pendiente solo pide confirmar.
Future<void> payOffDebt(BuildContext context, {required String debtId, required String debtName}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final debt = await container.read(debtRepositoryProvider).getById(debtId);
    final paid = await container.read(debtPaymentRepositoryProvider).getTotalPaidByDebtId(debtId);
    if (!context.mounted) return;
    if (debt != null && ((debt.totalAmount - paid) * 100).round() > 0) {
      await _openSheet(context, _PaymentSheet(mode: _Mode.remaining, kind: MovementKind.debtPayment, parentId: debtId));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Marcar como pagada'),
        content: Text('¿Marcar «$debtName» como pagada?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Pagar')),
        ],
      ),
    );
    if (ok != true) return;
    await container.read(debtRepositoryProvider).payRemaining(debtId, paymentId: const Uuid().v4());
    refreshAfterPaymentChange(container, kind: MovementKind.debtPayment, parentId: debtId);
  } catch (e, st) {
    ErrorReporter.capture(e, st, operation: 'debts.pay_off', details: {'debt_id': debtId});
    messenger?.showSnackBar(const SnackBar(content: Text('No pudimos marcar la deuda como pagada. Prueba de nuevo.')));
  }
}

Future<void> _openSheet(BuildContext context, Widget sheet) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  // Sin arrastre: no se salta el bloqueo mientras guarda ni borra lo escrito
  // por un gesto accidental.
  final message = await showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    showDragHandle: false,
    builder: (_) => sheet,
  );
  if (message != null) messenger?.showSnackBar(SnackBar(content: Text(message)));
}

enum _Mode { create, edit, remaining }

/// Lo que la hoja lee antes de mostrarse.
class _SheetData {
  const _SheetData({required this.parentName, this.owed = 0, this.payment});

  final String parentName;

  /// Deuda de la tarjeta o saldo de la deuda antes de este pago.
  final double owed;

  /// Pago que se edita.
  final _ExistingPayment? payment;
}

class _ExistingPayment {
  const _ExistingPayment({required this.amount, required this.date, this.accountId, this.isAdjustment = false});

  final double amount;
  final DateTime date;
  final String? accountId;
  final bool isAdjustment;
}

class _PaymentSheet extends ConsumerStatefulWidget {
  const _PaymentSheet({
    required this.mode,
    required this.kind,
    required this.parentId,
    this.paymentId,
    this.initialAmount,
    this.title,
  });

  final _Mode mode;
  final MovementKind kind;
  final String parentId;
  final String? paymentId;
  final double? initialAmount;
  final String? title;

  @override
  ConsumerState<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends ConsumerState<_PaymentSheet> {
  final _amount = TextEditingController();

  /// Monto exacto con el que se abrió la hoja. El campo solo muestra pesos
  /// enteros: mientras no se cambie el texto, se guarda este valor.
  double? _exactAmount;

  /// El mismo id en cada reintento, para no registrar el pago dos veces.
  late final String _paymentId = widget.paymentId ?? const Uuid().v4();

  _SheetData? _data;
  bool _loadFailed = false;
  DateTime _date = DateTime.now();
  String? _accountId;
  bool _saving = false;
  String? _error;

  /// El último error fue al guardar: el botón principal ofrece reintentar.
  bool _saveFailed = false;

  bool get _isCard => widget.kind == MovementKind.cardPayment;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _fillAmount(double amount) {
    _exactAmount = amount;
    _amount.text = formatCurrency(amount);
  }

  double? _enteredAmount() {
    final exact = _exactAmount;
    if (exact != null && _amount.text == formatCurrency(exact)) return exact;
    return parseCurrency(_amount.text);
  }

  Future<void> _load() async {
    try {
      final data = await _readData();
      final methods = await ref.read(paymentMethodsListProvider.future);
      final last = widget.mode == _Mode.edit ? null : await LastPaymentAccountStore().read();
      if (!mounted) return;
      if (data == null) {
        setState(() => _loadFailed = true);
        return;
      }
      setState(() {
        _data = data;
        final payment = data.payment;
        if (payment != null) {
          _fillAmount(payment.amount);
          _date = payment.date.toLocal();
          _accountId = payment.accountId;
        } else {
          final initial = widget.initialAmount;
          if (initial != null && initial > 0) _fillAmount(initial);
          _accountId = methods.any((m) => m.id == last) ? last : null;
        }
      });
    } catch (e, st) {
      ErrorReporter.capture(
        e,
        st,
        operation: '${paymentArea(widget.kind)}.load_payment',
        details: {'parent_id': widget.parentId},
      );
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  /// null si el pago que se iba a editar ya no está.
  Future<_SheetData?> _readData() async {
    final user = await ref.read(authStateProvider.future);
    if (user == null) return null;
    return _isCard ? _readCardData(user.id) : _readDebtData(user.id);
  }

  Future<_SheetData?> _readCardData(String userId) async {
    final names = await ref.read(creditCardRepositoryProvider).getNames(userId);
    final name = names[widget.parentId] ?? 'Tarjeta eliminada';
    final payments = await ref.read(cardPaymentRepositoryProvider).getByCardId(widget.parentId);
    if (widget.mode == _Mode.edit) {
      for (final p in payments) {
        if (p.id == widget.paymentId) {
          return _SheetData(
            parentName: name,
            payment: _ExistingPayment(
              amount: p.amount,
              date: p.date,
              accountId: p.paymentMethodId,
              isAdjustment: p.isAdjustment,
            ),
          );
        }
      }
      return null;
    }
    final expenses = await ref.read(expenseRepositoryProvider).getAll(userId);
    return _SheetData(
      parentName: name,
      owed: CardDebtReconciliationService.currentDebtForCard(
        cardId: widget.parentId,
        expenses: expenses,
        payments: payments,
      ),
    );
  }

  Future<_SheetData?> _readDebtData(String userId) async {
    final debts = ref.read(debtRepositoryProvider);
    final names = await debts.getNames(userId);
    final name = names[widget.parentId] ?? 'Deuda eliminada';
    final paymentRepo = ref.read(debtPaymentRepositoryProvider);
    if (widget.mode == _Mode.edit) {
      for (final p in await paymentRepo.getByDebtId(widget.parentId)) {
        if (p.id == widget.paymentId) {
          return _SheetData(
            parentName: name,
            payment: _ExistingPayment(amount: p.amount, date: p.date, accountId: p.paymentMethodId),
          );
        }
      }
      return null;
    }
    final debt = await debts.getById(widget.parentId);
    if (debt == null) return null;
    final paid = await paymentRepo.getTotalPaidByDebtId(widget.parentId);
    return _SheetData(parentName: name, owed: math.max(0, debt.totalAmount - paid));
  }

  Future<void> _save() async {
    final data = _data;
    if (_saving || data == null) return;
    final remaining = widget.mode == _Mode.remaining;
    final amount = remaining ? data.owed : _enteredAmount();
    if (amount == null || amount <= 0) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final container = ProviderScope.containerOf(context, listen: false);
    final hideValues = ref.read(hideValuesProvider).value ?? false;
    final accountId = _accountId;
    String? message;
    try {
      switch (widget.mode) {
        case _Mode.create:
          await _insert(amount, accountId);
          message = _isCard
              ? 'Pago registrado. ${data.parentName} quedó en '
                    '\$${formatCurrencyDisplay(math.max(0, data.owed - amount), hideValues)}.'
              : 'Pago de \$${formatCurrencyDisplay(amount, hideValues)} registrado.';
        case _Mode.edit:
          await _update(amount, accountId, data.payment!);
          message = await _minPaymentWarning(data.payment!.date);
        case _Mode.remaining:
          final paid = await ref
              .read(debtRepositoryProvider)
              .payRemaining(widget.parentId, paymentId: _paymentId, paymentMethodId: accountId);
          if (paid != null) message = 'Pago de \$${formatCurrencyDisplay(paid.amount, hideValues)} registrado.';
      }
    } catch (e, st) {
      ErrorReporter.capture(
        e,
        st,
        operation: '${paymentArea(widget.kind)}.${switch (widget.mode) {
          _Mode.create => 'register_payment',
          _Mode.edit => 'edit_payment',
          _Mode.remaining => 'pay_off',
        }}',
        details: {'parent_id': widget.parentId, 'payment_id': _paymentId},
      );
      if (mounted) {
        setState(() {
          _saving = false;
          _saveFailed = true;
          _error = 'No pudimos guardar el pago. Tus datos siguen aquí.';
        });
      }
      return;
    }
    refreshAfterPaymentChange(container, kind: widget.kind, parentId: widget.parentId);
    if (widget.mode != _Mode.edit && accountId != null) await _rememberAccount(accountId);
    if (mounted) Navigator.pop(context, message);
  }

  Future<void> _insert(double amount, String? accountId) {
    return _isCard
        ? ref.read(cardPaymentRepositoryProvider).insert(
              CardPayment(
                id: _paymentId,
                cardId: widget.parentId,
                amount: amount,
                date: _date,
                paymentMethodId: accountId,
              ),
            )
        : ref.read(debtPaymentRepositoryProvider).insert(
              DebtPayment(
                id: _paymentId,
                debtId: widget.parentId,
                amount: amount,
                date: _date,
                paymentMethodId: accountId,
              ),
            );
  }

  /// `update` escribe todos los campos: la cuenta y la marca de ajuste se llevan.
  Future<void> _update(double amount, String? accountId, _ExistingPayment before) {
    return _isCard
        ? ref.read(cardPaymentRepositoryProvider).update(
              CardPayment(
                id: _paymentId,
                cardId: widget.parentId,
                amount: amount,
                date: _date,
                paymentMethodId: accountId,
                isAdjustment: before.isAdjustment,
              ),
            )
        : ref.read(debtPaymentRepositoryProvider).update(
              DebtPayment(
                id: _paymentId,
                debtId: widget.parentId,
                amount: amount,
                date: _date,
                paymentMethodId: accountId,
              ),
            );
  }

  /// Aviso si el pago cruzó el día de referencia del pago mínimo.
  Future<String?> _minPaymentWarning(DateTime before) async {
    if (!_isCard) return null;
    try {
      final now = DateTime.now();
      final config = await ref
          .read(minPaymentConfigRepositoryProvider)
          .getForCardAndMonth(widget.parentId, now.year, now.month);
      if (config == null) return null;
      final cutoff = DateTime(now.year, now.month, clampEffectiveDay(config.effectiveDay, now.year, now.month));
      if (before.toLocal().isBefore(cutoff) == _date.isBefore(cutoff)) return null;
      return 'Cambiaste la fecha de este pago — esto afecta el progreso del pago mínimo.';
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'credit_cards.min_payment_warning');
      return null;
    }
  }

  /// El pago ya quedó guardado: si esto falla solo se reporta.
  Future<void> _rememberAccount(String accountId) async {
    try {
      await LastPaymentAccountStore().write(accountId);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'payments.remember_account');
    }
  }

  Future<void> _delete() async {
    final payment = _data?.payment;
    if (_saving || payment == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final deleted = await confirmAndDeletePayment(
      context,
      kind: widget.kind,
      parentId: widget.parentId,
      paymentId: _paymentId,
      amount: payment.amount,
      date: payment.date.toLocal(),
    );
    if (!mounted) return;
    if (deleted == true) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _saving = false;
      _saveFailed = false;
      if (deleted == false) _error = 'No pudimos eliminar el pago. Prueba de nuevo.';
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = DateTime(2020);
    var initial = _date.isAfter(now) ? now : _date;
    if (initial.isBefore(first)) initial = first;
    final picked = await showDatePicker(context: context, initialDate: initial, firstDate: first, lastDate: now);
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _chooseAccount(List<PaymentMethod> methods) async {
    if (methods.isEmpty) return _addAccount();
    final options = [for (final m in methods) AccountChoice(m.id, m.name, isCard: false)];
    final result = await showAccountPicker(
      context,
      options: options,
      selected: options.where((o) => o.id == _accountId).firstOrNull,
      title: '¿De dónde salió?',
      footnote: 'Una tarjeta de crédito no puede pagar otra tarjeta ni una deuda, por eso no aparecen aquí.',
      showCards: false,
      showNoAccount: true,
    );
    if (!mounted) return;
    if (result is AccountChoice) setState(() => _accountId = result.id);
    if (result is NoAccountChoice) setState(() => _accountId = null);
    if (result == AccountPickerAdd.savings) await _addAccount();
  }

  Future<void> _addAccount() async {
    final id = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(builder: (_) => const PaymentMethodFormScreen()),
    );
    if (!mounted) return;
    ref.invalidate(paymentMethodsListProvider);
    if (id is String) setState(() => _accountId = id);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final data = _data;
    return PopScope(
      canPop: !_saving,
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: data == null ? _buildPending(context) : _buildForm(context, data),
          ),
        ),
      ),
    );
  }

  Widget _buildPending(BuildContext context) {
    if (!_loadFailed) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator.adaptive()),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('No pudimos cargar el pago. Puede que se haya eliminado.', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () {
            setState(() => _loadFailed = false);
            _load();
          },
          child: const Text('Intentar de nuevo'),
        ),
        const SizedBox(height: 8),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      ],
    );
  }

  Widget _buildForm(BuildContext context, _SheetData data) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final hideValues = ref.watch(hideValuesProvider).value ?? false;
    final methods = ref.watch(paymentMethodsListProvider).valueOrNull ?? const <PaymentMethod>[];
    String money(double v) => '\$${formatCurrencyDisplay(v, hideValues)}';
    final remaining = widget.mode == _Mode.remaining;
    final amount = _enteredAmount() ?? 0;
    final canSave = !_saving && (remaining || amount > 0);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (remaining) ...[
          const SizedBox(height: 8),
          Semantics(
            header: true,
            child: Text('¿Pagar lo que falta?', style: t.titleLarge, textAlign: TextAlign.center),
          ),
          const SizedBox(height: 4),
          Text(data.parentName, style: t.bodyMedium?.copyWith(color: c.textMuted), textAlign: TextAlign.center),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              money(data.owed),
              style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, fontFeatures: kTabularFigures),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Se registra este pago con fecha de hoy y la deuda queda marcada como pagada.',
            style: t.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ] else ...[
          Row(
            children: [
              Expanded(
                child: Semantics(header: true, child: Text(_title(data), style: t.titleLarge)),
              ),
              TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context),
                style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                child: const Text('Cancelar'),
              ),
            ],
          ),
          Text(_subtitle(data, amount, money), style: t.bodyMedium?.copyWith(color: c.textMuted)),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text('Monto', style: t.labelLarge?.copyWith(color: c.textMuted)),
              _buildDateChip(context),
            ],
          ),
          Semantics(
            label: 'Monto',
            child: TextField(
              key: paymentAmountKey,
              controller: _amount,
              readOnly: _saving,
              autofocus: widget.mode == _Mode.create && widget.initialAmount == null,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, CurrencyInputFormatter()],
              style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, fontFeatures: kTabularFigures),
              decoration: InputDecoration(
                prefixText: '\$ ',
                prefixStyle: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, color: c.textMuted),
                hintText: '0',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text('¿De dónde salió?', style: t.labelLarge?.copyWith(color: c.textMuted)),
        const SizedBox(height: 8),
        _buildAccountField(context, methods),
        const SizedBox(height: 12),
        _buildNote(context, data, noAccounts: methods.isEmpty),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(12)),
              child: Text(_error!, style: t.bodySmall?.copyWith(color: c.ink)),
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: canSave ? _save : null,
          child: Text(
            _saveFailed
                ? 'Intentar de nuevo'
                : switch (widget.mode) {
                    _Mode.create => 'Registrar pago',
                    _Mode.edit => 'Guardar cambios',
                    _Mode.remaining => 'Pagar ${money(data.owed)}',
                  },
          ),
        ),
        if (remaining) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            style: OutlinedButton.styleFrom(minimumSize: const Size(44, 48)),
            child: const Text('Cancelar'),
          ),
        ],
        if (widget.mode == _Mode.edit) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: _saving ? null : _delete,
            style: TextButton.styleFrom(foregroundColor: c.danger, minimumSize: const Size(44, 48)),
            child: const Text('Eliminar pago'),
          ),
        ],
      ],
    );
  }

  String _title(_SheetData data) {
    if (widget.mode == _Mode.edit) return 'Editar pago';
    return widget.title ?? (_isCard ? 'Pagar ${data.parentName}' : 'Registrar pago');
  }

  String _subtitle(_SheetData data, double amount, String Function(double) money) {
    if (widget.mode == _Mode.edit) return 'Pago a ${data.parentName}';
    final after = math.max<double>(0, data.owed - amount);
    if (_isCard) {
      final owes = 'Debes ${money(data.owed)}.';
      return amount > 0 ? '$owes Con este pago quedas en ${money(after)}.' : owes;
    }
    final missing = '${data.parentName}. Faltan ${money(data.owed)}';
    return amount > 0 ? '$missing, quedarán ${money(after)}.' : '$missing.';
  }

  Widget _buildDateChip(BuildContext context) {
    final c = context.colors;
    final now = DateTime.now();
    final isToday = _date.year == now.year && _date.month == now.month && _date.day == now.day;
    final label = isToday ? 'Hoy' : formatDisplayDate(_date);
    return Semantics(
      button: true,
      label: 'Fecha, $label',
      onTap: _saving ? null : _pickDate,
      excludeSemantics: true,
      child: OutlinedButton(
        key: paymentDateKey,
        onPressed: _saving ? null : _pickDate,
        style: OutlinedButton.styleFrom(
          foregroundColor: c.ink,
          side: BorderSide(color: c.divider),
          minimumSize: const Size(44, 44),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        child: Text(label),
      ),
    );
  }

  Widget _buildAccountField(BuildContext context, List<PaymentMethod> methods) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final id = _accountId;
    final method = methods.where((m) => m.id == id).firstOrNull;
    final title = id == null ? 'Sin cuenta' : method?.name ?? 'Cuenta eliminada';
    final subtitle = id == null
        ? (widget.mode == _Mode.edit ? 'Pago anterior, sin cuenta registrada' : 'Opcional')
        : (method == null ? null : 'Cuenta de ahorro');
    final action = methods.isEmpty ? 'Agregar cuenta' : (id == null ? 'Elegir' : 'Cambiar');
    final onTap = _saving ? null : () => _chooseAccount(methods);
    return Semantics(
      key: paymentAccountFieldKey,
      button: true,
      label: ['Cuenta', title, ?subtitle].join(', '),
      onTapHint: action,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: c.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
              child: Row(
                children: [
                  if (id == null) const NoAccountChip() else AccountNoteChip(color: ref.accountHue(context, id)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyLarge),
                        if (subtitle != null) Text(subtitle, style: t.bodySmall?.copyWith(color: c.textMuted)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Ancho propio con tope: queda a la derecha y parte línea con texto grande.
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Text(
                      action,
                      textAlign: TextAlign.end,
                      style: t.labelLarge?.copyWith(color: c.accent, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Icon(CupertinoIcons.chevron_forward, size: 16, color: c.accent),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Qué cifras del mes mueve este pago.
  Widget _buildNote(BuildContext context, _SheetData data, {required bool noAccounts}) {
    const bold = TextStyle(fontWeight: FontWeight.w700);
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: context.colors.textMuted);
    return Text.rich(
      TextSpan(
        children: [
          if (noAccounts) const TextSpan(text: 'Todavía no tienes cuentas. Puedes guardar sin cuenta. '),
          if (data.payment?.isAdjustment ?? false)
            const TextSpan(text: 'Ajuste de saldo, no cuenta en el mes.')
          else if (_isCard) ...const [
            TextSpan(text: 'Suma a '),
            TextSpan(text: 'Pagado', style: bold),
            TextSpan(text: ', no a '),
            TextSpan(text: 'Gastado', style: bold),
            TextSpan(text: ': las compras con tarjeta ya contaron.'),
          ] else ...const [
            TextSpan(text: 'Suma a '),
            TextSpan(text: 'Gastado', style: bold),
            TextSpan(text: ' y a '),
            TextSpan(text: 'Pagado', style: bold),
            TextSpan(text: '.'),
          ],
        ],
      ),
      style: style,
    );
  }
}
