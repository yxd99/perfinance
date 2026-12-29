import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:perfinance/core/theme/app_theme.dart';
import 'package:perfinance/data/models/payment_method.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:perfinance/features/wallet_shortcut/wallet_shortcut_screen.dart';
import 'package:perfinance/services/sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Servidor de mentira: ninguna petición sale de la prueba.
final _requests = <String>[];
final _assignBodies = <Object?>[];
var _cards = <Map<String, Object?>>[];
var _loadFails = false;
var _assignFails = false;

Future<http.Response> _server(http.Request request) async {
  final name = request.url.pathSegments.last;
  _requests.add(name);
  http.Response json(Object? body, [int status = 200]) =>
      http.Response(jsonEncode(body), status, request: request, headers: {'content-type': 'application/json'});
  if (name == 'wallet_cards') {
    return _loadFails ? json({'message': 'boom'}, 400) : json(_cards);
  }
  if (name == 'assign_wallet_card') {
    _assignBodies.add(jsonDecode(request.body));
    if (_assignFails) return json({'message': 'boom'}, 400);
    _cards = [
      {..._cards.single, 'payment_type': 'payment_method', 'payment_ref': 'm1'},
    ];
    return json(2);
  }
  return json({'message': 'inesperada'}, 400);
}

class _FakeSync extends Fake implements SyncService {
  var calls = 0;

  @override
  Future<void> syncNow({bool silent = false}) async => calls++;
}

/// La respuesta se decodifica fuera del reloj falso de la prueba.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<_FakeSync> _pump(WidgetTester tester, {Size size = const Size(390, 1400)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final sync = _FakeSync();
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => const WalletShortcutScreen()),
    GoRoute(path: '/api-keys', builder: (_, __) => const Scaffold(body: Text('pantalla de API keys'))),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      syncServiceProvider.overrideWithValue(sync),
      activeCreditCardsListProvider.overrideWith((ref) async => []),
      paymentMethodsListProvider.overrideWith(
        (ref) async => [PaymentMethod(id: 'm1', userId: 'u', name: 'Nequi', type: 'debit')],
      ),
    ],
    child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
  ));
  await _settle(tester);
  return sync;
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://ejemplo.supabase.co',
      publishableKey: 'prueba',
      httpClient: MockClient(_server),
      authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false),
    );
  });

  setUp(() {
    _requests.clear();
    _assignBodies.clear();
    _cards = [
      {'name_key': 'visa', 'wallet_name': 'Visa de Wallet', 'payment_type': null, 'payment_ref': null},
    ];
    _loadFails = false;
    _assignFails = false;
  });

  testWidgets('el enlace «API keys» abre esa pantalla', (tester) async {
    await _pump(tester);
    expect(find.text('Crea o rota la que usa tu atajo'), findsOneWidget);
    await tester.tap(find.text('API keys'));
    await _settle(tester);
    expect(find.text('pantalla de API keys'), findsOneWidget);
  });

  testWidgets('explica el atajo con la API key y ya no genera tokens', (tester) async {
    await _pump(tester);
    expect(find.textContaining('oken'), findsNothing);
    for (final text in [
      'Registra un egreso cada vez que pagas con Apple Wallet. En Egresos aparece como «[WALLET]: comercio», '
          'con el alias de tu API key. Los anteriores siguen como «[Wallet]: comercio».',
      'En Atajos → Automatización, abre la automatización «Transaction» de Wallet y elige «Run Immediately».',
      'Borra «Open URL» y agrega «Get Contents of URL» con la URL de arriba.',
      'Method: POST. En Headers agrega «Authorization» con «Bearer » seguido de tu API key.',
      'Request Body: JSON con tres campos de texto: amount, merchant y card.',
      'En cada campo elige «Shortcut Input» y selecciona Amount, Merchant y Card.',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('6.'), findsNothing);
    expect(_requests, ['wallet_cards']);
  });

  test('nada en lib/ llama a create_shortcut_token', () {
    final offenders = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && f.readAsStringSync().contains('create_shortcut_token'))
        .map((f) => f.path);
    expect(offenders, isEmpty);
  });

  testWidgets('carga las tarjetas de Wallet y asigna una', (tester) async {
    final sync = await _pump(tester);
    expect(find.text('Visa de Wallet'), findsOneWidget);
    expect(find.text('Sin asignar: elige a qué corresponde'), findsOneWidget);

    await tester.tap(find.byType(DropdownButton<String>));
    await _settle(tester);
    await tester.tap(find.text('Cuenta: Nequi').last);
    await _settle(tester);

    expect(_assignBodies, [
      {'p_name_key': 'visa', 'p_payment_type': 'payment_method', 'p_payment_ref': 'm1'},
    ]);
    expect(find.text('Tarjeta asignada. Egresos corregidos: 2'), findsOneWidget);
    expect(sync.calls, 1);
    expect(tester.widget<DropdownButton<String>>(find.byType(DropdownButton<String>)).value, 'payment_method|m1');
  });

  testWidgets('si no carga lo dice y deja reintentar', (tester) async {
    _loadFails = true;
    await _pump(tester);
    expect(find.text('No se pudieron cargar las tarjetas de Wallet. Revisa la conexión.'), findsOneWidget);
    _loadFails = false;
    await tester.tap(find.text('Reintentar'));
    await _settle(tester);
    expect(find.text('Visa de Wallet'), findsOneWidget);
  });

  testWidgets('si la asignación falla lo dice', (tester) async {
    _assignFails = true;
    final sync = await _pump(tester);
    await tester.tap(find.byType(DropdownButton<String>));
    await _settle(tester);
    await tester.tap(find.text('Cuenta: Nequi').last);
    await _settle(tester);
    expect(find.text('No se pudo asignar la tarjeta. Intenta de nuevo.'), findsOneWidget);
    expect(sync.calls, 0);
  });

  testWidgets('texto grande en 360 px no se desborda', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pump(tester, size: const Size(360, 640));
    expect(tester.takeException(), isNull);
    final list = find.byType(Scrollable).first;
    for (final text in ['Crea o rota la que usa tu atajo', 'Visa de Wallet', '5.']) {
      await tester.scrollUntilVisible(find.text(text), 200, scrollable: list);
      expect(tester.takeException(), isNull);
    }
  });
}
