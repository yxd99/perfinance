import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/models/receivable.dart';
import 'package:perfinance/data/repositories/receivable_repository.dart';
import 'package:perfinance/features/auth/auth_provider.dart';
import 'package:perfinance/features/receivables/receivable_form_screen.dart';
import 'package:perfinance/features/receivables/receivable_notification_service.dart';
import 'package:perfinance/services/sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import '../../helpers/db_helper.dart';

class _FakeRepository implements ReceivableRepository {
  final inserted = <Receivable>[];

  @override
  Future<void> insert(Receivable r) async => inserted.add(r);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// La subida previa al aviso no termina hasta completar [push].
class _SlowSyncService implements SyncService {
  final push = Completer<bool>();

  @override
  Future<bool> pushBeforeNotify(String receivableId, {Duration timeout = const Duration(seconds: 10)}) => push.future;

  @override
  Future<void> pushPendingIfOnline() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeNotifier implements ReceivableNotificationService {
  final sent = <ReceivableNotificationPayload>[];

  @override
  Future<NotificationResult> notify(ReceivableNotificationPayload payload) async {
    sent.add(payload);
    return NotificationResult.sent;
  }
}

void main() {
  testWidgets('leaving the screen during the sync still sends the notice', (tester) async {
    final repo = _FakeRepository();
    final sync = _SlowSyncService();
    final notifier = _FakeNotifier();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          receivableRepositoryProvider.overrideWithValue(repo),
          syncServiceProvider.overrideWithValue(sync),
          receivableNotificationServiceProvider.overrideWithValue(notifier),
          authStateProvider.overrideWith(
            (ref) => Stream.value(const User(id: 'u1', appMetadata: {}, userMetadata: {}, aud: '', createdAt: '')),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const ReceivableFormScreen()),
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Nombre del responsable'), 'Juan');
    await tester.enterText(find.widgetWithText(TextFormField, 'Email (opcional)'), 'juan@example.com');
    await tester.enterText(find.widgetWithText(TextFormField, 'Monto total adeudado'), '1000');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(repo.inserted, hasLength(1));
    expect(notifier.sent, isEmpty, reason: 'waits for the sync');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ReceivableFormScreen), findsNothing);
    sync.push.complete(false);
    await tester.pumpAndSettle();

    expect(notifier.sent.single.receivableId, repo.inserted.single.id);
    expect(notifier.sent.single.synced, isFalse);
    expect(tester.takeException(), isNull);
  });

  group('ReceivableFormScreen', () {
    late ProviderContainer container;
    late ReceivableRepository repo;

    setUp(() async {
      final db = await openTestDatabase();
      repo = ReceivableRepository(null, dbOverride: db);
      container = ProviderContainer(
        overrides: [
          receivableRepositoryProvider.overrideWithValue(repo),
        ],
      );
    });

    tearDown(() => container.dispose());

    Widget buildScreen({Receivable? edit}) => UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: ReceivableFormScreen(editReceivable: edit)),
        );

    testWidgets('renders responsible name, description, email, and amount fields', (tester) async {
      await tester.pumpWidget(buildScreen());
      expect(find.text('Nombre del responsable'), findsOneWidget);
      expect(find.text('Descripción (opcional)'), findsOneWidget);
      expect(find.text('Email (opcional)'), findsOneWidget);
      expect(find.text('Monto total adeudado'), findsOneWidget);
    });

    testWidgets('AppBar shows "Nuevo cobro" for create mode', (tester) async {
      await tester.pumpWidget(buildScreen());
      expect(find.text('Nuevo cobro'), findsOneWidget);
    });

    testWidgets('shows validation error when name is empty on submit', (tester) async {
      await tester.pumpWidget(buildScreen());
      await tester.tap(find.text('Guardar'));
      await tester.pump();
      expect(find.text('Ingresa el nombre del responsable'), findsOneWidget);
    });

    testWidgets('shows email validation error on invalid format', (tester) async {
      await tester.pumpWidget(buildScreen());
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email (opcional)'),
        'not-an-email',
      );
      await tester.tap(find.text('Guardar'));
      await tester.pump();
      expect(find.textContaining('Email inválido'), findsOneWidget);
    });

    testWidgets('rejects an email with spaces or an empty domain label', (tester) async {
      await tester.pumpWidget(buildScreen());
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email (opcional)'),
        'juan perez@gmail..com',
      );
      await tester.tap(find.text('Guardar'));
      await tester.pump();
      expect(find.textContaining('Email inválido'), findsOneWidget);
    });

    testWidgets('shows "Guardar" FilledButton', (tester) async {
      await tester.pumpWidget(buildScreen());
      expect(find.widgetWithText(FilledButton, 'Guardar'), findsOneWidget);
    });

    testWidgets('shows caption below email field', (tester) async {
      await tester.pumpWidget(buildScreen());
      expect(find.textContaining('notificarle los cobros'), findsOneWidget);
    });

    testWidgets('edit saves responsible name and description', (tester) async {
      final original = Receivable(
        id: 'r1',
        userId: 'u1',
        debtorName: 'Juan',
        totalAmount: 100000,
      );
      await tester.runAsync(() => repo.insert(original));
      await tester.pumpWidget(buildScreen(edit: original));

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nombre del responsable'),
        'Juan Pérez',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Descripción (opcional)'),
        '  Préstamo para el carro  ',
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Guardar'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();

      final saved = await tester.runAsync(() => repo.getById('r1'));
      expect(saved!.debtorName, 'Juan Pérez');
      expect(saved.description, 'Préstamo para el carro');
    });

    testWidgets('edit clears description when left blank', (tester) async {
      final original = Receivable(
        id: 'r2',
        userId: 'u1',
        debtorName: 'Ana',
        totalAmount: 50000,
        description: 'Almuerzo',
      );
      await tester.runAsync(() => repo.insert(original));
      await tester.pumpWidget(buildScreen(edit: original));

      expect(find.text('Almuerzo'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Descripción (opcional)'),
        '   ',
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Guardar'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();

      final saved = await tester.runAsync(() => repo.getById('r2'));
      expect(saved!.description, isNull);
    });
  });
}
