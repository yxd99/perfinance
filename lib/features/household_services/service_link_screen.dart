import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/household_service.dart';

import '../automatic_payments/automatic_payments_provider.dart';
import 'household_services_provider.dart';
import 'service_link_sheet.dart';
import 'widgets/service_ui.dart';

const _frequencyShort = {
  'mensual': 'Mensual',
  'bimestral': 'Bimestral',
  'trimestral': 'Trimestral',
  'semestral': 'Semestral',
  'anual': 'Anual',
};

/// Elegir un auto-pago que ya existe para un servicio.
class ExistingAutoScreen extends ConsumerStatefulWidget {
  const ExistingAutoScreen({super.key, required this.service});
  final HouseholdService service;

  @override
  ConsumerState<ExistingAutoScreen> createState() => _ExistingAutoScreenState();
}

class _ExistingAutoScreenState extends ConsumerState<ExistingAutoScreen> {
  String? _selectedId;
  bool _bring = true;
  bool _validate = true;
  bool _saving = false;

  Future<void> _link(AutomaticPayment auto) async {
    if (_saving) return;
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final linked = await linkService(
      ProviderScope.containerOf(context),
      ScaffoldMessenger.of(context),
      service: widget.service,
      auto: auto,
      validationEnabled: _validate,
      bringPrevious: _bring,
    );
    if (!mounted) return;
    if (linked && route?.isCurrent == true) {
      navigator.pop();
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final name = widget.service.name;
    final money = watchMoney(ref);
    final autos = ref.watch(automaticPaymentsListProvider);
    final services = ref.watch(householdServicesListProvider);
    final accounts = {for (final a in watchAccountChoices(ref)) a.id: a.label};

    return Scaffold(
      appBar: AppBar(title: const Text('Elegir auto-pago')),
      body: autos.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => Center(
          child: TextButton(
            onPressed: () => ref.invalidate(automaticPaymentsListProvider),
            child: const Text('Reintentar'),
          ),
        ),
        data: (all) {
          final free = unlinkedAutomaticPayments(all, services.valueOrNull ?? const []);
          final id = _selectedId ?? (free.length == 1 ? free.single.id : null);
          final selected = free.where((a) => a.id == id).firstOrNull;
          final previous = selected == null
              ? 0
              : ref
                      .watch(previousPaymentsProvider((widget.service.id, selected.id)))
                      .valueOrNull
                      ?.length ??
                  0;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Elige el auto-pago que corresponde a $name.'),
              const SizedBox(height: 8),
              for (final a in free)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  selected: a.id == id,
                  leading: Icon(a.id == id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked),
                  title: Text(a.description),
                  subtitle: Text([
                    'Día ${a.paymentDayOfMonth}',
                    _frequencyShort[a.frequency] ?? a.frequency,
                    if (accounts[a.paymentRef] != null) accounts[a.paymentRef]!,
                    money(a.amount),
                  ].join(' · ')),
                  onTap: _saving ? null : () => setState(() => _selectedId = a.id),
                ),
              if (previous > 0)
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Traer sus pagos anteriores'),
                  subtitle: Text(
                      '$previous ${previous == 1 ? 'egreso' : 'egresos'}. Solo los meses que $name no tenga'),
                  value: _bring,
                  onChanged: _saving ? null : (v) => setState(() => _bring = v),
                ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Preguntarme si se hizo el pago'),
                subtitle: const Text('Al día siguiente del cobro, 9:00 a. m.'),
                value: _validate,
                onChanged: _saving ? null : (v) => setState(() => _validate = v),
              ),
              const SizedBox(height: 8),
              Text(
                'Desde ahora la fecha, el valor y la tarjeta de $name son los de este auto-pago. Tus egresos no cambian.',
                style: TextStyle(color: c.textMuted, fontSize: 13),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: selected == null || _saving ? null : () => _link(selected),
                child: Text('Vincular con $name'),
              ),
            ],
          );
        },
      ),
    );
  }
}
