import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/features/api_keys/api_key.dart';
import 'package:perfinance/features/api_keys/api_key_formatting.dart';
import 'package:perfinance/features/api_keys/api_key_action_dialogs.dart';
import 'package:perfinance/features/api_keys/api_key_secret_screen.dart';
import 'package:perfinance/features/api_keys/api_keys_service.dart';
import 'package:perfinance/features/expenses/widgets/account_note_chip.dart';

/// La hoja entrega ella misma el resultado: la pantalla que la abrió puede
/// haber desaparecido (sin conexión, deep link) antes de que responda el
/// servidor.
/// Con [editing] el formulario solo cambia el alias de esa API key.
Future<void> showApiKeyFormSheet(BuildContext context, {ApiKey? editing}) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      // El asa va dentro del contenido para poder bloquear el arrastre al crear.
      showDragHandle: false,
      builder: (_) => _ApiKeyFormSheet(editing: editing),
    );

class _ApiKeyFormSheet extends ConsumerStatefulWidget {
  const _ApiKeyFormSheet({this.editing});

  final ApiKey? editing;

  @override
  ConsumerState<_ApiKeyFormSheet> createState() => _ApiKeyFormSheetState();
}

class _ApiKeyFormSheetState extends ConsumerState<_ApiKeyFormSheet> {
  late final _controller = TextEditingController(text: widget.editing?.alias);
  bool _busy = false;
  bool _attempted = false;
  String? _fieldError;
  String? _bannerError;

  /// Alias cuya creación quedó sin respuesta y sin poder comprobarse, con los
  /// ids que había antes del primer intento.
  final _unconfirmed = <String, Set<String>>{};

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<ApiKey> get _keys => ref.read(apiKeysProvider).valueOrNull ?? const [];

  String? _validate() => validateAlias(_controller.text, existing: _keys.where((k) => k.id != widget.editing?.id).map((k) => k.alias));

  Future<void> _submit() async {
    if (_busy) return;
    if (_validate() != null) {
      setState(() => _attempted = true);
      return;
    }
    final alias = normalizeAlias(_controller.text);
    final editing = widget.editing;
    if (editing != null && alias == editing.alias) {
      Navigator.of(context).pop();
      return;
    }
    final knownIds = _unconfirmed[alias] ?? {for (final k in _keys) k.id};
    // Se toman antes de esperar: si la hoja se cierra mientras tanto, el
    // secreto o el aviso igual tienen que aparecer.
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final providers = ProviderScope.containerOf(context, listen: false);
    final service = ref.read(apiKeysServiceProvider);
    void close() {
      if (mounted && ModalRoute.of(context)!.isCurrent) navigator.pop();
    }

    setState(() {
      _busy = true;
      _fieldError = null;
      _bannerError = null;
    });

    NewApiKey? created;
    try {
      if (editing == null) {
        created = await service.create(alias);
      } else {
        await service.rename(editing.id, alias);
      }
    } on ApiKeyException catch (e, st) {
      String? field;
      String? banner;
      if (editing != null && e.error == ApiKeyError.keyNotFound) {
        providers.invalidate(apiKeysProvider);
        close();
        if (navigator.mounted) unawaited(showKeyNotFoundDialog(navigator));
        return;
      }
      final lostResponse = editing == null && (e.error == ApiKeyError.timeout || e.error == ApiKeyError.unknown);
      switch (e.error) {
        case ApiKeyError.invalidAlias:
          field = 'El alias no es válido. Usa de 1 a $kMaxAliasLength caracteres, sin corchetes.';
        case ApiKeyError.aliasTaken:
          field = repeatedAliasMessage(alias);
        case ApiKeyError.keyLimitReached:
          banner = 'Llegaste al máximo de $kMaxApiKeys API keys. Elimina una para crear otra.';
        case ApiKeyError.keyNotFound || ApiKeyError.invalidUtcOffset || ApiKeyError.timeout || ApiKeyError.unknown:
          banner = editing == null
              ? 'No pudimos crear la API key. Revisa tu conexión e intenta de nuevo.'
              : 'No pudimos guardar el alias. Revisa tu conexión e intenta de nuevo.';
          ErrorReporter.capture(e, st, operation: editing == null ? 'api_keys.create' : 'api_keys.rename');
      }
      // Sin respuesta, la API key pudo quedar creada: la lista lo dice. Si no se
      // pudo consultar, un «repetido» posterior es la de ese primer intento.
      var unseen = editing == null && e.error == ApiKeyError.aliasTaken && _unconfirmed.containsKey(alias);
      if (lostResponse) {
        final created = await _wasCreated(service, alias, knownIds);
        if (created == null) _unconfirmed.putIfAbsent(alias, () => knownIds);
        unseen = created ?? false;
      }
      if (unseen) _unconfirmed.remove(alias);
      providers.invalidate(apiKeysProvider);
      if (unseen) {
        close();
        _showUnseen(messenger, alias);
        return;
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _fieldError = field;
        _bannerError = banner;
      });
      return;
    }

    // La que se acaba de crear no debe tomarse por la del intento sin respuesta.
    _unconfirmed.remove(alias);
    providers.invalidate(apiKeysProvider);
    close();
    if (created != null && navigator.mounted) {
      unawaited(showApiKeySecret(navigator, alias: created.alias, secret: created.secret));
    }
  }

  void _showUnseen(ScaffoldMessengerState messenger, String alias) {
    if (!messenger.mounted) return;
    messenger.showSnackBar(SnackBar(
      duration: const Duration(seconds: 10),
      showCloseIcon: true,
      content: Text('La API key $alias quedó creada, pero no pudimos mostrártela. Rótala para obtener una nueva.'),
    ));
  }

  /// Cierra la hoja si una lista recién cargada ya muestra una de las
  /// [_unconfirmed]. Durante un envío decide la respuesta del envío.
  void _checkUnconfirmed(AsyncValue<List<ApiKey>> keys) {
    if (_busy || keys.isLoading || keys.hasError) return;
    for (final MapEntry(key: alias, value: knownIds) in _unconfirmed.entries) {
      if (!_isNew(keys.requireValue, alias, knownIds)) continue;
      _unconfirmed.clear();
      final messenger = ScaffoldMessenger.of(context);
      if (ModalRoute.of(context)!.isCurrent) Navigator.of(context).pop();
      _showUnseen(messenger, alias);
      return;
    }
  }

  bool _isNew(List<ApiKey> keys, String alias, Set<String> knownIds) =>
      keys.any((k) => !knownIds.contains(k.id) && normalizeAlias(k.alias) == alias);

  /// Null si no se pudo consultar la lista.
  Future<bool?> _wasCreated(ApiKeysService service, String alias, Set<String> knownIds) async {
    try {
      return _isNew(await service.list(), alias, knownIds);
    } on ApiKeyException catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'api_keys.list');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Mantiene viva la lista contra la que se valida.
    ref.watch(apiKeysProvider);
    ref.listen(apiKeysProvider, (_, keys) => _checkUnconfirmed(keys));
    final text = _controller.text;
    final alias = normalizeAlias(text);
    final localError = _validate();
    final length = alias.runes.length;
    final showLocal = localError != null && (text.isNotEmpty || _attempted);
    final error = _busy ? null : _fieldError ?? (showLocal ? localError : null);
    final looksDisabled = error != null || localError != null;
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: color, width: width),
        );
    final fieldBorder = error != null ? border(c.danger, 2) : border(c.accent, 2);

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Center(
            child: Container(
              width: 36,
              height: 5,
              margin: const EdgeInsets.only(top: 8, bottom: 16),
              decoration: BoxDecoration(color: c.divider, borderRadius: BorderRadius.circular(3)),
            ),
          ),
        ),
        Semantics(
          header: true,
          child: Text(widget.editing == null ? 'Nueva API key' : 'Editar alias', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: c.ink)),
        ),
        const SizedBox(height: 16),
        // El lector lo oye una sola vez, como nombre del campo.
        ExcludeSemantics(
          child: Text('Alias', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ink)),
        ),
        const SizedBox(height: 6),
        MergeSemantics(
          child: Semantics(
            label: 'Alias',
            child: TextField(
              controller: _controller,
              autofocus: true,
              readOnly: _busy,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.done,
              inputFormatters: const [UpperCaseFormatter()],
              onChanged: (_) => setState(() {
                _fieldError = null;
                _bannerError = null;
              }),
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                // Sin esto el lector anuncia el ejemplo como nombre del campo.
                hint: const ExcludeSemantics(child: Text('EJ: CASA')),
                filled: true,
                fillColor: c.canvas,
                enabledBorder: _busy ? border(c.divider, 1) : (error != null ? fieldBorder : border(c.divider, 1)),
                focusedBorder: _busy ? border(c.divider, 1) : fieldBorder,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: error == null
                  ? Text(
                      'Hasta $kMaxAliasLength caracteres. Sin corchetes [ ].',
                      style: TextStyle(fontSize: 12, color: c.textMuted),
                    )
                  : Semantics(
                      liveRegion: true,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(CupertinoIcons.exclamationmark_circle, size: 14, color: c.danger),
                          const SizedBox(width: 4),
                          Expanded(child: Text(error, style: TextStyle(fontSize: 12, color: c.danger))),
                        ],
                      ),
                    ),
            ),
            const SizedBox(width: 8),
            Text(
              '$length/$kMaxAliasLength',
              style: TextStyle(
                fontSize: 12,
                color: length > kMaxAliasLength ? c.danger : c.textMuted,
                fontFeatures: kTabularFigures,
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          'ASÍ SE VERÁ (EJEMPLO)',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: c.textMuted),
        ),
        const SizedBox(height: 8),
        _Preview(alias: localError == null ? alias : 'ALIAS'),
        if (widget.editing != null) ...[
          const SizedBox(height: 10),
          Text(
            'Solo cambia en los egresos nuevos. La API key sigue igual: no tienes que actualizar tus atajos.',
            style: TextStyle(fontSize: 13, height: 1.4, color: c.textMuted),
          ),
        ],
        const SizedBox(height: 20),
        if (_bannerError != null) ...[
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(12)),
              child: Text(_bannerError!, style: TextStyle(fontSize: 14, color: c.danger)),
            ),
          ),
          const SizedBox(height: 12),
        ],
        FilledButton(
          // Con el campo vacío se puede tocar para que aparezca el error.
          onPressed: _busy || (error != null && text.isNotEmpty) ? null : _submit,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            backgroundColor: looksDisabled ? c.track : null,
            foregroundColor: looksDisabled ? c.textMuted : null,
            disabledBackgroundColor: c.track,
            disabledForegroundColor: c.textMuted,
          ),
          child: _busy
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(width: 18, height: 18, child: CircularProgressIndicator.adaptive(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Text(widget.editing == null ? 'Creando…' : 'Guardar alias'),
                  ],
                )
              : Text(widget.editing == null ? 'Crear API key' : 'Guardar alias'),
        ),
      ],
    );

    return PopScope(
      canPop: !_busy,
      child: GestureDetector(
        // Mientras crea, este detector le gana el arrastre a la hoja.
        onVerticalDragUpdate: _busy ? (_) {} : null,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: content),
        ),
      ),
    );
  }
}

/// Cómo quedará un egreso registrado con esta API key.
class _Preview extends StatelessWidget {
  const _Preview({required this.alias});

  final String alias;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final muted = TextStyle(fontSize: 12, color: c.textMuted);
    return Container(
      decoration: BoxDecoration(
        color: c.canvas,
        border: Border.all(color: c.divider),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  AccountNoteChip(color: c.noteHues[1]),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Panadería La Esquina', style: TextStyle(fontSize: 15, color: c.ink)),
                        const SizedBox(height: 2),
                        Wrap(
                          spacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: c.divider),
                              ),
                              child: Text(alias, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: c.textMuted)),
                            ),
                            Text('Nequi', style: muted),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(r'$12.500', style: TextStyle(fontSize: 15, color: c.ink, fontFeatures: kTabularFigures)),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: c.divider),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            child: Text.rich(
              TextSpan(
                text: 'Descripción: ',
                children: [
                  TextSpan(
                    text: '[$alias]: Panadería La Esquina',
                    style: const TextStyle(fontFamily: 'Menlo', fontFamilyFallback: ['Courier', 'monospace']),
                  ),
                ],
              ),
              style: muted,
            ),
          ),
        ],
      ),
    );
  }
}
