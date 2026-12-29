import 'dart:async';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

const String _dbName = 'perfinance.db';
const int appSchemaVersion = 18;

const String tableCreditCards = 'credit_cards';
const String tablePaymentMethods = 'payment_methods';
const String tableExpenses = 'expenses';
const String tableCardPayments = 'card_payments';
const String tableMinPaymentConfigs = 'min_payment_configs';
const String tableDebts = 'debts';
const String tableDebtPayments = 'debt_payments';
const String tableAutomaticPayments = 'automatic_payments';
const String tableReceivables = 'receivables';
const String tableReceivablePayments = 'receivable_payments';
const String tableMirroredDebts = 'mirrored_debts';
const String tableMirroredDebtPayments = 'mirrored_debt_payments';
const String tableHouseholdServices = 'household_services';
const String tableSyncCursors = 'sync_cursors';

/// Última marca de tiempo del servidor ya bajada por tabla. Vive en la misma
/// base que los datos: si la base se borra, la próxima bajada es completa.
const String _createSyncCursors = '''
  CREATE TABLE $tableSyncCursors (
    table_name TEXT PRIMARY KEY,
    cursor TEXT NOT NULL
  )
''';

/// sync_status: synced | pending_insert | pending_update | pending_delete
const String columnSyncStatus = 'sync_status';
const String columnUpdatedAt = 'updated_at';

/// Inserta o actualiza la fila [values] por su `id`.
/// No usar INSERT OR REPLACE en tablas con hijas: SQLite borra la fila antes de
/// insertarla y el ON DELETE CASCADE se lleva sus hijas (pagos pendientes incluidos).
Future<void> upsertRowById(
  dynamic db,
  String table,
  Map<String, Object?> values,
) async {
  final updated = await db.update(
    table,
    values,
    where: 'id = ?',
    whereArgs: [values['id']],
  ) as int;
  if (updated == 0) await db.insert(table, values);
}

Future<Database> openAppDatabase(String path) async {
  return openDatabase(
    join(path, _dbName),
    version: appSchemaVersion,
    onCreate: createAppSchema,
    onUpgrade: upgradeAppSchema,
    onOpen: (db) async {
      await db.execute('PRAGMA foreign_keys = ON');
    },
  );
}

Future<void> upgradeAppSchema(Database db, int oldVersion, int newVersion) async {
  if (oldVersion < 2) {
    await db.transaction((txn) async {
      await txn.execute('ALTER TABLE $tableExpenses ADD COLUMN description TEXT');
    });
  }
  if (oldVersion < 3) {
    await db.transaction((txn) async {
      await txn.execute('''
        CREATE TABLE $tableDebts (
          id TEXT PRIMARY KEY,
          user_id TEXT NOT NULL,
          name TEXT NOT NULL,
          total_amount REAL NOT NULL,
          number_of_installments INTEGER NOT NULL,
          due_date TEXT NOT NULL,
          $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
          $columnUpdatedAt TEXT,
          created_at TEXT
        )
      ''');
      await txn.execute('''
        CREATE TABLE $tableDebtPayments (
          id TEXT PRIMARY KEY,
          debt_id TEXT NOT NULL REFERENCES $tableDebts(id) ON DELETE CASCADE,
          amount REAL NOT NULL,
          date TEXT NOT NULL,
          $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
          $columnUpdatedAt TEXT,
          created_at TEXT
        )
      ''');
    });
  }
  if (oldVersion < 4) {
    await db.transaction((txn) async {
      await txn.execute('''
        CREATE TABLE $tableAutomaticPayments (
          id TEXT PRIMARY KEY,
          user_id TEXT NOT NULL,
          payment_type TEXT NOT NULL,
          payment_ref TEXT NOT NULL,
          amount REAL NOT NULL,
          description TEXT NOT NULL,
          next_run_date TEXT NOT NULL,
          $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
          $columnUpdatedAt TEXT,
          created_at TEXT
        )
      ''');
    });
  }
  if (oldVersion < 5) {
    await db.transaction((txn) async {
      await txn.execute(
        'ALTER TABLE $tableAutomaticPayments ADD COLUMN payment_day_of_month INTEGER',
      );
      await txn.execute(
        "ALTER TABLE $tableAutomaticPayments ADD COLUMN frequency TEXT",
      );
      await txn.execute(
        "UPDATE $tableAutomaticPayments SET payment_day_of_month = CAST(strftime('%d', next_run_date) AS INTEGER), frequency = 'mensual' WHERE payment_day_of_month IS NULL",
      );
    });
  }
  if (oldVersion < 6) {
    await db.transaction((txn) async {
      await txn.execute('ALTER TABLE $tableDebts ADD COLUMN manually_closed_at TEXT');
    });
  }
  if (oldVersion < 7) {
    await db.transaction((txn) async {
      await txn.execute(
        "ALTER TABLE $tableDebts ADD COLUMN status TEXT NOT NULL DEFAULT 'active'",
      );
      await txn.execute('''
        UPDATE $tableDebts
        SET status = 'paid'
        WHERE id IN (
          SELECT dp.debt_id
          FROM $tableDebtPayments dp
          GROUP BY dp.debt_id
          HAVING SUM(dp.amount) >= (
            SELECT d2.total_amount FROM $tableDebts d2 WHERE d2.id = dp.debt_id
          )
        )
      ''');
    });
  }
  if (oldVersion < 8) {
    await db.transaction((txn) async {
      await txn.execute('''
        CREATE TABLE $tableReceivables (
          id TEXT PRIMARY KEY,
          user_id TEXT NOT NULL,
          debtor_name TEXT NOT NULL,
          debtor_email TEXT,
          total_amount REAL NOT NULL,
          description TEXT,
          due_date TEXT,
          status TEXT NOT NULL DEFAULT 'active',
          $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
          $columnUpdatedAt TEXT,
          created_at TEXT
        )
      ''');
      await txn.execute('''
        CREATE TABLE $tableReceivablePayments (
          id TEXT PRIMARY KEY,
          receivable_id TEXT NOT NULL REFERENCES $tableReceivables(id) ON DELETE CASCADE,
          amount REAL NOT NULL,
          date TEXT NOT NULL,
          note TEXT,
          $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
          $columnUpdatedAt TEXT,
          created_at TEXT
        )
      ''');
      await txn.execute(
        'CREATE INDEX idx_receivables_user ON $tableReceivables(user_id)',
      );
      await txn.execute(
        'CREATE INDEX idx_recv_payments_recv ON $tableReceivablePayments(receivable_id)',
      );
      await txn.execute(
        'CREATE INDEX idx_recv_payments_sync ON $tableReceivablePayments($columnSyncStatus)',
      );
    });
  }
  if (oldVersion < 9) {
    // Adds note column if missing — users whose v8 was created before the fix.
    final cols = await db.rawQuery(
      'PRAGMA table_info($tableReceivablePayments)',
    ) as List<Map<String, dynamic>>;
    if (!cols.any((c) => c['name'] == 'note')) {
      await db.execute(
        'ALTER TABLE $tableReceivablePayments ADD COLUMN note TEXT',
      );
    }
  }
  if (oldVersion < 10) {
    await db.transaction((txn) async {
      await txn.execute('''
        CREATE TABLE $tableMirroredDebts (
          id TEXT PRIMARY KEY,
          receivable_id TEXT NOT NULL,
          debtor_user_id TEXT NOT NULL,
          creditor_user_id TEXT NOT NULL,
          creditor_email TEXT NOT NULL,
          debtor_name TEXT,
          total_amount REAL NOT NULL,
          description TEXT,
          due_date TEXT,
          status TEXT NOT NULL DEFAULT 'active',
          revoked_at TEXT,
          $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
          $columnUpdatedAt TEXT,
          created_at TEXT
        )
      ''');
      await txn.execute('''
        CREATE TABLE $tableMirroredDebtPayments (
          id TEXT PRIMARY KEY,
          mirrored_debt_id TEXT NOT NULL REFERENCES $tableMirroredDebts(id) ON DELETE CASCADE,
          source_payment_id TEXT NOT NULL,
          amount REAL NOT NULL,
          date TEXT NOT NULL,
          $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
          $columnUpdatedAt TEXT,
          created_at TEXT
        )
      ''');
      await txn.execute(
        'CREATE INDEX idx_mirrored_debts_debtor ON $tableMirroredDebts(debtor_user_id)',
      );
      await txn.execute(
        'CREATE INDEX idx_mirrored_pay_debt ON $tableMirroredDebtPayments(mirrored_debt_id)',
      );
    });
  }
  if (oldVersion < 11) {
    await db.execute(
      'ALTER TABLE $tableMinPaymentConfigs ADD COLUMN effective_day INTEGER NOT NULL DEFAULT 1',
    );
  }
  if (oldVersion < 12) {
    await db.execute(
      'ALTER TABLE $tableCreditCards ADD COLUMN is_active INTEGER NOT NULL DEFAULT 1',
    );
    await db.execute(
      "ALTER TABLE $tableAutomaticPayments ADD COLUMN status TEXT NOT NULL DEFAULT 'active'",
    );
  }
  if (oldVersion < 13) {
    await db.execute(
      'CREATE INDEX idx_automatic_payments_user_next ON $tableAutomaticPayments(user_id, next_run_date)',
    );
  }
  if (oldVersion < 14) {
    await db.execute(_createSyncCursors);
  }
  if (oldVersion < 15) {
    // Los pulls con INSERT OR REPLACE borraron hijas locales en cascada (pagos
    // de tarjeta, pagos mínimos, abonos). Sin cursores la próxima bajada es
    // completa y las recupera; las filas pendientes no se pisan.
    await db.delete(tableSyncCursors);
  }
  if (oldVersion < 16) {
    // Color elegido por el usuario (posición en la paleta); NULL = automático.
    await _addColumnIfMissing(db, tableCreditCards, 'color_slot', 'INTEGER');
    await _addColumnIfMissing(db, tablePaymentMethods, 'color_slot', 'INTEGER');
    // Sin cursor, la próxima bajada de estas tablas es completa y trae el color
    // que otro dispositivo ya eligió; si no, al editar se subiría null encima.
    final hasCursors = (await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
      [tableSyncCursors],
    ) as List)
        .isNotEmpty;
    if (hasCursors) {
      await db.delete(
        tableSyncCursors,
        where: 'table_name IN (?, ?)',
        whereArgs: [tableCreditCards, tablePaymentMethods],
      );
    }
  }
  if (oldVersion < 17) {
    await _upgradeToKeepHistory(db);
  }
  if (oldVersion < 18) {
    await _addColumnIfMissing(db, tableExpenses, 'service_id', 'TEXT');
    await _addColumnIfMissing(db, tableExpenses, 'service_due_date', 'TEXT');
    await _addColumnIfMissing(db, tableExpenses, 'service_validated_at', 'TEXT');
    await _addColumnIfMissing(db, tableExpenses, 'auto_generated', 'INTEGER NOT NULL DEFAULT 0');
    await _createHouseholdServices(db);
    await _forgetCursors(db, [tableExpenses]);
  }
}

/// Servicios del hogar y el índice con el que se busca el pago de un periodo.
/// `restore_pending` es solo local.
Future<void> _createHouseholdServices(dynamic db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS $tableHouseholdServices (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      name TEXT NOT NULL,
      kind TEXT NOT NULL,
      frequency TEXT NOT NULL DEFAULT 'mensual',
      next_due_date TEXT,
      due_day INTEGER,
      estimated_amount REAL,
      payment_type TEXT,
      payment_ref TEXT,
      reminders_enabled INTEGER NOT NULL DEFAULT 1,
      validation_enabled INTEGER NOT NULL DEFAULT 1,
      status TEXT NOT NULL DEFAULT 'active',
      automatic_payment_id TEXT,
      deleted_at TEXT,
      restore_pending INTEGER NOT NULL DEFAULT 0,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_household_services_user ON $tableHouseholdServices(user_id)',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_expenses_service ON $tableExpenses(service_id, service_due_date)',
  );
}

/// La próxima bajada de [tables] es completa: trae las columnas nuevas y evita
/// subir null encima de lo que escribió otro dispositivo.
Future<void> _forgetCursors(dynamic db, List<String> tables) async {
  final hasCursors = (await db.rawQuery(
    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
    [tableSyncCursors],
  ) as List)
      .isNotEmpty;
  if (!hasCursors) return;
  await db.delete(
    tableSyncCursors,
    where: 'table_name IN (${List.filled(tables.length, '?').join(', ')})',
    whereArgs: tables,
  );
}

/// v17: cuenta de origen y ajustes en los pagos, y borrado blando de tarjetas,
/// deudas y deudores para que sus pagos nunca se pierdan.
Future<void> _upgradeToKeepHistory(dynamic db) async {
  await _addColumnIfMissing(db, tableCardPayments, 'payment_method_id', 'TEXT');
  await _addColumnIfMissing(db, tableCardPayments, 'is_adjustment', 'INTEGER NOT NULL DEFAULT 0');
  await _addColumnIfMissing(db, tableDebtPayments, 'payment_method_id', 'TEXT');
  final now = DateTime.now().toUtc().toIso8601String();
  const hiddenByTable = {
    tableCreditCards: "is_active = 0",
    tableDebts: "status = 'hidden'",
    tableReceivables: "status = 'hidden'",
  };
  for (final entry in hiddenByTable.entries) {
    await _addColumnIfMissing(db, entry.key, 'deleted_at', 'TEXT');
    // Un borrado que aún no había subido pasa a ser blando: si no, el próximo
    // push borraría el padre y sus pagos.
    await db.rawUpdate(
      "UPDATE ${entry.key} SET deleted_at = ?, ${entry.value}, "
      "$columnSyncStatus = 'pending_update', $columnUpdatedAt = ? "
      "WHERE $columnSyncStatus = 'pending_delete'",
      [now, now],
    );
  }
  await _forgetCursors(
    db,
    [tableCreditCards, tableDebts, tableReceivables, tableCardPayments, tableDebtPayments],
  );
  await _createKeepHistoryTriggers(db);
}

/// Candado: un padre con pagos no se puede borrar, así la cascada local de las
/// claves foráneas nunca llega a ejecutarse.
Future<void> _createKeepHistoryTriggers(dynamic db) async {
  const children = [
    (tableCreditCards, tableCardPayments, 'card_id'),
    (tableDebts, tableDebtPayments, 'debt_id'),
    (tableReceivables, tableReceivablePayments, 'receivable_id'),
  ];
  for (final (parent, child, key) in children) {
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_keep_history_$parent
      BEFORE DELETE ON $parent
      WHEN EXISTS (SELECT 1 FROM $child WHERE $key = OLD.id)
      BEGIN
        SELECT RAISE(ABORT, '$parent with payments cannot be deleted');
      END
    ''');
  }
}

/// Agrega la columna solo si no está: una migración repetida no rompe la base.
Future<void> _addColumnIfMissing(dynamic db, String table, String column, String type) async {
  final info = await db.rawQuery('PRAGMA table_info($table)') as List;
  if (info.any((c) => c['name'] == column)) return;
  await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
}

Future<void> createAppSchema(Database db, int version) async {
  await db.execute('''
    CREATE TABLE $tableCreditCards (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      alias TEXT NOT NULL,
      cut_off_day INTEGER NOT NULL,
      management_fee REAL NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1,
      color_slot INTEGER,
      deleted_at TEXT,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE $tablePaymentMethods (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      name TEXT NOT NULL,
      type TEXT NOT NULL DEFAULT 'other',
      color_slot INTEGER,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE $tableExpenses (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      amount REAL NOT NULL,
      date TEXT NOT NULL,
      payment_type TEXT NOT NULL,
      payment_ref TEXT NOT NULL,
      description TEXT,
      service_id TEXT,
      service_due_date TEXT,
      service_validated_at TEXT,
      auto_generated INTEGER NOT NULL DEFAULT 0,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE $tableCardPayments (
      id TEXT PRIMARY KEY,
      card_id TEXT NOT NULL REFERENCES $tableCreditCards(id) ON DELETE CASCADE,
      amount REAL NOT NULL,
      date TEXT NOT NULL,
      payment_method_id TEXT,
      is_adjustment INTEGER NOT NULL DEFAULT 0,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE $tableMinPaymentConfigs (
      id TEXT PRIMARY KEY,
      card_id TEXT NOT NULL REFERENCES $tableCreditCards(id) ON DELETE CASCADE,
      amount REAL NOT NULL,
      year INTEGER NOT NULL,
      month INTEGER NOT NULL,
      effective_day INTEGER NOT NULL DEFAULT 1,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT,
      UNIQUE(card_id, year, month)
    )
  ''');
  await db.execute('''
    CREATE TABLE $tableDebts (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      name TEXT NOT NULL,
      total_amount REAL NOT NULL,
      number_of_installments INTEGER NOT NULL,
      due_date TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'active',
      deleted_at TEXT,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE $tableDebtPayments (
      id TEXT PRIMARY KEY,
      debt_id TEXT NOT NULL,
      amount REAL NOT NULL,
      date TEXT NOT NULL,
      payment_method_id TEXT,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE $tableAutomaticPayments (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      payment_type TEXT NOT NULL,
      payment_ref TEXT NOT NULL,
      amount REAL NOT NULL,
      description TEXT NOT NULL,
      next_run_date TEXT NOT NULL,
      payment_day_of_month INTEGER,
      frequency TEXT,
      status TEXT NOT NULL DEFAULT 'active',
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute(
    'CREATE INDEX idx_automatic_payments_user_next ON $tableAutomaticPayments(user_id, next_run_date)',
  );
  await db.execute('''
    CREATE TABLE $tableReceivables (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      debtor_name TEXT NOT NULL,
      debtor_email TEXT,
      total_amount REAL NOT NULL,
      description TEXT,
      due_date TEXT,
      status TEXT NOT NULL DEFAULT 'active',
      deleted_at TEXT,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE $tableReceivablePayments (
      id TEXT PRIMARY KEY,
      receivable_id TEXT NOT NULL REFERENCES $tableReceivables(id) ON DELETE CASCADE,
      amount REAL NOT NULL,
      date TEXT NOT NULL,
      note TEXT,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute(
    'CREATE INDEX idx_receivables_user ON $tableReceivables(user_id)',
  );
  await db.execute(
    'CREATE INDEX idx_recv_payments_recv ON $tableReceivablePayments(receivable_id)',
  );
  await db.execute(
    'CREATE INDEX idx_recv_payments_sync ON $tableReceivablePayments($columnSyncStatus)',
  );
  await db.execute('''
    CREATE TABLE $tableMirroredDebts (
      id TEXT PRIMARY KEY,
      receivable_id TEXT NOT NULL,
      debtor_user_id TEXT NOT NULL,
      creditor_user_id TEXT NOT NULL,
      creditor_email TEXT NOT NULL,
      debtor_name TEXT,
      total_amount REAL NOT NULL,
      description TEXT,
      due_date TEXT,
      status TEXT NOT NULL DEFAULT 'active',
      revoked_at TEXT,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE $tableMirroredDebtPayments (
      id TEXT PRIMARY KEY,
      mirrored_debt_id TEXT NOT NULL REFERENCES $tableMirroredDebts(id) ON DELETE CASCADE,
      source_payment_id TEXT NOT NULL,
      amount REAL NOT NULL,
      date TEXT NOT NULL,
      $columnSyncStatus TEXT NOT NULL DEFAULT 'synced',
      $columnUpdatedAt TEXT,
      created_at TEXT
    )
  ''');
  await db.execute(
    'CREATE INDEX idx_mirrored_debts_debtor ON $tableMirroredDebts(debtor_user_id)',
  );
  await db.execute(
    'CREATE INDEX idx_mirrored_pay_debt ON $tableMirroredDebtPayments(mirrored_debt_id)',
  );
  await db.execute(_createSyncCursors);
  await _createHouseholdServices(db);
  await _createKeepHistoryTriggers(db);
}
