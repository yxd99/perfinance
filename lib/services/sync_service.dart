import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/data/database/database_provider.dart';
import 'package:perfinance/data/models/card_payment.dart';
import 'package:perfinance/data/models/credit_card.dart';
import 'package:perfinance/data/models/expense.dart';
import 'package:perfinance/data/models/min_payment_config.dart';
import 'package:perfinance/data/models/payment_method.dart';
import 'package:perfinance/data/repositories/card_payment_repository.dart';
import 'package:perfinance/data/repositories/credit_card_repository.dart';
import 'package:perfinance/data/models/debt.dart';
import 'package:perfinance/data/models/debt_payment.dart';
import 'package:perfinance/data/models/automatic_payment.dart';
import 'package:perfinance/data/models/household_service.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';
import 'package:perfinance/data/repositories/debt_payment_repository.dart';
import 'package:perfinance/data/repositories/debt_repository.dart';
import 'package:perfinance/data/repositories/automatic_payment_repository.dart';
import 'package:perfinance/data/repositories/expense_repository.dart';
import 'package:perfinance/data/repositories/min_payment_config_repository.dart';
import 'package:perfinance/data/repositories/payment_method_repository.dart';
import 'package:perfinance/data/models/receivable.dart';
import 'package:perfinance/data/models/receivable_payment.dart';
import 'package:perfinance/data/repositories/receivable_payment_repository.dart';
import 'package:perfinance/data/repositories/receivable_repository.dart';
import 'package:perfinance/data/repositories/mirrored_debt_repository.dart';
import 'package:perfinance/features/auth/auth_service.dart';
import 'package:perfinance/features/automatic_payments/automatic_payments_provider.dart';
import 'package:perfinance/features/household_services/household_services_provider.dart';
import 'package:perfinance/features/credit_cards/credit_card_payments_provider.dart';
import 'package:perfinance/features/credit_cards/credit_cards_provider.dart';
import 'package:perfinance/features/dashboard/dashboard_provider.dart';
import 'package:perfinance/features/debts/debts_provider.dart';
import 'package:perfinance/features/expenses/expenses_provider.dart';
import 'package:perfinance/features/expenses/payments_provider.dart';
import 'package:perfinance/features/receivables/receivables_provider.dart';
import 'package:perfinance/features/savings/savings_provider.dart';
import 'package:perfinance/core/observability/error_reporter.dart';
import 'package:perfinance/core/utils/date_format_utils.dart';
import 'package:perfinance/services/paged_fetch.dart';
import 'package:perfinance/services/pending_changes.dart';
import 'package:perfinance/services/pull_cursor.dart';
import 'package:perfinance/services/push_decision.dart';
import 'package:perfinance/data/database/app_database.dart';
import 'package:sqflite/sqflite.dart';
import 'package:perfinance/services/reminder_scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:io';

const String _keyLastSync = 'perfinance_last_sync';

final isSyncingProvider = StateProvider<bool>((ref) => false);

/// Cambios locales que todavía no llegaron a Supabase.
final pendingChangesCountProvider = FutureProvider<int>((ref) {
  return ref.read(syncServiceProvider).pendingChangesCount();
});

final syncServiceProvider = Provider<SyncService>((ref) {
  return SyncService(ref);
});

class SyncService {
  SyncService(this._ref);
  final Ref _ref;
  bool _isSyncing = false;
  Future<void>? _fullSync;
  Completer<void>? _pushDone;
  bool _pushQueued = false;

  Future<String?> get _userId async => _ref.read(authServiceProvider).userId;
  SupabaseClient get _supabase => Supabase.instance.client;

  Future<DateTime?> getLastSync() async {
    final prefs = await SharedPreferences.getInstance();
    final s = prefs.getString(_keyLastSync);
    if (s == null) return null;
    return DateTime.tryParse(s);
  }

  Future<void> setLastSync(DateTime t) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLastSync, t.toIso8601String());
  }

  /// Elimina la preferencia de última sincronización (p. ej. al hacer logout).
  Future<void> clearLastSync() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyLastSync);
  }

  /// Cierra la base SQLite, elimina el archivo local y limpia last sync. Llamar antes de signOut.
  Future<void> clearLocalDataOnLogout() async {
    // Primero los avisos: se cancelan aunque falle lo que sigue.
    await _ref.read(reminderSchedulerProvider).endSession();
    final db = await _ref.read(databaseProvider.future);
    final path = db.path;
    await db.close();
    _ref.invalidate(databaseProvider);
    final file = File(path);
    if (await file.exists()) await file.delete();
    await clearLastSync();
  }

  /// Push + pull. Con [silent] no muestra el banner (sincronización de fondo).
  /// Si ya hay una en curso, espera esa misma: quien llama puede confiar en que
  /// al terminar los datos locales están al día.
  Future<void> syncNow({bool silent = false}) =>
      _fullSync ??= _runFullSync(silent: silent).whenComplete(() {
        _fullSync = null;
      });

  Future<void> _runFullSync({required bool silent}) async {
    while (_isSyncing) {
      await _pushDone?.future;
    }
    _isSyncing = true;
    if (!silent) _ref.read(isSyncingProvider.notifier).state = true;
    try {
      await _syncInternal();
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'sync.full');
      rethrow;
    } finally {
      _isSyncing = false;
      if (!silent) _ref.read(isSyncingProvider.notifier).state = false;
      _runQueuedPush();
    }
  }

  /// Un push pedido mientras había una sincronización en curso se ejecuta al
  /// terminar, para que ese cambio no quede esperando al próximo disparo.
  void _runQueuedPush() {
    if (!_pushQueued) return;
    _pushQueued = false;
    pushPendingIfOnline().catchError((Object e, StackTrace st) {
      ErrorReporter.capture(e, st, operation: 'sync.queued_push');
    });
  }

  /// Push pending local records to Supabase without pulling remote changes.
  /// Call this after any local write when online.
  /// Does NOT set isSyncingProvider — background pushes should not show the banner.
  Future<void> pushPendingIfOnline() async {
    if (_isSyncing) {
      _pushQueued = true;
      return;
    }
    try {
      final list = await Connectivity().checkConnectivity();
      final offline =
          list.isNotEmpty && list.every((r) => r == ConnectivityResult.none);
      if (offline) return;
      final userId = await _userId;
      if (userId == null) return;
      // Otra pudo empezar mientras se revisaba la conexión.
      if (_isSyncing) {
        _pushQueued = true;
        return;
      }
      _isSyncing = true;
      final done = _pushDone = Completer<void>();
      try {
        await _push(userId);
      } finally {
        _isSyncing = false;
        _pushDone = null;
        done.complete();
        _runQueuedPush();
      }
    } finally {
      _ref.invalidate(pendingChangesCountProvider);
    }
  }

  /// Sube lo pendiente antes de pedir un aviso por correo, que el servidor arma
  /// con los datos de la nube. Devuelve si la deuda [receivableId] y sus cobros
  /// quedaron subidos; si no, el servidor deja el aviso en espera. No lanza ni
  /// espera la subida más de [timeout].
  Future<bool> pushBeforeNotify(String receivableId, {Duration timeout = const Duration(seconds: 10)}) async {
    try {
      await pushPendingIfOnline().timeout(timeout);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'sync.push_before_notify');
    }
    try {
      return await isReceivableSynced(await _ref.read(databaseProvider.future), receivableId);
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'sync.check_before_notify');
      return false;
    }
  }

  Future<int> pendingChangesCount() async {
    final db = await _ref.read(databaseProvider.future);
    return countPendingChanges(db);
  }

  /// Intenta subir lo pendiente y devuelve cuántos cambios siguen sin subir.
  /// Usar antes de borrar la base local: lo que quede pendiente se perdería.
  Future<int> pushAndCountPending() async {
    try {
      await pushPendingIfOnline();
    } catch (e, st) {
      ErrorReporter.capture(e, st, operation: 'sync.push_before_logout');
    }
    return pendingChangesCount();
  }

  Future<void> _syncInternal() async {
    final userId = await _userId;
    if (userId == null) return;

    await _push(userId);
    await _pull(userId);
    // Los básicos se crean solo después de bajar la nube, así un teléfono nuevo
    // no pisa los servicios que se editaron en otro.
    if (await _ref.read(householdServiceRepositoryProvider).ensureBasics(userId)) {
      await _push(userId);
    }
    await setLastSync(DateTime.now());

    _ref.invalidate(expensesListProvider);
    _ref.invalidate(paymentsProvider);
    _ref.invalidate(cardPaymentsByCardProvider);
    _ref.invalidate(creditCardsListProvider);
    _ref.invalidate(debtsListProvider);
    _ref.invalidate(paymentMethodsListProvider);
    _ref.invalidate(automaticPaymentsListProvider);
    _ref.invalidate(receivablesListProvider);
    _ref.invalidate(dashboardDebtProvider);
    _ref.invalidate(dashboardUsageProvider);
    _ref.invalidate(dashboardComparisonProvider);
    _ref.invalidate(dashboardAutomaticPaymentsSummaryProvider);
    refreshServices(_ref.invalidate);
  }

  void _reportPushError(
    Object error,
    StackTrace stackTrace,
    String table,
    String recordId,
    String syncStatus,
  ) {
    ErrorReporter.capture(
      error,
      stackTrace,
      operation: 'sync.push',
      details: {
        'table': table,
        'record_id': recordId,
        'sync_status': syncStatus,
      },
    );
  }

  Future<void> _push(String userId) async {
    final ccRepo = _ref.read(creditCardRepositoryProvider);
    final pmRepo = _ref.read(paymentMethodRepositoryProvider);
    final expRepo = _ref.read(expenseRepositoryProvider);
    final payRepo = _ref.read(cardPaymentRepositoryProvider);
    final minRepo = _ref.read(minPaymentConfigRepositoryProvider);

    final debtRepo = _ref.read(debtRepositoryProvider);
    final debtPayRepo = _ref.read(debtPaymentRepositoryProvider);
    final autoPayRepo = _ref.read(automaticPaymentRepositoryProvider);
    final serviceRepo = _ref.read(householdServiceRepositoryProvider);
    final receivableRepo = _ref.read(receivableRepositoryProvider);
    final receivablePayRepo = _ref.read(receivablePaymentRepositoryProvider);

    final ccTable = _supabase.from('credit_cards');
    final pmTable = _supabase.from('payment_methods');
    final expTable = _supabase.from('expenses');
    final payTable = _supabase.from('card_payments');
    final minTable = _supabase.from('min_payment_configs');
    final debtsTable = _supabase.from('debts');
    final debtPaymentsTable = _supabase.from('debt_payments');
    final automaticPaymentsTable = _supabase.from('automatic_payments');
    final receivablesTable = _supabase.from('receivables');
    final receivablePaymentsTable = _supabase.from('receivable_payments');

    for (final c in await ccRepo.getPendingForPush(userId)) {
      try {
        switch (pushActionFor(c.syncStatus)) {
          case PushAction.delete:
            await ccTable.delete().eq('id', c.id);
            await ccRepo.deleteLocal(c.id);
          case PushAction.upsert:
            await ccTable.upsert(_toRemoteCard(c), onConflict: 'id');
            await ccRepo.markSynced(c.id);
          case PushAction.skip:
            break;
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'credit_cards', c.id, c.syncStatus);
      }
    }

    for (final p in await pmRepo.getPendingForPush(userId)) {
      try {
        switch (pushActionFor(p.syncStatus)) {
          case PushAction.delete:
            await pmTable.delete().eq('id', p.id);
            await pmRepo.deleteLocal(p.id);
          case PushAction.upsert:
            await pmTable.upsert(_toRemotePaymentMethod(p), onConflict: 'id');
            await pmRepo.markSynced(p.id);
          case PushAction.skip:
            break;
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'payment_methods', p.id, p.syncStatus);
      }
    }

    for (final e in await expRepo.getPendingForPush(userId)) {
      try {
        switch (pushActionFor(e.syncStatus)) {
          case PushAction.delete:
            await expTable.delete().eq('id', e.id);
            await expRepo.confirmDeleted(e.id);
          case PushAction.upsert when expenseYieldsToRemote(e):
            await _pushGeneratedExpense(e, expRepo);
          case PushAction.upsert:
            await expTable.upsert(_toRemoteExpense(e), onConflict: 'id');
            await expRepo.markSynced(e);
          case PushAction.skip:
            break;
        }
      } catch (err, st) {
        if (err is AuthException) rethrow;
        _reportPushError(err, st, 'expenses', e.id, e.syncStatus);
      }
    }

    for (final p in await payRepo.getPendingForPush()) {
      try {
        switch (pushActionFor(p.syncStatus)) {
          case PushAction.delete:
            await payTable.delete().eq('id', p.id);
            await payRepo.deleteLocal(p.id);
          case PushAction.upsert:
            await payTable.upsert(_toRemoteCardPayment(p), onConflict: 'id');
            await payRepo.markSynced(p.id);
          case PushAction.skip:
            break;
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'card_payments', p.id, p.syncStatus);
      }
    }

    for (final m in await minRepo.getPendingForPush()) {
      try {
        if (pushActionFor(m.syncStatus) == PushAction.upsert) {
          await minTable.upsert(_toRemoteMinConfig(m), onConflict: 'id');
          await minRepo.markSynced(m.id);
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'min_payment_configs', m.id, m.syncStatus);
      }
    }

    for (final d in await debtRepo.getPendingForPush(userId)) {
      try {
        switch (pushActionFor(d.syncStatus)) {
          case PushAction.delete:
            await debtsTable.delete().eq('id', d.id);
            await debtRepo.deleteLocal(d.id);
          case PushAction.upsert:
            await debtsTable.upsert(_toRemoteDebt(d), onConflict: 'id');
            await debtRepo.markSynced(d.id);
          case PushAction.skip:
            break;
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'debts', d.id, d.syncStatus);
      }
    }

    for (final p in await debtPayRepo.getPendingForPush()) {
      try {
        switch (pushActionFor(p.syncStatus)) {
          case PushAction.delete:
            await debtPaymentsTable.delete().eq('id', p.id);
            await debtPayRepo.deleteLocal(p.id);
          case PushAction.upsert:
            await debtPaymentsTable.upsert(_toRemoteDebtPayment(p), onConflict: 'id');
            await debtPayRepo.markSynced(p.id);
          case PushAction.skip:
            break;
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'debt_payments', p.id, p.syncStatus);
      }
    }

    for (final a in await autoPayRepo.getPendingForPush(userId)) {
      try {
        switch (pushActionFor(a.syncStatus)) {
          case PushAction.delete:
            await automaticPaymentsTable.delete().eq('id', a.id);
            await autoPayRepo.deleteLocal(a.id);
          case PushAction.upsert:
            await automaticPaymentsTable.upsert(_toRemoteAutomaticPayment(a), onConflict: 'id');
            await autoPayRepo.markSynced(a.id);
          case PushAction.skip:
            break;
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'automatic_payments', a.id, a.syncStatus);
      }
    }

    final servicesTable = _supabase.from('household_services');
    for (final s in await serviceRepo.getPendingForPush(userId)) {
      try {
        final payload = householdServicePayload(s);
        // Una fila por pedido, nunca en lote: PostgREST toma las columnas de
        // todas las filas y escribiría null en el deleted_at de las que lo
        // omiten, con lo que reviviría servicios eliminados.
        if (serviceYieldsToRemote(s)) {
          final inserted = await servicesTable
              .upsert(payload, onConflict: 'id', ignoreDuplicates: true)
              .select('id');
          await serviceRepo.markSynced(s);
          if (inserted.isEmpty) {
            final remote = await servicesTable.select().eq('id', s.id).maybeSingle();
            if (remote != null) {
              await serviceRepo.upsertFromRemote(HouseholdService.fromJson(remote));
            }
          }
        } else {
          await servicesTable.upsert(payload, onConflict: 'id');
          await serviceRepo.markSynced(s);
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'household_services', s.id, s.syncStatus);
      }
    }

    for (final r in await receivableRepo.getPendingForPush(userId)) {
      try {
        switch (pushActionFor(r.syncStatus)) {
          case PushAction.delete:
            await receivablesTable.delete().eq('id', r.id);
            await receivableRepo.deleteLocal(r.id);
          case PushAction.upsert:
            await receivablesTable.upsert(_toRemoteReceivable(r), onConflict: 'id');
            await receivableRepo.markSynced(r.id);
          case PushAction.skip:
            break;
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'receivables', r.id, r.syncStatus);
      }
    }

    for (final p in await receivablePayRepo.getPendingForPush()) {
      try {
        switch (pushActionFor(p.syncStatus)) {
          case PushAction.delete:
            await receivablePaymentsTable.delete().eq('id', p.id);
            await receivablePayRepo.deleteLocal(p.id);
          case PushAction.upsert:
            await receivablePaymentsTable.upsert(_toRemoteReceivablePayment(p), onConflict: 'id');
            await receivablePayRepo.markSynced(p.id);
          case PushAction.skip:
            break;
        }
      } catch (e, st) {
        if (e is AuthException) rethrow;
        _reportPushError(e, st, 'receivable_payments', p.id, p.syncStatus);
      }
    }
  }

  Future<void> _pull(String userId) async {
    final ccRepo = _ref.read(creditCardRepositoryProvider);
    final pmRepo = _ref.read(paymentMethodRepositoryProvider);
    final expRepo = _ref.read(expenseRepositoryProvider);
    final payRepo = _ref.read(cardPaymentRepositoryProvider);
    final minRepo = _ref.read(minPaymentConfigRepositoryProvider);
    final debtRepo = _ref.read(debtRepositoryProvider);
    final debtPayRepo = _ref.read(debtPaymentRepositoryProvider);
    final autoPayRepo = _ref.read(automaticPaymentRepositoryProvider);
    final serviceRepo = _ref.read(householdServiceRepositoryProvider);
    final receivableRepo = _ref.read(receivableRepositoryProvider);
    final receivablePayRepo = _ref.read(receivablePaymentRepositoryProvider);

    // Bajada incremental: cada tabla pide solo lo cambiado desde su cursor.
    // Los cursores se guardan al final, así un fallo a mitad reintenta todo.
    final db = await _ref.read(databaseProvider.future);
    final cursors = await _loadPullCursors(db);
    final tombstones = await _fetchTombstones(userId, cursors);
    Set<String> idsOf(List<Map<String, dynamic>> rows) =>
        rows.map((r) => r['id'] as String).toSet();
    Future<Set<String>> localIds(String table) async => (await db.query(
      table,
      columns: ['id'],
    )).map((r) => r['id'] as String).toSet();

    final ccRes = await _selectChanged('credit_cards', cursors, userId: userId);
    for (final map in ccRes) {
      final card = CreditCard(
        id: map['id'] as String,
        userId: map['user_id'] as String,
        alias: map['alias'] as String,
        cutOffDay: map['cut_off_day'] as int,
        managementFee: (map['management_fee'] as num).toDouble(),
        isActive: (map['is_active'] as bool?) ?? true,
        colorSlot: (map['color_slot'] as num?)?.toInt(),
        deletedAt: map['deleted_at']?.toString(),
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
      );
      await ccRepo.upsertFromRemote(card);
    }
    await _applyTombstones(
      tombstones,
      'credit_cards',
      idsOf(ccRes),
      ccRepo.deleteLocal,
    );

    final pmRes = await _selectChanged(
      'payment_methods',
      cursors,
      userId: userId,
    );
    for (final map in pmRes) {
      final pm = PaymentMethod(
        id: map['id'] as String,
        userId: map['user_id'] as String,
        name: map['name'] as String,
        type: map['type'] as String? ?? 'other',
        colorSlot: (map['color_slot'] as num?)?.toInt(),
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
      );
      await pmRepo.upsertFromRemote(pm);
    }
    await _applyTombstones(
      tombstones,
      'payment_methods',
      idsOf(pmRes),
      pmRepo.deleteLocal,
    );

    final expRes = await _selectChanged('expenses', cursors, userId: userId);
    final remoteExpenseIds = <String>{};
    for (final map in expRes) {
      final id = map['id'] as String;
      remoteExpenseIds.add(id);
      await expRepo.upsertFromRemote(_expenseFromRemote(map));
    }
    await _applyTombstones(
      tombstones,
      'expenses',
      remoteExpenseIds,
      expRepo.deleteLocal,
    );

    // Las tablas hijas se bajan enteras (RLS las limita al usuario); se salta
    // la fila cuyo padre no está en local para no violar la clave foránea.
    final cardIds = await localIds(tableCreditCards);
    final cardPayRes = await _selectChanged('card_payments', cursors);
    for (final map in cardPayRes) {
      if (!cardIds.contains(map['card_id'])) continue;
      final p = CardPayment(
        id: map['id'] as String,
        cardId: map['card_id'] as String,
        amount: (map['amount'] as num).toDouble(),
        date: parseDateOnly(map['date'] as String),
        paymentMethodId: map['payment_method_id'] as String?,
        isAdjustment: map['is_adjustment'] as bool? ?? false,
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
      );
      await payRepo.upsertFromRemote(p);
    }
    await _applyTombstones(
      tombstones,
      'card_payments',
      idsOf(cardPayRes),
      payRepo.deleteLocal,
    );

    final minRes = await _selectChanged('min_payment_configs', cursors);
    for (final map in minRes) {
      if (!cardIds.contains(map['card_id'])) continue;
      final m = MinPaymentConfig(
        id: map['id'] as String,
        cardId: map['card_id'] as String,
        amount: (map['amount'] as num).toDouble(),
        year: map['year'] as int,
        month: map['month'] as int,
        effectiveDay: map['effective_day'] as int? ?? 1,
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
      );
      await minRepo.upsertFromRemote(m);
    }

    final debtRes = await _selectChanged('debts', cursors, userId: userId);
    for (final map in debtRes) {
      final dueDateTime = tryParseDateOnly(map['due_date']?.toString());
      final d = Debt(
        id: map['id'] as String,
        userId: map['user_id'] as String,
        name: map['name'] as String,
        totalAmount: (map['total_amount'] as num).toDouble(),
        numberOfInstallments: map['number_of_installments'] as int,
        dueDate: dueDateTime,
        deletedAt: map['deleted_at']?.toString(),
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
        status: DebtStatusX.fromWire(map['status'] as String?),
      );
      await debtRepo.upsertFromRemote(d);
    }
    await _applyTombstones(
      tombstones,
      'debts',
      idsOf(debtRes),
      debtRepo.deleteLocal,
    );

    final debtIds = await localIds(tableDebts);
    final debtPayRes = await _selectChanged('debt_payments', cursors);
    for (final map in debtPayRes) {
      if (!debtIds.contains(map['debt_id'])) continue;
      final p = DebtPayment(
        id: map['id'] as String,
        debtId: map['debt_id'] as String,
        amount: (map['amount'] as num).toDouble(),
        date: parseDateOnly(map['date'] as String),
        paymentMethodId: map['payment_method_id'] as String?,
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
      );
      await debtPayRepo.upsertFromRemote(p);
    }
    await _applyTombstones(
      tombstones,
      'debt_payments',
      idsOf(debtPayRes),
      debtPayRepo.deleteLocal,
    );

    final receivableRes = await _selectChanged(
      'receivables',
      cursors,
      userId: userId,
    );
    for (final map in receivableRes) {
      final r = Receivable(
        id: map['id'] as String,
        userId: map['user_id'] as String,
        debtorName: map['debtor_name'] as String,
        debtorEmail: map['debtor_email'] as String?,
        totalAmount: (map['total_amount'] as num).toDouble(),
        description: map['description'] as String?,
        dueDate: map['due_date'] != null
            ? tryParseDateOnly(map['due_date'].toString())
            : null,
        status: ReceivableStatusX.fromWire(map['status'] as String?),
        deletedAt: map['deleted_at']?.toString(),
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
      );
      await receivableRepo.upsertFromRemote(r);
    }
    await _applyTombstones(
      tombstones,
      'receivables',
      idsOf(receivableRes),
      receivableRepo.deleteLocal,
    );

    final receivableIds = await localIds(tableReceivables);
    final receivablePayRes = await _selectChanged(
      'receivable_payments',
      cursors,
    );
    for (final map in receivablePayRes) {
      if (!receivableIds.contains(map['receivable_id'])) continue;
      final p = ReceivablePayment(
        id: map['id'] as String,
        receivableId: map['receivable_id'] as String,
        amount: (map['amount'] as num).toDouble(),
        date: parseDateOnly(map['date'] as String),
        note: map['note'] as String?,
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
      );
      await receivablePayRepo.upsertFromRemote(p);
    }
    await _applyTombstones(
      tombstones,
      'receivable_payments',
      idsOf(receivablePayRes),
      receivablePayRepo.deleteLocal,
    );

    final autoRes = await _selectChanged(
      'automatic_payments',
      cursors,
      userId: userId,
    );
    for (final map in autoRes) {
      final nextDate = tryParseDateOnly(map['next_run_date']?.toString());
      final a = AutomaticPayment(
        id: map['id'] as String,
        userId: map['user_id'] as String,
        paymentType: map['payment_type'] as String,
        paymentRef: map['payment_ref'] as String,
        amount: (map['amount'] as num).toDouble(),
        description: map['description'] as String,
        nextRunDate: nextDate,
        // Fallback null-safe: columnas remotas pueden no existir aún en Supabase
        paymentDayOfMonth: map['payment_day_of_month'] as int? ?? nextDate.day,
        frequency: map['frequency'] as String? ?? 'mensual',
        status: map['status'] as String? ?? 'active',
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
      );
      await autoPayRepo.upsertFromRemote(a);
    }
    await _applyTombstones(
      tombstones,
      'automatic_payments',
      idsOf(autoRes),
      autoPayRepo.deleteLocal,
    );

    // Sin tombstones: un servicio eliminado baja como fila con deleted_at.
    final serviceRes = await _selectChanged('household_services', cursors, userId: userId);
    for (final map in serviceRes) {
      await serviceRepo.upsertFromRemote(HouseholdService.fromJson(map));
    }

    await _pullMirroredDebts(userId);
    await _savePullCursors(db, cursors);
  }

  Future<Map<String, String>> _loadPullCursors(Database db) async {
    final rows = await db.query(tableSyncCursors);
    return {
      for (final r in rows) r['table_name'] as String: r['cursor'] as String,
    };
  }

  Future<void> _savePullCursors(
    Database db,
    Map<String, String> cursors,
  ) async {
    final batch = db.batch();
    cursors.forEach((table, cursor) {
      batch.insert(tableSyncCursors, {
        'table_name': table,
        'cursor': cursor,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    await batch.commit(noResult: true);
  }

  /// Baja las filas de [table] cambiadas desde su cursor (todas si no hay
  /// cursor) y lo avanza en [cursors]. Con [userId] filtra por dueño.
  Future<List<Map<String, dynamic>>> _selectChanged(
    String table,
    Map<String, String> cursors, {
    String? userId,
  }) async {
    final since = pullSince(cursors[table]);
    final rows = await fetchAllPages((from, to) async {
      var query = _supabase.from(table).select();
      if (userId != null) query = query.eq('user_id', userId);
      if (since != null) query = query.gte('updated_at', since);
      return await query.order('id').range(from, to);
    });
    final next = advanceCursor(cursors[table], rows);
    if (next != null) cursors[table] = next;
    return rows;
  }

  /// Baja todas las filas de [table] donde [column] = [value], paginando.
  Future<List<Map<String, dynamic>>> _selectAll(
    String table,
    String column,
    Object value,
  ) {
    return fetchAllPages(
      (from, to) async => await _supabase
          .from(table)
          .select()
          .eq(column, value)
          .order('id')
          .range(from, to),
    );
  }

  /// Ids borrados en la nube desde el último cursor, agrupados por tabla.
  Future<Map<String, Set<String>>> _fetchTombstones(
    String userId,
    Map<String, String> cursors,
  ) async {
    const table = 'deleted_records';
    final since = pullSince(cursors[table]);
    final rows = await fetchAllPages((from, to) async {
      var query = _supabase
          .from(table)
          .select('table_name, record_id, deleted_at')
          .eq('user_id', userId);
      if (since != null) query = query.gte('deleted_at', since);
      return await query.order('table_name').order('record_id').range(from, to);
    });
    final next = advanceCursor(cursors[table], rows, column: 'deleted_at');
    if (next != null) cursors[table] = next;
    final byTable = <String, Set<String>>{};
    for (final row in rows) {
      byTable
          .putIfAbsent(row['table_name'] as String, () => {})
          .add(row['record_id'] as String);
    }
    return byTable;
  }

  /// Borra localmente lo que se borró desde otro dispositivo. Antes confirma
  /// en la nube que la fila ya no existe: pudo recrearse después del borrado.
  /// Las filas locales con cambios pendientes no se tocan.
  Future<void> _applyTombstones(
    Map<String, Set<String>> tombstones,
    String table,
    Set<String> changedIds,
    Future<void> Function(String id) deleteLocal,
  ) async {
    final candidates = (tombstones[table] ?? const <String>{})
        .difference(changedIds)
        .toList();
    const chunkSize = 100;
    for (var i = 0; i < candidates.length; i += chunkSize) {
      final chunk = candidates.skip(i).take(chunkSize).toList();
      final alive = await _supabase
          .from(table)
          .select('id')
          .inFilter('id', chunk);
      final aliveIds = alive.map((r) => r['id'] as String).toSet();
      final db = await _ref.read(databaseProvider.future);
      final pending = await pendingIdsAmong(db, table, chunk);
      for (final id in chunk) {
        if (!aliveIds.contains(id) && !pending.contains(id)) await deleteLocal(id);
      }
    }
  }

  Future<void> _pullMirroredDebts(String userId) async {
    final repo = _ref.read(mirroredDebtRepositoryProvider);
    final res = await _selectAll('mirrored_debts', 'debtor_user_id', userId);
    final remoteIds = <String>{};
    for (final m in res) {
      remoteIds.add(m['id'] as String);
      await repo.upsertFromRemote(m);
    }
    await repo.pruneAbsent(userId, remoteIds);
    for (final id in remoteIds) {
      final pays = await _selectAll(
        'mirrored_debt_payments',
        'mirrored_debt_id',
        id,
      );
      for (final prow in pays) {
        await repo.upsertPaymentFromRemote(prow);
      }
    }
  }

  Map<String, dynamic> _toRemoteCard(CreditCard c) {
    return remotePayload(c.toJson());
  }

  Map<String, dynamic> _toRemotePaymentMethod(PaymentMethod p) {
    return remotePayload(p.toJson());
  }

  /// Sube un cobro generado aquí sin pisar lo que haya en la nube: si otro
  /// teléfono lo eliminó, lo quita; si ya existe, se queda con esa versión.
  Future<void> _pushGeneratedExpense(Expense e, ExpenseRepository expRepo) async {
    final expTable = _supabase.from('expenses');
    if (await expTable.select('id').eq('id', e.id).maybeSingle() == null) {
      final deleted = await _supabase
          .from('deleted_records')
          .select('record_id')
          .eq('table_name', 'expenses')
          .eq('record_id', e.id)
          .limit(1);
      if (deleted.isNotEmpty) {
        await expRepo.deleteLocal(e.id);
        return;
      }
    }
    await expTable.upsert(_toRemoteExpense(e), onConflict: 'id', ignoreDuplicates: true);
    await expRepo.markSynced(e);
    final remote = await expTable.select().eq('id', e.id).maybeSingle();
    if (remote != null) await expRepo.upsertFromRemote(_expenseFromRemote(remote));
  }

  Expense _expenseFromRemote(Map<String, dynamic> map) => Expense(
        id: map['id'] as String,
        userId: map['user_id'] as String,
        amount: (map['amount'] as num).toDouble(),
        date: parseDateOnly(map['date'] as String),
        paymentType: map['payment_type'] as String,
        paymentRef: map['payment_ref'] as String,
        description: map['description'] as String?,
        serviceId: map['service_id'] as String?,
        serviceDueDate: map['service_due_date'] == null
            ? null
            : parseDateOnly(map['service_due_date'] as String),
        serviceValidatedAt: map['service_validated_at']?.toString(),
        syncStatus: 'synced',
        updatedAt: map['updated_at']?.toString(),
        createdAt: map['created_at']?.toString(),
      );

  Map<String, dynamic> _toRemoteExpense(Expense e) {
    return remotePayload(e.toJson());
  }

  Map<String, dynamic> _toRemoteCardPayment(CardPayment p) {
    return remotePayload(p.toJson());
  }

  Map<String, dynamic> _toRemoteMinConfig(MinPaymentConfig m) {
    return remotePayload(m.toJson());
  }

  Map<String, dynamic> _toRemoteDebt(Debt d) {
    final map = remotePayload(d.toJson());
    if (map['due_date'] is String) {
      map['due_date'] = dateOnlyIso(DateTime.parse(map['due_date'] as String));
    }
    return map;
  }

  Map<String, dynamic> _toRemoteDebtPayment(DebtPayment p) {
    return remotePayload(p.toJson());
  }

  Map<String, dynamic> _toRemoteAutomaticPayment(AutomaticPayment a) {
    final map = remotePayload(a.toJson());
    if (map['next_run_date'] is String) {
      map['next_run_date'] = dateOnlyIso(
        DateTime.parse(map['next_run_date'] as String),
      );
    }
    // payment_day_of_month y frequency ya están en toJson() — se incluyen por defecto
    return map;
  }

  Map<String, dynamic> _toRemoteReceivable(Receivable r) {
    final map = remotePayload(r.toJson());
    if (map['due_date'] is String) {
      map['due_date'] = dateOnlyIso(DateTime.parse(map['due_date'] as String));
    }
    return map;
  }

  Map<String, dynamic> _toRemoteReceivablePayment(ReceivablePayment p) {
    final map = remotePayload(p.toJson());
    if (map['date'] is String) {
      map['date'] = dateOnlyIso(DateTime.parse(map['date'] as String));
    }
    return map;
  }
}
