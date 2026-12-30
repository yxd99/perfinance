import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/core/widgets/currency_input.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:perfinance/data/repositories/service_payment_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/automatic_payments/automatic_payments_provider.dart';
import 'package:perfinance/features/expenses/widgets/account_picker.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/household_services/service_kind.dart';
import 'package:perfinance/features/household_services/widgets/reminder_permission_sheet.dart';
import 'package:perfinance/features/household_services/widgets/service_ui.dart';
import 'package:perfinance/features/household_services/service_link_sheet.dart';
import 'package:perfinance/features/household_services/service_unlink_sheet.dart';
import 'package:perfinance/features/household_services/widgets/linked_payment_section.dart';
import 'package:uuid/uuid.dart';

/// Crear o editar un servicio. Devuelve true si lo eliminó.
class ServiceFormScreen extends ConsumerStatefulWidget {
  const ServiceFormScreen({super.key, this.edit});

  final HouseholdService? edit;

  @override
  ConsumerState<ServiceFormScreen> createState() => _ServiceFormScreenState();
}

class _ServiceFormScreenState extends ConsumerState<ServiceFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _estimate = TextEditingController();
  String _kind = householdOtherKind;
  String _frequency = 'mensual';
  DateTime? _due;
  int? _dueDay;
  String? _paymentType;
  String? _paymentRef;
  bool _reminders = true;
  bool _paused = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final s = widget.edit;
    if (s == null) return;
    _name.text = s.name;
    if (s.estimatedAmount != null) _estimate.text = formatCurrency(s.estimatedAmount!);
    _kind = s.kind;
    _frequency = s.frequency;
    _due = s.nextDueDate;
    _dueDay = s.dueDay;
    _paymentType = s.paymentType;
    _paymentRef = s.paymentRef;
    _reminders = s.remindersEnabled;
    _paused = s.isPaused;
  }

  @override
  void dispose() {
    _name.dispose();
    _estimate.dispose();
    super.dispose();
  }

  void _selectKind(ServiceKind kind) {
    // Solo se reemplaza un nombre vacío o el que propuso otro tipo.
    final proposed = _name.text.trim().isEmpty ||
        serviceKinds.any((k) => k.defaultName == _name.text.trim());
    setState(() {
      _kind = kind.id;
      if (proposed) _name.text = kind.defaultName;
    });
  }

  Future<void> _pickDue() async {
    final today = ref.read(todayProvider);
    final picked = await pickServiceDate(
      context,
      initial: _due ?? today,
      // El próximo pago siempre es posterior a hoy.
      min: DateTime(today.year, today.month, today.day + 1),
      max: DateTime(today.year + 2, 12, 31),
    );
    if (!mounted || picked == _due) return;
    setState(() {
      _due = picked;
      _dueDay = picked.day;
    });
  }

  Future<void> _write(
    String operation,
    Future<void> Function() write, {
    Object? result,
    Future<void> Function()? after,
  }) async {
    if (_saving) return;
    setState(() => _saving = true);
    final container = ProviderScope.containerOf(context);
    final navigator = Navigator.of(context);
    try {
      await write();
      afterServiceWrite(container);
      if (mounted) navigator.pop(result);
      await after?.call();
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: operation);
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo guardar. Intenta de nuevo.')),
      );
    }
  }

  /// El servicio tal como está en el formulario; null si falta algo.
  Future<HouseholdService?> _current() async {
    if (!_formKey.currentState!.validate()) return null;
    final user = await ref.read(authStateProvider.future);
    if (user == null) return null;
    final edit = widget.edit;
    final base = edit ??
        HouseholdService(id: const Uuid().v4(), userId: user.id, name: '', kind: _kind);
    final service = base.copyWith(
      name: _name.text.trim(),
      kind: _kind,
      frequency: _frequency,
      nextDueDate: _due,
      dueDay: _dueDay,
      estimatedAmount: parseCurrency(_estimate.text),
      paymentType: _paymentType,
      paymentRef: _paymentRef,
      remindersEnabled: _reminders,
      status: _paused ? 'paused' : 'active',
    );
    return service;
  }

  Future<void> _store(HouseholdService service) {
    return widget.edit == null
        ? ref.read(householdServiceRepositoryProvider).insert(service)
        : ref.read(servicePaymentRepositoryProvider).updateService(service);
  }

  Future<void> _save() async {
    final service = await _current();
    if (service == null || !mounted) return;
    final container = ProviderScope.containerOf(context);
    final below = Navigator.of(context).context;
    await _write(
      'services.save',
      () => _store(service),
      after: () => _offerReminders(below, container, service),
    );
  }

  /// Con la primera fecha guardada se ofrece activar los avisos.
  Future<void> _offerReminders(
    BuildContext below,
    ProviderContainer container,
    HouseholdService service,
  ) async {
    if (service.nextDueDate == null || service.status == 'paused' || !below.mounted) return;
    await offerReminders(below, container);
  }

  /// Guarda primero el servicio y después abre la hoja de vinculación.
  Future<void> _saveAndLink() async {
    final service = await _current();
    if (service == null || _saving || !mounted) return;
    setState(() => _saving = true);
    final container = ProviderScope.containerOf(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _store(service);
      afterServiceWrite(container);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'services.save');
      messenger.showSnackBar(
          const SnackBar(content: Text('No se pudo guardar. Intenta de nuevo.')));
      if (mounted) setState(() => _saving = false);
      return;
    }
    final below = navigator.context;
    if (navigator.canPop()) {
      navigator.pop();
    } else if (mounted) {
      setState(() => _saving = false);
    }
    if (below.mounted) await startServiceLink(below, container, service);
    if (below.mounted) await _offerReminders(below, container, service);
  }

  Future<void> _delete() async {
    final service = widget.edit!;
    final status = ref.read(serviceStatusProvider(service.id)).valueOrNull;
    final deleteAuto = await askDeleteService(context, status, name: service.name);
    if (deleteAuto == null || !mounted) return;
    await _write(
      'services.delete',
      () => ref.read(servicePaymentRepositoryProvider).deleteService(
            service,
            deleteAutomaticPayment: deleteAuto,
          ),
      result: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final muted = t.bodySmall?.copyWith(color: c.textMuted);
    final edit = widget.edit;
    final options = watchAccountChoices(ref);
    AccountChoice? account;
    for (final o in options) {
      if (o.id == _paymentRef) account = o;
    }
    // Vinculado: fecha, frecuencia, valor y cuenta los manda el auto-pago.
    final linked = edit?.automaticPaymentId != null &&
        (ref.watch(automaticPaymentsListProvider).valueOrNull ?? const [])
            .any((a) => a.id == edit!.automaticPaymentId);
    if (edit != null) ref.watch(serviceStatusProvider(edit.id));

    return Scaffold(
      appBar: AppBar(title: Text(edit == null ? 'Nuevo servicio' : 'Editar servicio')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Text('Tipo', style: muted),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, box) {
                  final columns = isLargeText(context) ? 2 : 5;
                  final width = (box.maxWidth - 8 * (columns - 1)) / columns;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final k in serviceKinds)
                        SizedBox(
                          width: width,
                          child: _KindTile(
                            kind: k,
                            selected: serviceKindOf(_kind).id == k.id,
                            onTap: () => _selectKind(k),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Nombre'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Escribe un nombre.' : null,
              ),
              if (!linked) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Próxima fecha límite de pago'),
                        subtitle: Text(_due == null ? 'Sin fecha' : formatWeekdayDate(_due!)),
                        onTap: _pickDue,
                      ),
                    ),
                    if (_due != null)
                      IconButton(
                        tooltip: 'Quitar fecha',
                        onPressed: () => setState(() => _due = _dueDay = null),
                        icon: const Icon(CupertinoIcons.xmark_circle),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: _frequency,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Se paga'),
                  items: [
                    for (final f in serviceFrequencies)
                      DropdownMenuItem(value: f, child: Text(serviceFrequencyLabels[f]!)),
                  ],
                  onChanged: (v) => setState(() => _frequency = v!),
                ),
                const SizedBox(height: 16),
                CurrencyTextField(
                  controller: _estimate,
                  decoration: const InputDecoration(
                    labelText: 'Valor aproximado (opcional)',
                    prefixText: '\$ ',
                  ),
                  validator: (_) => null,
                ),
                const SizedBox(height: 4),
                Text('Al pagar aparece ya escrito y lo puedes cambiar.', style: muted),
                const SizedBox(height: 16),
                Text('Lo pagas con (opcional)', style: muted),
                const SizedBox(height: 6),
                AccountField(
                  selected: account,
                  onTap: () async {
                    final result = await pickServiceAccount(context, ref,
                        options: options, selected: account, showNoAccount: true);
                    if (!mounted) return;
                    if (result is NoAccountChoice) {
                      setState(() => _paymentType = _paymentRef = null);
                    } else if (result is AccountChoice) {
                      setState(() {
                        _paymentType = result.isCard ? 'credit_card' : 'payment_method';
                        _paymentRef = result.id;
                      });
                    }
                  },
                ),
              ],
              const SizedBox(height: 16),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Recordarme el pago'),
                subtitle: const Text('3 días antes y el día límite, 9:00 a. m.'),
                value: _reminders,
                onChanged: (v) => setState(() => _reminders = v),
              ),
              if (edit != null)
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Pausar servicio'),
                  subtitle: const Text('Deja de avisar y de contar por pagar'),
                  value: _paused,
                  onChanged: (v) => setState(() => _paused = v),
                ),
              if (!linked) ...[
                const SizedBox(height: 16),
                if (edit == null)
                  LinkHintCard(
                    text: LinkHintCard.generic,
                    onLink: _saving ? null : _saveAndLink,
                  )
                else
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Vincular con Auto-pagos'),
                    subtitle: const Text('Si se cobra solo por un valor fijo'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _saving ? null : _saveAndLink,
                  ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(edit == null ? 'Guardar servicio' : 'Guardar cambios'),
              ),
              if (edit != null) ...[
                const SizedBox(height: 8),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: c.danger,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _saving ? null : _delete,
                  child: const Text('Eliminar servicio'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _KindTile extends StatelessWidget {
  const _KindTile({required this.kind, required this.selected, required this.onTap});

  final ServiceKind kind;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = selected ? c.accent : c.textMuted;
    return Semantics(
      button: true,
      selected: selected,
      label: kind.label,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: selected ? c.accentSoft : c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? c.accent : c.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(kind.icon, size: 22, color: color),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      kind.label,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
                    ),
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
