import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/features/api_keys/api_keys_screen.dart';
import 'package:perfinance/features/api_keys/api_keys_service.dart';
import 'package:perfinance/services/connectivity_sync.dart';

import 'fake_api_keys_service.dart';

var _online = true;

Widget _app(FakeApiKeysService service, {ThemeData? theme}) => ProviderScope(
      overrides: [
        apiKeysServiceProvider.overrideWithValue(service),
        isOnlineProvider.overrideWith((ref) async => _online),
        connectivityStatusProvider.overrideWith((ref) => const Stream<List<ConnectivityResult>>.empty()),
      ],
      child: MaterialApp(theme: theme ?? AppTheme.light, home: const ApiKeysScreen()),
    );

void _phone(WidgetTester tester, {double width = 390, double height = 844}) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pump(WidgetTester tester, FakeApiKeysService service) async {
  await tester.pumpWidget(_app(service));
  await tester.pumpAndSettle();
}

Future<void> _openForm(WidgetTester tester) async {
  await tester.scrollUntilVisible(find.text('Crear API key'), 100, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(find.text('Crear API key'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Crear API key'));
  await tester.pumpAndSettle();
}

final _submit = find.descendant(of: find.byType(BottomSheet), matching: find.byType(FilledButton));

Future<void> _create(WidgetTester tester, String alias) async {
  await _openForm(tester);
  await tester.enterText(find.byType(TextField), alias);
  await tester.pump();
  await tester.ensureVisible(_submit);
  await tester.tap(_submit);
  await tester.pumpAndSettle();
}

/// Registra lo que se manda al portapapeles.
List<String> _clipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return copied;
}

void main() {
  setUp(() => _online = true);

  testWidgets('lista las API keys, la forma de usarlas y la opción de crear', (tester) async {
    _phone(tester, height: 1400);
    await _pump(tester, FakeApiKeysService([key('WALLET', legacy: true), key('CASA', hint: '5678')]));

    expect(find.text('Con una API key, un atajo o una automatización registra egresos sin abrir la app.'), findsOneWidget);
    expect(find.text('TUS API KEYS'), findsOneWidget);
    expect(find.text('WALLET'), findsOneWidget);
    expect(find.textContaining('••••5678', findRichText: true), findsOneWidget);
    expect(find.textContaining('Sin usar', findRichText: true), findsNWidgets(2));
    expect(find.text('Crear API key'), findsOneWidget);
    expect(find.text('CÓMO USARLA'), findsOneWidget);
    expect(find.text('URL (método POST)'), findsOneWidget);
    expect(find.text('Bearer TU_API_KEY'), findsOneWidget);
    expect(find.text('«card» es el nombre de la tarjeta o cuenta con la que pagaste.'), findsOneWidget);
  });

  testWidgets('copia el encabezado', (tester) async {
    _phone(tester, height: 1400);
    final copied = _clipboard(tester);
    await _pump(tester, FakeApiKeysService([key('CASA')]));
    await tester.tap(find.byTooltip('Copiar encabezado'));
    await tester.pumpAndSettle();
    expect(copied, ['Bearer TU_API_KEY']);
  });

  testWidgets('sin API keys invita a crear la primera', (tester) async {
    await _pump(tester, FakeApiKeysService());
    expect(find.text('Todavía no tienes API keys'), findsOneWidget);
    expect(
      find.text('Crea una para registrar egresos desde un atajo o una automatización, sin abrir la app.'),
      findsOneWidget,
    );
    expect(find.text('Crear API key'), findsOneWidget);
  });

  testWidgets('mientras carga lo dice', (tester) async {
    final gate = Completer<bool>();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiKeysServiceProvider.overrideWithValue(FakeApiKeysService()),
        isOnlineProvider.overrideWith((ref) => gate.future),
        connectivityStatusProvider.overrideWith((ref) => const Stream<List<ConnectivityResult>>.empty()),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const ApiKeysScreen()),
    ));
    await tester.pump();
    expect(find.text('Cargando tus API keys…'), findsOneWidget);
  });

  testWidgets('si falla la carga lo dice y deja reintentar', (tester) async {
    final service = FakeApiKeysService([key('CASA')])..listError = const ApiKeyException(ApiKeyError.unknown);
    await _pump(tester, service);
    expect(find.text('No pudimos cargar tus API keys'), findsOneWidget);
    expect(find.text('Algo falló al consultar la nube. Intenta de nuevo.'), findsOneWidget);

    service.listError = null;
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('CASA'), findsOneWidget);
  });

  testWidgets('sin conexión no muestra el error y se recupera al reintentar', (tester) async {
    _online = false;
    final service = FakeApiKeysService([key('CASA')]);
    await _pump(tester, service);
    expect(find.text('Sin conexión'), findsOneWidget);
    expect(
      find.text('Para ver o cambiar tus API keys necesitas internet. Las que ya creaste siguen funcionando.'),
      findsOneWidget,
    );
    expect(service.listCalls, 0);

    _online = true;
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('CASA'), findsOneWidget);
  });

  testWidgets('en el límite avisa y no ofrece crear', (tester) async {
    await _pump(tester, FakeApiKeysService([for (var i = 0; i < 10; i++) key('K$i')]));
    expect(
      find.text(
          'Llegaste al máximo de 10 API keys. Elimina una para crear otra. La que ya tenías para Apple Wallet no cuenta.'),
      findsOneWidget,
    );
    expect(find.text('Crear API key'), findsNothing);
  });

  group('crear', () {
    testWidgets('pone mayúsculas, muestra el ejemplo y cuenta', (tester) async {
      _phone(tester);
      await _pump(tester, FakeApiKeysService([key('WALLET')]));
      await _openForm(tester);
      expect(find.text('Descripción: [ALIAS]: Panadería La Esquina', findRichText: true), findsOneWidget);
      expect(find.text('0/24'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'casa');
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'CASA');
      expect(find.text('4/24'), findsOneWidget);
      expect(find.text('Hasta 24 caracteres. Sin corchetes [ ].'), findsOneWidget);
      expect(find.text('Descripción: [CASA]: Panadería La Esquina', findRichText: true), findsOneWidget);
    });

    testWidgets('valida en el teléfono sin llamar al servidor', (tester) async {
      _phone(tester);
      final service = FakeApiKeysService([key('WALLET')]);
      await _pump(tester, service);
      await _openForm(tester);
      expect(find.text('Escribe un alias para esta API key.'), findsNothing);
      await tester.tap(_submit);
      await tester.pump();
      expect(find.text('Escribe un alias para esta API key.'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'wallet');
      await tester.pump();
      expect(find.text('Ya tienes una API key llamada WALLET.'), findsOneWidget);
      await tester.tap(_submit);
      await tester.pump();
      expect(service.createCalls, isEmpty);
    });

    testWidgets('al crear abre el secreto con el alias que devolvió el servidor', (tester) async {
      _phone(tester);
      final service = FakeApiKeysService([key('WALLET')])..serverAlias = 'CASA NORMALIZADA';
      await _pump(tester, service);
      await _create(tester, ' casa   uno ');

      expect(service.createCalls, ['CASA UNO']);
      expect(find.text('API key creada'), findsOneWidget);
      expect(find.text('API KEY DE CASA NORMALIZADA'), findsOneWidget);
      expect(find.text(kSecret), findsOneWidget);
    });

    for (final (error, message) in [
      (ApiKeyError.invalidAlias, 'El alias no es válido. Usa de 1 a 24 caracteres, sin corchetes.'),
      (ApiKeyError.aliasTaken, 'Ya tienes una API key llamada CASA.'),
      (ApiKeyError.keyLimitReached, 'Llegaste al máximo de 10 API keys. Elimina una para crear otra.'),
      (ApiKeyError.unknown, 'No pudimos crear la API key. Revisa tu conexión e intenta de nuevo.'),
      (ApiKeyError.invalidUtcOffset, 'No pudimos crear la API key. Revisa tu conexión e intenta de nuevo.'),
    ]) {
      testWidgets('muestra el error del servidor $error y conserva lo escrito', (tester) async {
        _phone(tester);
        final service = FakeApiKeysService([key('WALLET')])..createError = ApiKeyException(error);
        await _pump(tester, service);
        await _create(tester, 'casa');

        expect(find.text(message), findsOneWidget);
        expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'CASA');
      });
    }

    testWidgets('mientras crea, un doble toque envía una sola petición y no se puede cerrar', (tester) async {
      _phone(tester);
      final service = FakeApiKeysService([key('WALLET')])..gate = Completer<void>();
      await _pump(tester, service);
      await _openForm(tester);
      await tester.enterText(find.byType(TextField), 'casa');
      await tester.pump();
      await tester.tap(_submit);
      await tester.tap(_submit);
      await tester.pump();
      expect(find.text('Creando…'), findsOneWidget);
      expect(service.createCalls, ['CASA']);

      await tester.tapAt(const Offset(10, 10));
      await tester.binding.handlePopRoute();
      await tester.drag(find.text('Nueva API key'), const Offset(0, 600));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Creando…'), findsOneWidget);

      service.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text(kSecret), findsOneWidget);
    });

    testWidgets('si se pierde la respuesta pero la API key quedó creada, lo dice', (tester) async {
      _phone(tester);
      final service = FakeApiKeysService([key('WALLET')])
        ..createError = const ApiKeyException(ApiKeyError.timeout)
        ..createdBeforeError = true;
      await _pump(tester, service);
      await _create(tester, 'casa');

      expect(find.byType(BottomSheet), findsNothing);
      expect(
        find.text('La API key CASA quedó creada, pero no pudimos mostrártela. Rótala para obtener una nueva.'),
        findsOneWidget,
      );
      expect(find.text('CASA'), findsOneWidget);
    });
  });

  group('la pantalla cambia mientras crea', () {
    const unseen = 'La API key CASA quedó creada, pero no pudimos mostrártela. Rótala para obtener una nueva.';

    Future<void> goOffline(WidgetTester tester, GoRouter router) async {
      _online = false;
      ProviderScope.containerOf(tester.element(find.byType(ApiKeysScreen))).invalidate(isOnlineProvider);
      await tester.pump();
      await tester.pump();
      expect(find.text('Sin conexión'), findsOneWidget);
    }

    // Lo que hace un deep link: reemplaza la ruta y se lleva la hoja.
    Future<void> goElsewhere(WidgetTester tester, GoRouter router) async {
      router.go('/other');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BottomSheet), findsNothing);
    }

    for (final (name, change) in [('pasa a sin conexión', goOffline), ('se va a otra ruta', goElsewhere)]) {
      for (final lost in [false, true]) {
        testWidgets('si $name, ${lost ? 'avisa que quedó creada' : 'muestra el secreto'}', (tester) async {
          _phone(tester);
          final service = FakeApiKeysService([key('WALLET')])..gate = Completer<void>();
          if (lost) {
            service
              ..createError = const ApiKeyException(ApiKeyError.timeout)
              ..createdBeforeError = true;
          }
          final router = GoRouter(routes: [
            GoRoute(path: '/', builder: (_, __) => const ApiKeysScreen()),
            GoRoute(path: '/other', builder: (_, __) => const Scaffold(body: Text('otra'))),
          ]);
          addTearDown(router.dispose);
          await tester.pumpWidget(ProviderScope(
            overrides: [
              apiKeysServiceProvider.overrideWithValue(service),
              isOnlineProvider.overrideWith((ref) async => _online),
              connectivityStatusProvider.overrideWith((ref) => const Stream<List<ConnectivityResult>>.empty()),
            ],
            child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
          ));
          await tester.pumpAndSettle();
          await _openForm(tester);
          await tester.enterText(find.byType(TextField), 'casa');
          await tester.pump();
          await tester.tap(_submit);
          await tester.pump();

          await change(tester, router);
          service.gate!.complete();
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byType(BottomSheet), findsNothing);
          expect(find.text(kSecret), lost ? findsNothing : findsOneWidget);
          expect(find.text(unseen), lost ? findsOneWidget : findsNothing);
        });
      }
    }
  });

  group('secreto', () {
    Future<void> open(WidgetTester tester, {double width = 390}) async {
      _phone(tester, width: width);
      await _pump(tester, FakeApiKeysService([key('WALLET')]));
      await _create(tester, 'casa');
    }

    testWidgets('los 64 caracteres caben en 360 px y se pueden seleccionar', (tester) async {
      await open(tester, width: 360);
      expect(tester.takeException(), isNull);
      final secret = find.widgetWithText(SelectableText, kSecret);
      expect(secret, findsOneWidget);
      expect(tester.getRect(secret).right, lessThanOrEqualTo(360 - 16));
    });

    testWidgets('copia el secreto exacto y después deja salir sin preguntar', (tester) async {
      final copied = _clipboard(tester);
      await open(tester);
      await tester.tap(find.text('Copiar API key'));
      await tester.pumpAndSettle();
      expect(copied, [kSecret]);
      expect(find.text('Copiada'), findsOneWidget);

      await tester.tap(find.text('Listo'));
      await tester.pumpAndSettle();
      expect(find.text('¿Salir sin copiar?'), findsNothing);
      expect(find.text(kSecret), findsNothing);
      expect(find.text('CASA'), findsOneWidget);
    });

    for (final (name, leave) in <(String, Future<void> Function(WidgetTester))>[
      ('«Listo»', (t) => t.tap(find.text('Listo'))),
      ('el gesto de atrás', (t) async => t.binding.handlePopRoute()),
    ]) {
      testWidgets('salir sin copiar por $name pregunta antes', (tester) async {
        await open(tester);
        await leave(tester);
        await tester.pumpAndSettle();
        expect(find.text('¿Salir sin copiar?'), findsOneWidget);
        expect(
          find.text('No vas a poder ver esta API key otra vez. Si no la guardaste, tendrás que rotarla.'),
          findsOneWidget,
        );

        await tester.tap(find.text('Seguir aquí'));
        await tester.pumpAndSettle();
        expect(find.text(kSecret), findsOneWidget);

        await leave(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Salir'));
        await tester.pumpAndSettle();
        expect(find.text(kSecret), findsNothing);
        expect(find.text('API key creada'), findsNothing);
      });
    }
  });

  testWidgets('texto grande en 360 px no se desborda', (tester) async {
    _phone(tester, width: 360, height: 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_app(FakeApiKeysService([key('AUTOMATIZACIÓN DEL BANCO', hint: '9012')]), theme: AppTheme.dark));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _create(tester, 'casa');
    expect(tester.takeException(), isNull);
    expect(find.text(kSecret), findsOneWidget);
  });
}
