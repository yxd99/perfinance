import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/features/api_keys/api_key.dart';
import 'package:perfinance/features/api_keys/api_key_secret_screen.dart';
import 'package:perfinance/features/api_keys/api_keys_service.dart';

enum _Action { rotate, delete }

Future<void> showRotateApiKeyDialog(BuildContext context, ApiKey apiKey) => showDialog<void>(
      context: context,
      builder: (_) => _ConfirmDialog(action: _Action.rotate, apiKey: apiKey),
    );

Future<void> showDeleteApiKeyDialog(BuildContext context, ApiKey apiKey) => showDialog<void>(
      context: context,
      builder: (_) => _ConfirmDialog(action: _Action.delete, apiKey: apiKey),
    );

/// La API key se eliminó desde otro dispositivo.
Future<void> showKeyNotFoundDialog(NavigatorState navigator) => showDialog<void>(
      context: navigator.context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Esta API key ya no existe'),
        content: const Text('Puede que la hayas eliminado desde otro dispositivo. Vamos a actualizar tu lista.'),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Entendido'))],
      ),
    );

class _ConfirmDialog extends ConsumerStatefulWidget {
  const _ConfirmDialog({required this.action, required this.apiKey});

  final _Action action;
  final ApiKey apiKey;

  @override
  ConsumerState<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends ConsumerState<_ConfirmDialog> {
  bool _busy = false;
  bool _failed = false;

  Future<void> _confirm() async {
    if (_busy) return;
    final rotating = widget.action == _Action.rotate;
    final apiKey = widget.apiKey;
    final retrying = _failed;
    // Se toman antes de esperar: si el diálogo se cierra mientras tanto, el
    // secreto nuevo igual tiene que aparecer.
    final navigator = Navigator.of(context);
    final providers = ProviderScope.containerOf(context, listen: false);
    final service = ref.read(apiKeysServiceProvider);
    void close() {
      if (mounted && ModalRoute.of(context)!.isCurrent) navigator.pop();
    }

    setState(() {
      _busy = true;
      _failed = false;
    });

    String? secret;
    try {
      if (rotating) {
        secret = await service.rotate(apiKey.id);
      } else {
        await service.delete(apiKey.id);
      }
    } on ApiKeyException catch (e, st) {
      providers.invalidate(apiKeysProvider);
      if (e.error == ApiKeyError.keyNotFound) {
        close();
        // Al reintentar, es el primer intento el que la eliminó.
        if ((rotating || !retrying) && navigator.mounted) unawaited(showKeyNotFoundDialog(navigator));
        return;
      }
      ErrorReporter.capture(e, st, operation: rotating ? 'api_keys.rotate' : 'api_keys.delete');
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
      return;
    }

    providers.invalidate(apiKeysProvider);
    close();
    if (secret != null && navigator.mounted) {
      unawaited(showApiKeySecret(navigator, alias: apiKey.alias, secret: secret, rotated: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rotating = widget.action == _Action.rotate;
    final alias = widget.apiKey.alias;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(rotating ? '¿Rotar la API key $alias?' : '¿Eliminar la API key $alias?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              rotating
                  ? 'La actual deja de funcionar de inmediato. Los atajos y automatizaciones que la usen no '
                      'registrarán egresos hasta que pegues la nueva. Los egresos ya creados se quedan.'
                  : 'Deja de funcionar de inmediato. Los atajos y automatizaciones que la usen no registrarán '
                      'más egresos. Los egresos ya creados se quedan.',
            ),
            if (_failed) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(12)),
                  child: Text(
                    rotating
                        ? 'No pudimos confirmar la rotación. Intenta de nuevo. Si un atajo deja de funcionar, '
                            'rota otra vez y pega la nueva.'
                        : 'No pudimos confirmar que se eliminó. Revisa tu conexión e intenta de nuevo.',
                    style: TextStyle(fontSize: 14, color: c.danger),
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: _busy
            ? [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(width: 20, height: 20, child: CircularProgressIndicator.adaptive(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Flexible(child: Text(rotating ? 'Rotando…' : 'Eliminando…', style: TextStyle(color: c.textMuted))),
                  ],
                ),
              ]
            : [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
                TextButton(
                  onPressed: _confirm,
                  style: _failed ? null : TextButton.styleFrom(foregroundColor: c.danger),
                  child: Text(
                    _failed ? 'Reintentar' : (rotating ? 'Rotar' : 'Eliminar'),
                    style: _failed ? null : const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
      ),
    );
  }
}
