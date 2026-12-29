import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/config/supabase_config.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/core/widgets/inset_add_row.dart';
import 'package:perfinance/core/widgets/row_actions_button.dart';
import 'package:perfinance/features/api_keys/api_key.dart';
import 'package:perfinance/features/api_keys/api_key_action_dialogs.dart';
import 'package:perfinance/features/api_keys/api_key_formatting.dart';
import 'package:perfinance/features/api_keys/api_keys_service.dart';
import 'package:perfinance/features/api_keys/api_key_form_sheet.dart';
import 'package:perfinance/services/connectivity_sync.dart';

const _intro = 'Con una API key, un atajo o una automatización registra egresos sin abrir la app.';
const _mono = TextStyle(fontFamily: 'Menlo', fontFamilyFallback: ['Courier', 'monospace']);

class ApiKeysScreen extends ConsumerWidget {
  const ApiKeysScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Al cambiar la red se vuelve a consultar el estado.
    ref.listen(connectivityStatusProvider, (_, __) => ref.invalidate(isOnlineProvider));
    final online = ref.watch(isOnlineProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('API keys')),
      body: SafeArea(
        child: !online.hasValue && online.isLoading
            ? const _Loading()
            : (online.valueOrNull ?? true)
                ? const _Keys()
                : _Message(
                    icon: CupertinoIcons.wifi_slash,
                    title: 'Sin conexión',
                    body: 'Para ver o cambiar tus API keys necesitas internet. Las que ya creaste siguen funcionando.',
                    action: OutlinedButton(
                      onPressed: () => ref.invalidate(isOnlineProvider),
                      child: const Text('Reintentar'),
                    ),
                  ),
      ),
    );
  }
}

class _Keys extends ConsumerWidget {
  const _Keys();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keys = ref.watch(apiKeysProvider);
    if (!keys.hasValue) {
      if (keys.isLoading) return const _Loading();
      return _Message(
        icon: CupertinoIcons.exclamationmark_circle,
        title: 'No pudimos cargar tus API keys',
        body: 'Algo falló al consultar la nube. Intenta de nuevo.',
        action: OutlinedButton(onPressed: () => ref.invalidate(apiKeysProvider), child: const Text('Reintentar')),
      );
    }
    // Una recarga que falla conserva la lista anterior: hay que decirlo.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (keys.hasError && !keys.isLoading) _StaleBanner(onRetry: () => ref.invalidate(apiKeysProvider)),
        Expanded(child: _content(context, keys.requireValue)),
      ],
    );
  }

  Widget _content(BuildContext context, List<ApiKey> list) {
    if (list.isEmpty) {
      return _Message(
        icon: Icons.key_outlined,
        title: 'Todavía no tienes API keys',
        body: 'Crea una para registrar egresos desde un atajo o una automatización, sin abrir la app.',
        action: FilledButton(onPressed: () => showApiKeyFormSheet(context), child: const Text('Crear API key')),
      );
    }
    final full = reachedKeyLimit(list);
    final now = DateTime.now();
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        if (full) const _LimitBanner() else const _Intro(),
        const _SectionHeader('Tus API keys'),
        _Group(children: [
          for (final key in list) _KeyRow(apiKey: key, now: now),
          if (!full) InsetAddRow(label: 'Crear API key', onTap: () => showApiKeyFormSheet(context)),
        ]),
        const _SectionHeader('Cómo usarla'),
        const _Group(children: [
          _CopyRow(
            label: 'URL (método POST)',
            value: '${SupabaseConfig.url}/functions/v1/log-wallet-expense',
            tooltip: 'Copiar URL',
            copied: 'URL copiada',
          ),
          _CopyRow(
            label: 'Encabezado Authorization',
            value: 'Bearer TU_API_KEY',
            tooltip: 'Copiar encabezado',
            copied: 'Encabezado copiado',
          ),
          _CopyRow(
            label: 'Cuerpo JSON',
            value: '{"amount": "25000", "merchant": "Panadería", "card": "Nequi"}',
            tooltip: 'Copiar cuerpo',
            copied: 'Cuerpo copiado',
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text(
            '«card» es el nombre de la tarjeta o cuenta con la que pagaste.',
            style: TextStyle(fontSize: 13, color: context.colors.textMuted),
          ),
        ),
      ],
    );
  }
}

class _StaleBanner extends StatelessWidget {
  const _StaleBanner({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      decoration: BoxDecoration(color: c.warningSoft, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              'No pudimos actualizar la lista. Puede estar desactualizada.',
              style: TextStyle(fontSize: 14, color: c.warning),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero),
            child: const Text('Reintentar'),
          ),
        ],
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        child: Text(_intro, style: TextStyle(fontSize: 15, color: context.colors.textMuted)),
      );
}

class _LimitBanner extends StatelessWidget {
  const _LimitBanner();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: c.warningSoft, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(CupertinoIcons.exclamationmark_triangle, size: 18, color: c.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Llegaste al máximo de $kMaxApiKeys API keys. Elimina una para crear otra. '
              'La que ya tenías para Apple Wallet no cuenta.',
              style: TextStyle(fontSize: 14, color: c.warning),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 8),
        child: Semantics(
          header: true,
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color: context.colors.textMuted,
            ),
          ),
        ),
      );
}

class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: c.surface,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) Divider(height: 0.5, thickness: 0.5, indent: 16, color: c.divider),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _KeyRow extends StatelessWidget {
  const _KeyRow({required this.apiKey, required this.now});

  final ApiKey apiKey;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final meta = TextStyle(fontSize: 13, color: c.textMuted);
    final hint = keyHintText(apiKey);
    final info = MergeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(apiKey.alias, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: c.ink)),
              const SizedBox(height: 2),
              Text(keyCreatedLine(apiKey, now: now), style: meta),
              Text.rich(
                TextSpan(
                  text: keyUsageText(apiKey, now: now),
                  children: [
                    if (hint != null) ...[
                      const TextSpan(text: ' · '),
                      TextSpan(text: hint, style: _mono.copyWith(fontSize: 12)),
                    ],
                  ],
                ),
                style: meta,
              ),
            ],
          ),
        ),
      ),
    );
    // Las acciones se descartan si la fila ya no está al elegirlas.
    RowAction action(String label, IconData icon, Future<void> Function() run, {bool destructive = false}) =>
        RowAction(
          label: label,
          icon: icon,
          destructive: destructive,
          onSelected: () async {
            if (context.mounted) await run();
          },
        );
    return Row(
      children: [
        Expanded(child: info),
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: RowActionsButton(
            title: apiKey.alias,
            actions: [
              action('Editar alias', CupertinoIcons.pencil, () => showApiKeyFormSheet(context, editing: apiKey)),
              action('Rotar API key', CupertinoIcons.arrow_2_circlepath, () => showRotateApiKeyDialog(context, apiKey)),
              action(
                'Eliminar',
                CupertinoIcons.trash,
                () => showDeleteApiKeyDialog(context, apiKey),
                destructive: true,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({required this.label, required this.value, required this.tooltip, required this.copied});

  final String label;
  final String value;
  final String tooltip;
  final String copied;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
        child: Row(
          children: [
            Expanded(
              // Un solo nodo por fila: nombre y valor juntos, antes del botón.
              child: Semantics(
                container: true,
                label: '$label\n$value',
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ink)),
                    const SizedBox(height: 2),
                    SelectableText(value, style: _mono.copyWith(fontSize: 12, color: c.textMuted)),
                  ],
                ),
              ),
            ),
            IconButton(
              icon: Icon(CupertinoIcons.doc_on_doc, color: c.accent),
              tooltip: tooltip,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: value));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(copied)));
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Estado de pantalla completa: ícono, título, explicación y una acción.
class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body, required this.action});

  final IconData icon;
  final String title;
  final String body;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            Icon(icon, size: 40, color: c.textMuted),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: c.ink),
            ),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, height: 1.45, color: c.textMuted),
            ),
            const SizedBox(height: 20),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: SizedBox(width: double.infinity, child: action),
            ),
          ],
        ),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  static const _bars = [(90.0, 190.0), (170.0, 220.0), (130.0, 160.0)];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget bar(double width, double height) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(color: c.track, borderRadius: BorderRadius.circular(4)),
        );
    return ListView(
      children: [
        const _Intro(),
        const _SectionHeader('Tus API keys'),
        ExcludeSemantics(
          child: _Group(children: [
            for (final (title, meta) in _bars)
              SizedBox(
                height: 64,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [bar(title, 14), const SizedBox(height: 8), bar(meta, 10)],
                  ),
                ),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator.adaptive(strokeWidth: 2)),
              const SizedBox(height: 8),
              Text('Cargando tus API keys…', style: TextStyle(fontSize: 14, color: c.textMuted)),
            ],
          ),
        ),
      ],
    );
  }
}
