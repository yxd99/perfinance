import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:perfinance/core/theme/app_theme.dart';

/// Se abre fuera de go_router para que el secreto no viaje por rutas ni `extra`.
Future<void> showApiKeySecret(
  NavigatorState navigator, {
  required String alias,
  required String secret,
  bool rotated = false,
}) =>
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => _ApiKeySecretScreen(alias: alias, secret: secret, rotated: rotated)),
    );

class _ApiKeySecretScreen extends StatefulWidget {
  const _ApiKeySecretScreen({required this.alias, required this.secret, required this.rotated});

  final bool rotated;

  final String alias;
  final String secret;

  @override
  State<_ApiKeySecretScreen> createState() => _ApiKeySecretScreenState();
}

class _ApiKeySecretScreenState extends State<_ApiKeySecretScreen> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.secret));
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _leave() async {
    if (!_copied) {
      final c = context.colors;
      final leave = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('¿Salir sin copiar?'),
          content: const Text(
            'No vas a poder ver esta API key otra vez. Si no la guardaste, tendrás que rotarla.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Seguir aquí')),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              style: TextButton.styleFrom(
                foregroundColor: c.danger,
                textStyle: const TextStyle(fontWeight: FontWeight.w600),
              ),
              child: const Text('Salir'),
            ),
          ],
        ),
      );
      if (leave != true || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return PopScope(
      canPop: _copied,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 44, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            widget.rotated ? 'API key rotada' : 'API key creada',
                            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: c.ink),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          widget.rotated
                              ? 'La anterior ya no funciona. Pega esta en tus atajos; aparecerá «Sin usar» hasta que uno la use.'
                              : 'Pégala en tu atajo o automatización, después de la palabra Bearer.',
                          style: TextStyle(fontSize: 15, color: c.textMuted),
                        ),
                        const SizedBox(height: 20),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: c.surface,
                            border: Border.all(color: c.divider),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'API KEY DE ${widget.alias}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.8,
                                  color: c.textMuted,
                                ),
                              ),
                              const SizedBox(height: 8),
                              SelectableText(
                                widget.secret,
                                style: TextStyle(
                                  fontFamily: 'Menlo',
                                  fontFamilyFallback: const ['Courier', 'monospace'],
                                  fontSize: 19,
                                  height: 1.5,
                                  color: c.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(color: c.warningSoft, borderRadius: BorderRadius.circular(12)),
                          child: Text.rich(
                            const TextSpan(
                              text: 'Solo se muestra esta vez.',
                              style: TextStyle(fontWeight: FontWeight.w700),
                              children: [
                                TextSpan(
                                  text: ' Cópiala antes de salir. Si la pierdes, tendrás que rotarla.',
                                  style: TextStyle(fontWeight: FontWeight.w400),
                                ),
                              ],
                            ),
                            style: TextStyle(fontSize: 14, color: c.warning),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _copy,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  icon: const Icon(CupertinoIcons.doc_on_doc, size: 18),
                  label: Text(_copied ? 'Copiada' : 'Copiar API key'),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: _leave,
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: const Text('Listo'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
