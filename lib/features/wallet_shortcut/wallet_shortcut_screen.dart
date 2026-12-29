import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:perfinance/core/config/supabase_config.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:perfinance/services/sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Configura el registro automático de egresos al pagar con Apple Wallet:
/// explica el atajo de iOS que llama a la edge function `log-wallet-expense`
/// sin abrir la app, enlaza a las API keys que lo autentican y asigna las
/// tarjetas de Wallet que la función no pudo reconocer por nombre.
class WalletShortcutScreen extends ConsumerStatefulWidget {
  const WalletShortcutScreen({super.key});

  @override
  ConsumerState<WalletShortcutScreen> createState() => _WalletShortcutScreenState();
}

class _WalletShortcutScreenState extends ConsumerState<WalletShortcutScreen> {
  /// Filas de `wallet_cards` (solo en la nube); null mientras carga.
  List<Map<String, dynamic>>? _walletCards;
  String? _walletCardsError;

  @override
  void initState() {
    super.initState();
    _loadWalletCards();
  }

  Future<void> _loadWalletCards() async {
    try {
      final rows = await Supabase.instance.client
          .from('wallet_cards')
          .select()
          .order('created_at');
      if (!mounted) return;
      setState(() {
        _walletCards = rows;
        _walletCardsError = null;
      });
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'wallet_shortcut.load_cards');
      if (!mounted) return;
      setState(() => _walletCardsError = 'No se pudieron cargar las tarjetas de Wallet. Revisa la conexión.');
    }
  }

  /// [target] viene como `tipo|id`, el mismo valor que usa el selector.
  Future<void> _assign(Map<String, dynamic> card, String target) async {
    final parts = target.split('|');
    try {
      final fixed = await Supabase.instance.client.rpc(
        'assign_wallet_card',
        params: {
          'p_name_key': card['name_key'],
          'p_payment_type': parts[0],
          'p_payment_ref': parts[1],
        },
      ) as int;
      await _loadWalletCards();
      // Baja los egresos que la nube acaba de mover a la tarjeta correcta.
      ref.read(syncServiceProvider).syncNow(silent: true).catchError(
            (Object e, StackTrace st) => ErrorReporter.capture(e, st, operation: 'wallet_shortcut.sync'),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fixed == 0
                ? 'Tarjeta asignada'
                : 'Tarjeta asignada. Egresos corregidos: $fixed',
          ),
        ),
      );
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'wallet_shortcut.assign_card');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo asignar la tarjeta. Intenta de nuevo.')),
      );
    }
  }

  String get _url => '${SupabaseConfig.url}/functions/v1/log-wallet-expense';

  Future<void> _copy(String label, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$label copiado')));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    final cards = ref.watch(activeCreditCardsListProvider).valueOrNull ?? const [];
    final methods = ref.watch(paymentMethodsListProvider).valueOrNull ?? const [];
    final targets = <DropdownMenuItem<String>>[
      for (final c in cards)
        DropdownMenuItem(value: 'credit_card|${c.id}', child: Text('Tarjeta: ${c.alias}')),
      for (final m in methods)
        DropdownMenuItem(value: 'payment_method|${m.id}', child: Text('Cuenta: ${m.name}')),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Apple Wallet')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Registra un egreso cada vez que pagas con Apple Wallet. En Egresos aparece como «[WALLET]: comercio», '
              'con el alias de tu API key. Los anteriores siguen como «[Wallet]: comercio».',
              style: t.bodyMedium?.copyWith(color: c.textMuted),
            ),
          ),
          const _SectionHeader('Conexión del atajo'),
          _Group(
            children: [
              _CopyRow(label: 'URL', value: _url, onCopy: () => _copy('URL', _url)),
              const _ApiKeysRow(),
            ],
          ),
          _SectionHeader(
            'Tarjetas de Wallet',
            trailing: IconButton(
              icon: Icon(CupertinoIcons.arrow_clockwise, size: 20, color: c.accent),
              tooltip: 'Actualizar tarjetas de Wallet',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: _loadWalletCards,
            ),
          ),
          if (_walletCardsError != null)
            _InlineError(message: _walletCardsError!, onRetry: _loadWalletCards)
          else if (_walletCards == null)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator.adaptive()),
            )
          else if (_walletCards!.isEmpty)
            _Footnote(
              'Todavía no hay tarjetas para asignar. Cuando llegue un pago con una tarjeta de Wallet que no se reconozca por nombre, '
              'va a aparecer aquí para que la asignes una sola vez.',
            )
          else
            _Group(
              children: [
                for (final card in _walletCards!)
                  _WalletCardRow(card: card, targets: targets, onAssign: (t) => _assign(card, t)),
              ],
            ),
          const _SectionHeader('Configurar el atajo'),
          const _Group(
            children: [
              _Step(1, 'En Atajos → Automatización, abre la automatización «Transaction» de Wallet y elige «Run Immediately».'),
              _Step(2, 'Borra «Open URL» y agrega «Get Contents of URL» con la URL de arriba.'),
              _Step(3, 'Method: POST. En Headers agrega «Authorization» con «Bearer » seguido de tu API key.'),
              _Step(4, 'Request Body: JSON con tres campos de texto: amount, merchant y card.'),
              _Step(5, 'En cada campo elige «Shortcut Input» y selecciona Amount, Merchant y Card.'),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title, {this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.fromLTRB(4, trailing == null ? 28 : 16, 0, trailing == null ? 8 : 0),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title.toUpperCase(),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: c.textMuted,
                      letterSpacing: 0.8,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Lista agrupada al estilo iOS: filas sobre `surface` con separadores finos.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 0.5, indent: 16, color: c.divider),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _Footnote extends StatelessWidget {
  const _Footnote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.colors.textMuted),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
          decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              Icon(CupertinoIcons.exclamationmark_circle, size: 18, color: c.danger),
              const SizedBox(width: 8),
              Expanded(
                child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: c.danger)),
              ),
              TextButton(
                onPressed: onRetry,
                style: TextButton.styleFrom(minimumSize: const Size(44, 44), foregroundColor: c.danger),
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WalletCardRow extends StatelessWidget {
  const _WalletCardRow({required this.card, required this.targets, required this.onAssign});
  final Map<String, dynamic> card;
  final List<DropdownMenuItem<String>> targets;
  final ValueChanged<String> onAssign;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final assigned = card['payment_type'] == null
        ? null
        : '${card['payment_type']}|${card['payment_ref']}';
    // El medio asignado pudo borrarse o desactivarse: sin selección en ese caso.
    final value = targets.any((t) => t.value == assigned) ? assigned : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(card['wallet_name'] as String, style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: c.ink)),
          DropdownButton<String>(
            isExpanded: true,
            value: value,
            underline: const SizedBox.shrink(),
            dropdownColor: c.surface,
            icon: Icon(CupertinoIcons.chevron_up_chevron_down, size: 16, color: c.textMuted),
            hint: Text('Sin asignar: elige a qué corresponde', style: TextStyle(color: c.warning)),
            items: targets,
            onChanged: (t) {
              if (t != null && t != value) onAssign(t);
            },
          ),
        ],
      ),
    );
  }
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({required this.label, required this.value, required this.onCopy});
  final String label;
  final String value;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: t.labelLarge?.copyWith(color: c.ink)),
                const SizedBox(height: 2),
                SelectableText(
                  value,
                  style: t.bodySmall?.copyWith(
                    color: c.textMuted,
                    fontFamily: 'Menlo',
                    fontFamilyFallback: const ['Courier', 'monospace'],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(CupertinoIcons.doc_on_doc, color: c.accent),
            tooltip: 'Copiar $label',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: onCopy,
          ),
        ],
      ),
    );
  }
}

class _ApiKeysRow extends StatelessWidget {
  const _ApiKeysRow();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: () => context.push('/api-keys'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.key_outlined, size: 22, color: c.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('API keys', style: t.bodyLarge?.copyWith(color: c.ink)),
                      const SizedBox(height: 2),
                      Text('Crea o rota la que usa tu atajo', style: t.bodySmall?.copyWith(color: c.textMuted)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Icon(CupertinoIcons.chevron_right, size: 16, color: c.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.text);
  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            child: Text('$number.', style: t.bodyMedium?.copyWith(color: c.textMuted, fontFeatures: kTabularFigures)),
          ),
          Expanded(child: Text(text, style: t.bodyMedium?.copyWith(color: c.ink))),
        ],
      ),
    );
  }
}
