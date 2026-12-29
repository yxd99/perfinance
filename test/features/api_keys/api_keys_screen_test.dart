import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/core/widgets/row_actions_button.dart';
import 'package:perfinance/features/api_keys/api_key.dart';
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

Future<void> _action(WidgetTester tester, String alias, String action) async {
  final button = find.byWidgetPredicate((w) => w is RowActionsButton && w.title == alias);
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(action));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

Future<void> _goOffline(WidgetTester tester, GoRouter router) async {
  _online = false;
  ProviderScope.containerOf(tester.element(find.byType(ApiKeysScreen))).invalidate(isOnlineProvider);
  await tester.pump();
  await tester.pump();
  expect(find.text('Sin conexión'), findsOneWidget);
}

/// Lo que hace un deep link: reemplaza la ruta y se lleva lo que tenía encima.
Future<void> _goElsewhere(WidgetTester tester, GoRouter router) async {
  router.go('/other');
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  expect(find.byType(ApiKeysScreen), findsNothing);
}

Future<GoRouter> _pumpRouter(WidgetTester tester, FakeApiKeysService service) async {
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
  return router;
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

    for (final (name, change) in [('pasa a sin conexión', _goOffline), ('se va a otra ruta', _goElsewhere)]) {
      for (final lost in [false, true]) {
        testWidgets('si $name, ${lost ? 'avisa que quedó creada' : 'muestra el secreto'}', (tester) async {
          _phone(tester);
          final service = FakeApiKeysService([key('WALLET')])..gate = Completer<void>();
          if (lost) {
            service
              ..createError = const ApiKeyException(ApiKeyError.timeout)
              ..createdBeforeError = true;
          }
          final router = await _pumpRouter(tester, service);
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

  group('menú', () {
    testWidgets('cada API key, también la heredada, ofrece las tres acciones', (tester) async {
      await _pump(tester, FakeApiKeysService([key('WALLET', legacy: true), key('CASA')]));
      for (final alias in ['WALLET', 'CASA']) {
        await tester.tap(find.byWidgetPredicate((w) => w is RowActionsButton && w.title == alias));
        await tester.pumpAndSettle();
        for (final action in ['Editar alias', 'Rotar API key', 'Eliminar', 'Cancelar']) {
          expect(find.text(action), findsOneWidget);
        }
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
      }
    });
  });

  group('editar alias', () {
    Future<FakeApiKeysService> open(WidgetTester tester) async {
      _phone(tester);
      final service = FakeApiKeysService([key('WALLET', id: '1', legacy: true), key('CASA', id: '2')]);
      await _pump(tester, service);
      await _action(tester, 'CASA', 'Editar alias');
      return service;
    }

    Future<void> save(WidgetTester tester, String alias) async {
      await tester.enterText(find.byType(TextField), alias);
      await tester.pump();
      await tester.tap(_submit);
      await tester.pumpAndSettle();
    }

    testWidgets('parte del alias actual, que no cuenta como repetido', (tester) async {
      await open(tester);
      expect(find.text('Guardar alias'), findsOneWidget);
      expect(
        find.text('Solo cambia en los egresos nuevos. La API key sigue igual: no tienes que actualizar tus atajos.'),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'CASA');
      expect(find.text('Ya tienes una API key llamada CASA.'), findsNothing);

      await tester.enterText(find.byType(TextField), 'wallet');
      await tester.pump();
      expect(find.text('Ya tienes una API key llamada WALLET.'), findsOneWidget);
    });

    testWidgets('cambia solo el alias y recarga la lista', (tester) async {
      final service = await open(tester);
      await save(tester, 'servidor casa');
      expect(service.renameCalls, [('2', 'SERVIDOR CASA')]);
      expect(service.rotateCalls, isEmpty);
      expect(service.createCalls, isEmpty);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('SERVIDOR CASA'), findsOneWidget);
    });

    testWidgets('sin cambios cierra sin llamar al servidor', (tester) async {
      final service = await open(tester);
      await tester.tap(_submit);
      await tester.pumpAndSettle();
      expect(service.renameCalls, isEmpty);
      expect(find.byType(BottomSheet), findsNothing);
    });

    for (final (error, message) in [
      (ApiKeyError.invalidAlias, 'El alias no es válido. Usa de 1 a 24 caracteres, sin corchetes.'),
      (ApiKeyError.aliasTaken, 'Ya tienes una API key llamada OTRA.'),
      (ApiKeyError.unknown, 'No pudimos guardar el alias. Revisa tu conexión e intenta de nuevo.'),
      (ApiKeyError.timeout, 'No pudimos guardar el alias. Revisa tu conexión e intenta de nuevo.'),
    ]) {
      testWidgets('muestra el error del servidor $error', (tester) async {
        final service = await open(tester);
        service.actionError = ApiKeyException(error);
        await save(tester, 'otra');
        expect(find.text(message), findsOneWidget);
        expect(find.byType(BottomSheet), findsOneWidget);
      });
    }

    testWidgets('si ya no existe lo dice y recarga la lista', (tester) async {
      final service = await open(tester);
      service.actionError = const ApiKeyException(ApiKeyError.keyNotFound);
      service.keys = [key('WALLET', id: '1')];
      await save(tester, 'otra');
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Esta API key ya no existe'), findsOneWidget);
      expect(find.text('Puede que la hayas eliminado desde otro dispositivo. Vamos a actualizar tu lista.'), findsOneWidget);
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(find.text('CASA'), findsNothing);
    });
  });

  for (final (action, title, body, confirm, progress, failure) in [
    (
      'Rotar API key',
      '¿Rotar la API key CASA?',
      'La actual deja de funcionar de inmediato. Los atajos y automatizaciones que la usen no registrarán egresos '
          'hasta que pegues la nueva. Los egresos ya creados se quedan.',
      'Rotar',
      'Rotando…',
      'No pudimos confirmar la rotación. Intenta de nuevo. Si un atajo deja de funcionar, rota otra vez y pega la nueva.',
    ),
    (
      'Eliminar',
      '¿Eliminar la API key CASA?',
      'Deja de funcionar de inmediato. Los atajos y automatizaciones que la usen no registrarán más egresos. '
          'Los egresos ya creados se quedan.',
      'Eliminar',
      'Eliminando…',
      'No pudimos confirmar que se eliminó. Revisa tu conexión e intenta de nuevo.',
    ),
  ]) {
    group('confirmar «$action»', () {
      List<String> calls(FakeApiKeysService s) => confirm == 'Rotar' ? s.rotateCalls : s.deleteCalls;

      Future<FakeApiKeysService> open(WidgetTester tester) async {
        _phone(tester);
        final service = FakeApiKeysService([key('WALLET', id: '1'), key('CASA', id: '2')]);
        await _pump(tester, service);
        await _action(tester, 'CASA', action);
        return service;
      }

      testWidgets('pide confirmación y cancelar no hace nada', (tester) async {
        final service = await open(tester);
        expect(find.text(title), findsOneWidget);
        expect(find.text(body), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(calls(service), isEmpty);
        expect(find.byType(AlertDialog), findsNothing);
      });

      testWidgets('un doble toque envía una petición y no se puede cerrar', (tester) async {
        final service = await open(tester);
        service.gate = Completer<void>();
        await tester.tap(find.text(confirm));
        await tester.tap(find.text(confirm));
        await tester.pump();
        expect(find.text(progress), findsOneWidget);
        expect(find.text('Cancelar'), findsNothing);
        await tester.tapAt(const Offset(10, 10));
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(progress), findsOneWidget);
        expect(calls(service), ['2']);
        service.gate!.complete();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
      });

      testWidgets('si falla queda abierto, recarga la lista y deja reintentar', (tester) async {
        final service = await open(tester);
        service.actionError = const ApiKeyException(ApiKeyError.timeout);
        final loads = service.listCalls;
        await tester.tap(find.text(confirm));
        await tester.pumpAndSettle();
        expect(find.text(failure), findsOneWidget);
        expect(service.listCalls, loads + 1);

        service.actionError = null;
        await tester.tap(find.text('Reintentar'));
        await tester.pumpAndSettle();
        expect(calls(service), ['2', '2']);
        expect(find.byType(AlertDialog), findsNothing);
      });

      testWidgets('si ya no existe lo dice y recarga la lista', (tester) async {
        final service = await open(tester);
        service.actionError = const ApiKeyException(ApiKeyError.keyNotFound);
        service.keys = [key('WALLET', id: '1')];
        await tester.tap(find.text(confirm));
        await tester.pumpAndSettle();
        expect(find.text('Esta API key ya no existe'), findsOneWidget);
        await tester.tap(find.text('Entendido'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('CASA'), findsNothing);
      });
    });
  }

  testWidgets('eliminar quita la API key de la lista', (tester) async {
    await _pump(tester, FakeApiKeysService([key('WALLET', id: '1'), key('CASA', id: '2')]));
    await _action(tester, 'CASA', 'Eliminar');
    await tester.tap(find.text('Eliminar'));
    await tester.pumpAndSettle();
    expect(find.text('CASA'), findsNothing);
    expect(find.text('WALLET'), findsOneWidget);
  });

  testWidgets('al reintentar la eliminación, «ya no existe» cuenta como eliminada', (tester) async {
    final service = FakeApiKeysService([key('WALLET', id: '1'), key('CASA', id: '2')])
      ..actionError = const ApiKeyException(ApiKeyError.timeout);
    await _pump(tester, service);
    await _action(tester, 'CASA', 'Eliminar');
    await tester.tap(find.text('Eliminar'));
    await tester.pumpAndSettle();

    service.actionError = const ApiKeyException(ApiKeyError.keyNotFound);
    service.keys = [key('WALLET', id: '1')];
    // La recarga tras el fallo ya pudo quitar la fila; el diálogo sigue.
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Esta API key ya no existe'), findsNothing);
    expect(find.text('CASA'), findsNothing);
  });

  group('secreto de una rotación', () {
    testWidgets('lo muestra con su propio texto y no deja salir sin preguntar', (tester) async {
      _phone(tester);
      final copied = _clipboard(tester);
      await _pump(tester, FakeApiKeysService([key('CASA', id: '2')]));
      await _action(tester, 'CASA', 'Rotar API key');
      await tester.tap(find.text('Rotar'));
      await tester.pumpAndSettle();

      expect(find.text('API key rotada'), findsOneWidget);
      expect(
        find.text('La anterior ya no funciona. Pega esta en tus atajos; aparecerá «Sin usar» hasta que uno la use.'),
        findsOneWidget,
      );
      expect(find.text('API KEY DE CASA'), findsOneWidget);
      expect(find.text(kRotatedSecret), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('¿Salir sin copiar?'), findsOneWidget);
      await tester.tap(find.text('Seguir aquí'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copiar API key'));
      await tester.pumpAndSettle();
      expect(copied, [kRotatedSecret]);
    });

    for (final (name, change) in [('pasa a sin conexión', _goOffline), ('se va a otra ruta', _goElsewhere)]) {
      testWidgets('si la pantalla $name mientras rota, igual lo muestra', (tester) async {
        _phone(tester);
        final service = FakeApiKeysService([key('CASA', id: '2')])..gate = Completer<void>();
        final router = await _pumpRouter(tester, service);
        await _action(tester, 'CASA', 'Rotar API key');
        await tester.tap(find.text('Rotar'));
        await tester.pump();

        await change(tester, router);
        service.gate!.complete();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text(kRotatedSecret), findsOneWidget);
      });
    }
  });

  testWidgets('diálogos con texto grande en 360 px no se desbordan', (tester) async {
    _phone(tester, width: 360, height: 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final service = FakeApiKeysService([key('AUTOMATIZACIÓN DEL BANCO', id: '2')])
      ..actionError = const ApiKeyException(ApiKeyError.timeout);
    await _pump(tester, service);
    for (final (action, confirm) in [('Rotar API key', 'Rotar'), ('Eliminar', 'Eliminar')]) {
      await _action(tester, 'AUTOMATIZACIÓN DEL BANCO', action);
      await tester.ensureVisible(find.text(confirm));
      await tester.tap(find.text(confirm));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Cancelar'));
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
    }
    await _action(tester, 'AUTOMATIZACIÓN DEL BANCO', 'Editar alias');
    expect(tester.takeException(), isNull);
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

  Future<void> reload(WidgetTester tester) async {
    ProviderScope.containerOf(tester.element(find.byType(ApiKeysScreen))).invalidate(apiKeysProvider);
    await tester.pump();
  }

  group('crear sin respuesta y sin poder comprobarlo', () {
    const notice = 'La API key CASA quedó creada, pero no pudimos mostrártela. Rótala para obtener una nueva.';
    const repeated = 'Ya tienes una API key llamada CASA.';

    Future<FakeApiKeysService> lost(WidgetTester tester) async {
      _phone(tester);
      final service = FakeApiKeysService([key('OTRA')])
        ..createError = const ApiKeyException(ApiKeyError.timeout)
        ..createdBeforeError = true;
      await _pump(tester, service);
      await _openForm(tester);
      await tester.enterText(find.byType(TextField), 'casa');
      await tester.pump();
      service.listError = const ApiKeyException(ApiKeyError.timeout);
      await tester.tap(_submit);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      return service;
    }

    testWidgets('si el reintento dice «repetido», avisa que quedó creada', (tester) async {
      final service = await lost(tester);
      service
        ..createError = const ApiKeyException(ApiKeyError.aliasTaken)
        ..createdBeforeError = false;
      await tester.tap(_submit);
      await tester.pumpAndSettle();
      expect(find.text(notice), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text(repeated), findsNothing);
    });

    testWidgets('si la lista la muestra después, avisa que quedó creada', (tester) async {
      final service = await lost(tester);
      service.listError = null;
      await reload(tester);
      await tester.pumpAndSettle();
      expect(find.text(notice), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(service.createCalls, ['CASA']);
    });

    testWidgets('otro alias repetido conserva su error', (tester) async {
      final service = await lost(tester);
      service
        ..createError = const ApiKeyException(ApiKeyError.aliasTaken)
        ..createdBeforeError = false;
      await tester.enterText(find.byType(TextField), 'nueva');
      await tester.pump();
      await tester.tap(_submit);
      await tester.pumpAndSettle();
      expect(find.text('Ya tienes una API key llamada NUEVA.'), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
    });
  });

  group('lista desactualizada', () {
    const stale = 'No pudimos actualizar la lista. Puede estar desactualizada.';

    for (final (name, keys, held) in [
      ('con API keys', [key('CASA')], 'CASA'),
      ('vacía', <ApiKey>[], 'Todavía no tienes API keys'),
    ]) {
      testWidgets('$name: avisa sobre la lista anterior y deja reintentar', (tester) async {
        _phone(tester);
        final service = FakeApiKeysService(keys);
        await _pump(tester, service);
        expect(find.text(stale), findsNothing);

        service.listError = const ApiKeyException(ApiKeyError.timeout);
        await reload(tester);
        await tester.pumpAndSettle();
        expect(find.text(stale), findsOneWidget);
        expect(find.text(held), findsOneWidget);
        expect(tester.getTopLeft(find.text(stale)).dy, lessThan(tester.getTopLeft(find.text(held)).dy));

        // Mientras vuelve a cargar no se muestra.
        service
          ..listError = null
          ..listGate = Completer<void>();
        await tester.tap(find.text('Reintentar'));
        await tester.pump();
        await tester.pump();
        expect(find.text(stale), findsNothing);
        service.listGate!.complete();
        await tester.pumpAndSettle();
        expect(find.text(stale), findsNothing);
      });

      testWidgets('$name: el aviso no se desborda con texto grande en 360 px', (tester) async {
        _phone(tester, width: 360, height: 640);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final service = FakeApiKeysService(keys);
        await _pump(tester, service);
        service.listError = const ApiKeyException(ApiKeyError.timeout);
        await reload(tester);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(stale), findsOneWidget);
      });
    }
  });

  group('lector de pantalla', () {
    for (final typed in ['', 'CASA']) {
      testWidgets('el campo se anuncia como «Alias» («$typed»)', (tester) async {
        final handle = tester.ensureSemantics();
        _phone(tester);
        await _pump(tester, FakeApiKeysService([key('OTRA')]));
        await _openForm(tester);
        await tester.enterText(find.byType(TextField), typed);
        await tester.pumpAndSettle();
        final node = tester.getSemantics(find.descendant(of: find.byType(TextField), matching: find.byType(EditableText)));
        expect(node.label, 'Alias');
        expect(node.value, typed);
        handle.dispose();
      });
    }

    testWidgets('cada fila de «Cómo usarla» se lee con su valor y su botón', (tester) async {
      final handle = tester.ensureSemantics();
      _phone(tester, height: 1400);
      await _pump(tester, FakeApiKeysService([key('CASA')]));
      final spoken = [
        for (final n in tester.semantics.simulatedAccessibilityTraversal())
          n.label.isNotEmpty ? n.label : n.tooltip,
      ];
      final start = spoken.indexOf('Cómo usarla'.toUpperCase()) + 1;
      expect(spoken.sublist(start, start + 6), [
        'URL (método POST)\n/functions/v1/log-wallet-expense',
        'Copiar URL',
        'Encabezado Authorization\nBearer TU_API_KEY',
        'Copiar encabezado',
        'Cuerpo JSON\n{"amount": "25000", "merchant": "Panadería", "card": "Nequi"}',
        'Copiar cuerpo',
      ]);
      handle.dispose();
    });
  });
}
