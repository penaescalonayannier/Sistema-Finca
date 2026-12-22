import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';

class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();

  /// v1: products, sales, sale_items, sync_log. v2: trabajadores cache.
  /// v3: products.precio_costo and sale_items.cost (nullable).
  /// v4: cobros table and sales.cobro_id (nullable).
  /// v5: cobros.desglose_vuelto (nullable).
  /// v6: cash_sessions table and cobros.caja_id (nullable).
  /// v7: cash_session_inventory table, cash_sessions.inventory_status and
  /// sales.caja_id (both nullable).
  /// v8: cash_sessions.handover_to, handover_bills and handover_coins (nullable).
  static const int _schemaVersion = 8;

  @visibleForTesting
  static const int schemaVersion = _schemaVersion;

  Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'pos_offline.db');

    return await databaseFactory.openDatabase(path, options: _openOptions());
  }

  OpenDatabaseOptions _openOptions({bool singleInstance = true}) {
    return OpenDatabaseOptions(
      version: _schemaVersion,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      singleInstance: singleInstance,
    );
  }

  /// Replaces the database with a fresh one opened through [factory] (e.g.
  /// sqflite_common_ffi with an in-memory path) using the real schema.
  @visibleForTesting
  Future<void> openForTesting(DatabaseFactory factory, String path) async {
    await _database?.close();
    _database = await factory.openDatabase(path, options: _openOptions(singleInstance: false));
  }

  /// SQLite disables foreign keys per connection by default.
  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  /// Sales that still have to reach the server. 'error' sales are retried
  /// automatically: the backend is idempotent per sale id.
  static const String _unsyncedWhere = "sync_status IN ('pending', 'error')";

  Future<void> _onCreate(Database db, int version) async {
    // Products table (catalog cache)
    await db.execute('''
      CREATE TABLE products (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        price REAL NOT NULL,
        price_trabajador REAL DEFAULT 0,
        price_comedor REAL DEFAULT 0,
        unidad_medida TEXT,
        tipo_producto TEXT,
        stock REAL DEFAULT 0,
        finca_producto_id TEXT,
        almacen_finca_producto_id TEXT,
        updated_at TEXT DEFAULT CURRENT_TIMESTAMP,
        precio_costo REAL
      )
    ''');

    // Sales table (offline transactions)
    await db.execute('''
      CREATE TABLE sales (
        id TEXT PRIMARY KEY,
        destino TEXT NOT NULL,
        finca_producto_id TEXT,
        almacen_finca_producto_id TEXT,
        observaciones TEXT,
        created_at TEXT NOT NULL,
        sync_status TEXT DEFAULT 'pending',
        sync_error TEXT,
        cobro_id TEXT,
        caja_id TEXT
      )
    ''');

    // Sale items table
    await db.execute('''
      CREATE TABLE sale_items (
        id TEXT PRIMARY KEY,
        sale_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        finca_producto_id TEXT,
        almacen_finca_producto_id TEXT,
        product_code TEXT NOT NULL,
        product_name TEXT NOT NULL,
        unidad_medida TEXT,
        quantity REAL NOT NULL,
        price REAL NOT NULL,
        trabajador_id TEXT,
        pagado INTEGER DEFAULT 0,
        cost REAL,
        FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE CASCADE
      )
    ''');

    // Sync log table
    await db.execute('''
      CREATE TABLE sync_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sync_date TEXT NOT NULL,
        total_sales INTEGER NOT NULL,
        synced_sales INTEGER NOT NULL,
        failed_sales INTEGER NOT NULL,
        status TEXT NOT NULL
      )
    ''');

    // Create indexes
    await db.execute('CREATE INDEX idx_sales_sync_status ON sales(sync_status)');
    await db.execute('CREATE INDEX idx_sales_created_at ON sales(created_at)');
    await db.execute('CREATE INDEX idx_sale_items_sale_id ON sale_items(sale_id)');
    await db.execute('CREATE INDEX idx_products_code ON products(code)');

    await _createTrabajadoresTable(db);
    await _createCobrosTable(db);
    await _createCashSessionsTable(db);
    await _createSessionInventoryTable(db);
  }

  /// Additive migrations only: existing sales and products are preserved.
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createTrabajadoresTable(db);
    }
    if (oldVersion < 3) {
      // Nullable with no default: existing rows keep "no cost" (NULL), never 0.
      await db.execute('ALTER TABLE products ADD COLUMN precio_costo REAL');
      await db.execute('ALTER TABLE sale_items ADD COLUMN cost REAL');
    }
    if (oldVersion < 4) {
      // Existing sales keep cobro_id NULL ("Sin forma de pago").
      await db.execute('ALTER TABLE sales ADD COLUMN cobro_id TEXT');
      await _createCobrosTable(db); // already includes every later column
    } else {
      if (oldVersion < 5) {
        // Existing cobros keep desglose_vuelto NULL (change not recorded).
        await db.execute('ALTER TABLE cobros ADD COLUMN desglose_vuelto TEXT');
      }
      if (oldVersion < 6) {
        // Existing cobros keep caja_id NULL (taken before cash sessions).
        await db.execute('ALTER TABLE cobros ADD COLUMN caja_id TEXT');
      }
    }
    if (oldVersion < 6) {
      await _createCashSessionsTable(db); // already includes every later column
    } else {
      if (oldVersion < 7) {
        // Existing sessions keep it NULL (inventory not supported).
        await db.execute('ALTER TABLE cash_sessions ADD COLUMN inventory_status TEXT');
      }
      if (oldVersion < 8) {
        // Existing sessions keep them NULL (nothing was handed over).
        await db.execute('ALTER TABLE cash_sessions ADD COLUMN handover_to TEXT');
        await db.execute('ALTER TABLE cash_sessions ADD COLUMN handover_bills TEXT');
        await db.execute('ALTER TABLE cash_sessions ADD COLUMN handover_coins REAL');
      }
    }
    if (oldVersion < 7) {
      // Sales paid into a v6 session are linked through their cobro.
      await db.execute('ALTER TABLE sales ADD COLUMN caja_id TEXT');
      await db.execute('UPDATE sales SET caja_id = '
          '(SELECT caja_id FROM cobros WHERE cobros.id = sales.cobro_id) WHERE cobro_id IS NOT NULL');
      await _createSessionInventoryTable(db);
    }
  }

  /// Payment of a checkout; several sales (one per product) share one cobro.
  /// desglose is a JSON object: denomination -> number of bills.
  Future<void> _createCobrosTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cobros (
        id TEXT PRIMARY KEY,
        forma_pago TEXT NOT NULL,
        referencia TEXT,
        total REAL NOT NULL,
        recibido REAL,
        cambio REAL,
        desglose TEXT,
        desglose_vuelto TEXT,
        created_at TEXT NOT NULL,
        caja_id TEXT
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sales_cobro_id ON sales(cobro_id)');
  }

  /// Cash drawer sessions. The partial unique index allows a single open one.
  Future<void> _createCashSessionsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cash_sessions (
        id TEXT PRIMARY KEY,
        status TEXT NOT NULL,
        opened_at TEXT NOT NULL,
        opened_by TEXT NOT NULL,
        opening_bills TEXT NOT NULL,
        opening_coins REAL NOT NULL,
        opening_total REAL NOT NULL,
        closed_at TEXT,
        closed_by TEXT,
        counted_bills TEXT,
        counted_coins REAL,
        expected_bills TEXT,
        expected_coins REAL,
        expected_total REAL,
        difference REAL,
        cash_sales REAL,
        transfer_sales REAL,
        sales_count INTEGER,
        notes TEXT,
        inventory_status TEXT,
        handover_to TEXT,
        handover_bills TEXT,
        handover_coins REAL
      )
    ''');
    await db.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_cash_sessions_single_open '
        "ON cash_sessions(status) WHERE status = '${CashSession.statusOpen}'");
    await db.execute('CREATE INDEX IF NOT EXISTS idx_cobros_caja_id ON cobros(caja_id)');
  }

  /// Products held at the opening of a session, completed with the sold and
  /// final quantities when it closes; see [InventoryStatus] for sessions without
  /// rows.
  Future<void> _createSessionInventoryTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cash_session_inventory (
        session_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        unidad_medida TEXT,
        initial_quantity REAL NOT NULL,
        sold_quantity REAL NOT NULL,
        final_quantity REAL NOT NULL,
        PRIMARY KEY (session_id, product_id)
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sales_caja_id ON sales(caja_id)');
  }

  Future<void> _createTrabajadoresTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS trabajadores (
        id TEXT PRIMARY KEY,
        nombre TEXT NOT NULL,
        ci TEXT,
        cargo TEXT,
        grupo TEXT
      )
    ''');
  }

  // ============ PRODUCTS ============

  /// Replaces the whole catalog (products and workers) atomically with the
  /// server snapshot. Legacy sales are then bound to the new catalog and the
  /// quantities of local sales not yet synced (pending/error) are subtracted,
  /// because the server stock does not include them yet. When the open caja has
  /// its opening inventory pending, this catalog becomes it.
  Future<void> replaceCatalog(
    List<Product> products,
    List<Trabajador> trabajadores,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('products');
      await txn.delete('trabajadores');
      final batch = txn.batch();
      for (final product in products) {
        batch.insert(
          'products',
          product.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final trabajador in trabajadores) {
        batch.insert(
          'trabajadores',
          trabajador.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
      await _repairLegacySales(txn);
      await txn.rawUpdate('''
        UPDATE products
        SET stock = stock - COALESCE((
          SELECT SUM(si.quantity)
          FROM sale_items si
          JOIN sales s ON s.id = si.sale_id
          WHERE si.product_id = products.id AND s.$_unsyncedWhere
        ), 0)
      ''');
      final session = await _openSession(txn);
      if (session?.inventoryStatus == InventoryStatus.pending) {
        await _recordOpeningInventory(txn, session!.id);
      }
    });
  }

  /// Removes the local catalog (used when the device changes almacen). Refused
  /// while the caja is open: its inventory belongs to the current almacen.
  Future<void> clearCatalog() async {
    final db = await database;
    await db.transaction((txn) async {
      if (await _openSession(txn) != null && (await _productsOf(txn)).isNotEmpty) {
        throw const CashSessionException('Cierre la caja antes de cambiar el almacén.');
      }
      await txn.delete('products');
      await txn.delete('trabajadores');
    });
  }

  Future<List<Trabajador>> getTrabajadores() async {
    final db = await database;
    final maps = await db.query('trabajadores', orderBy: 'nombre ASC');
    return maps.map(Trabajador.fromDbMap).toList();
  }

  /// Binds unsynced sales created before the device had a fixed almacen
  /// (they have no almacenFincaProductoId) to the current almacen catalog.
  Future<void> repairLegacySales() async {
    final db = await database;
    await db.transaction(_repairLegacySales);
  }

  /// For each unsynced sale with an item lacking almacenFincaProductoId:
  /// - every item is matched to the local catalog by fincaProductoId; if any
  ///   item has no match the sale is left as is (the backend reports a clear
  ///   error and it is retried after the next catalog download);
  /// - items get the almacen row id and the catalog product id;
  /// - the sale is split into one sale per (fincaProductoId,
  ///   almacenFincaProductoId) group, because the backend applies the header
  ///   product to every item. Splitting is safe: such sales were always
  ///   rejected by the backend, so none of them exists on the server.
  Future<void> _repairLegacySales(Transaction txn) async {
    final saleMaps = await txn.rawQuery('''
      SELECT DISTINCT s.* FROM sales s
      JOIN sale_items si ON si.sale_id = s.id
      WHERE s.$_unsyncedWhere AND si.almacen_finca_producto_id IS NULL
    ''');

    for (final saleMap in saleMaps) {
      final saleId = saleMap['id'] as String;
      final itemMaps = await txn.query(
        'sale_items',
        where: 'sale_id = ?',
        whereArgs: [saleId],
      );

      final resolved = <String, Map<String, Object?>>{};
      for (final item in itemMaps) {
        final fincaProductoId = item['finca_producto_id'] ?? item['product_id'];
        final matches = await txn.query(
          'products',
          where: 'finca_producto_id = ?',
          whereArgs: [fincaProductoId],
          limit: 1,
        );
        if (matches.isEmpty) break;
        resolved[item['id'] as String] = matches.first;
      }
      if (resolved.length != itemMaps.length) continue;

      final groups = <String, List<Map<String, dynamic>>>{};
      for (final item in itemMaps) {
        final key = resolved[item['id'] as String]!['id'] as String;
        groups.putIfAbsent(key, () => []).add(item);
      }

      var first = true;
      for (final groupItems in groups.values) {
        final product = resolved[groupItems.first['id'] as String]!;
        final targetSaleId = first ? saleId : const Uuid().v4();
        final header = {
          'finca_producto_id': product['finca_producto_id'],
          'almacen_finca_producto_id': product['almacen_finca_producto_id'],
        };
        if (first) {
          await txn.update('sales', header, where: 'id = ?', whereArgs: [saleId]);
        } else {
          await txn.insert('sales', {
            ...saleMap,
            ...header,
            'id': targetSaleId,
          });
        }
        for (final item in groupItems) {
          await txn.update(
            'sale_items',
            {
              'sale_id': targetSaleId,
              'product_id': product['id'],
              'finca_producto_id': product['finca_producto_id'],
              'almacen_finca_producto_id': product['almacen_finca_producto_id'],
            },
            where: 'id = ?',
            whereArgs: [item['id']],
          );
        }
        first = false;
      }
    }
  }

  Future<List<Product>> getProducts() async => _productsOf(await database);

  Future<List<Product>> _productsOf(DatabaseExecutor db) async {
    final List<Map<String, dynamic>> maps = await db.query(
      'products',
      orderBy: 'name ASC',
    );
    return maps.map((map) => Product.fromDbMap(map)).toList();
  }

  Future<List<Product>> searchProducts(String query) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'products',
      where: 'name LIKE ? OR code LIKE ?',
      whereArgs: ['%$query%', '%$query%'],
      orderBy: 'name ASC',
    );
    return maps.map((map) => Product.fromDbMap(map)).toList();
  }

  Future<Product?> getProductById(String id) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'products',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) return null;
    return Product.fromDbMap(maps.first);
  }

  // ============ SALES ============

  /// Persists the sales, their [cobro] (payment of the whole checkout) and
  /// decrements local stock in a single transaction. Everything is linked
  /// to the open cash session; without one the sale is refused. The session may
  /// be from the day before when the payment crossed midnight.
  Future<void> insertSales(List<Sale> sales, {Cobro? cobro}) async {
    final db = await database;
    await db.transaction((txn) async {
      final session = await _openSession(txn);
      if (session == null) {
        throw const CashSessionException('Abra la caja para comenzar a vender.');
      }
      final now = DateTime.now().toIso8601String();
      if (cobro != null) {
        await txn.insert(
          'cobros',
          {...cobro.toDbMap(), 'caja_id': session.id},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final sale in sales) {
        await txn.insert('sales', {...sale.toDbMap(), 'caja_id': session.id});
        for (final item in sale.items) {
          await txn.insert('sale_items', item.toDbMap());
          await txn.rawUpdate(
            'UPDATE products SET stock = stock - ?, updated_at = ? WHERE id = ?',
            [item.quantity, now, item.productId],
          );
        }
      }
    });
  }

  /// Sales to upload: pending and previously failed ones.
  Future<List<Sale>> getPendingSales() async {
    final db = await database;
    final List<Map<String, dynamic>> saleMaps = await db.query(
      'sales',
      where: _unsyncedWhere,
      orderBy: 'created_at ASC',
    );

    final sales = <Sale>[];
    for (final saleMap in saleMaps) {
      final itemMaps = await db.query(
        'sale_items',
        where: 'sale_id = ?',
        whereArgs: [saleMap['id']],
      );
      final items = itemMaps.map((m) => SaleItem.fromDbMap(m)).toList();
      sales.add(Sale.fromDbMap(saleMap, items: items, cobro: await _cobroOf(db, saleMap)));
    }

    return sales;
  }

  /// Cobro referenced by a sale row, or null.
  Future<Cobro?> _cobroOf(DatabaseExecutor db, Map<String, dynamic> saleMap) async {
    final cobroId = saleMap['cobro_id'] as String?;
    if (cobroId == null) return null;
    final rows = await db.query('cobros', where: 'id = ?', whereArgs: [cobroId], limit: 1);
    return rows.isEmpty ? null : Cobro.fromDbMap(rows.first);
  }

  Future<List<Sale>> getAllSales() async {
    final db = await database;
    final List<Map<String, dynamic>> saleMaps = await db.query(
      'sales',
      orderBy: 'created_at DESC',
    );

    final sales = <Sale>[];
    for (final saleMap in saleMaps) {
      final itemMaps = await db.query(
        'sale_items',
        where: 'sale_id = ?',
        whereArgs: [saleMap['id']],
      );
      final items = itemMaps.map((m) => SaleItem.fromDbMap(m)).toList();
      sales.add(Sale.fromDbMap(saleMap, items: items));
    }

    return sales;
  }

  Future<List<Sale>> getSalesToday() async {
    final report = await getSalesReport(DayRange.today());
    return report.map((entry) => entry.sale).toList();
  }

  Future<void> updateSaleStatus(String saleId, SyncStatus status, {String? error}) async {
    final db = await database;
    await db.update(
      'sales',
      {
        'sync_status': status.dbValue,
        'sync_error': error,
      },
      where: 'id = ?',
      whereArgs: [saleId],
    );
  }

  /// Refused when the sale belongs to the open cash session: its closing would
  /// no longer match.
  Future<void> deleteSale(String saleId) async {
    final db = await database;
    await db.transaction((txn) async {
      final inOpenSession = await txn.rawQuery('''
        SELECT 1 FROM sales s
        JOIN cash_sessions cs ON cs.id = s.caja_id
        WHERE s.id = ? AND cs.status = ?
      ''', [saleId, CashSession.statusOpen]);
      if (inOpenSession.isNotEmpty) {
        throw const CashSessionException('No se puede eliminar una venta de la caja abierta');
      }
      await txn.delete('sale_items', where: 'sale_id = ?', whereArgs: [saleId]);
      await txn.delete('sales', where: 'id = ?', whereArgs: [saleId]);
    });
  }

  Future<int> getPendingSalesCount() async {
    final db = await database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM sales WHERE $_unsyncedWhere',
    );
    return result.first['count'] as int;
  }

  // ============ CASH SESSIONS ============

  Future<CashSession?> _openSession(DatabaseExecutor db) async {
    final rows = await db.query(
      'cash_sessions',
      where: 'status = ?',
      whereArgs: [CashSession.statusOpen],
      limit: 1,
    );
    return rows.isEmpty ? null : CashSession.fromDbMap(rows.first);
  }

  Future<CashExpectation> _expectationOf(DatabaseExecutor db, CashSession session) async {
    final rows = await db.query('cobros', where: 'caja_id = ?', whereArgs: [session.id]);
    return CashExpectation.of(session, rows.map(Cobro.fromDbMap));
  }

  Future<CashSession?> getOpenCashSession() async => _openSession(await database);

  /// What the drawer of the open [session] must contain right now.
  Future<CashExpectation> getCashExpectation(CashSession session) async =>
      _expectationOf(await database, session);

  /// Opens [session] and stores the inventory held at that moment; without a
  /// local catalog it stays pending until the first download. Fails when
  /// another session is still open.
  Future<void> openCashSession(CashSession session) async {
    final db = await database;
    await db.transaction((txn) async {
      if (await _openSession(txn) != null) {
        throw const CashSessionException('Ya hay una caja abierta. Ciérrela antes de abrir otra.');
      }
      await txn.insert(
          'cash_sessions', {...session.toDbMap(), 'inventory_status': InventoryStatus.pending.name});
      if ((await txn.query('products', limit: 1)).isNotEmpty) {
        await _recordOpeningInventory(txn, session.id);
      }
    });
  }

  /// Stores the local catalog as the opening inventory of the session.
  Future<void> _recordOpeningInventory(Transaction txn, String sessionId) async {
    final products = await _productsOf(txn);
    await _saveInventory(txn, sessionId, products.map(InventoryLine.opening));
    await txn.update('cash_sessions', {'inventory_status': InventoryStatus.recorded.name},
        where: 'id = ?', whereArgs: [sessionId]);
  }

  Future<void> _saveInventory(Transaction txn, String sessionId, Iterable<InventoryLine> lines) async {
    final batch = txn.batch();
    for (final line in lines) {
      batch.insert('cash_session_inventory', line.toDbMap(sessionId),
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  /// Inventory of a session, sorted by name: live while it is open, as stored
  /// once closed. Null when its opening inventory is not known.
  Future<List<InventoryLine>?> getSessionInventory(String sessionId) async {
    final db = await database;
    return db.transaction((txn) => _inventoryOf(txn, sessionId));
  }

  Future<List<InventoryLine>?> _inventoryOf(Transaction txn, String sessionId) async {
    final sessions = await txn.query('cash_sessions', where: 'id = ?', whereArgs: [sessionId]);
    if (sessions.isEmpty) return null;
    final session = CashSession.fromDbMap(sessions.first);
    if (session.inventoryStatus != InventoryStatus.recorded) return null;
    final rows =
        await txn.query('cash_session_inventory', where: 'session_id = ?', whereArgs: [sessionId]);
    final snapshot = rows.map(InventoryLine.fromDbMap).toList();
    if (!session.isOpen) return InventoryLine.sorted(snapshot);

    final soldRows = await txn.rawQuery('''
      SELECT si.product_id, MAX(si.product_code) AS code, MAX(si.product_name) AS name,
             MAX(si.unidad_medida) AS unidad_medida, 0 AS initial_quantity,
             SUM(si.quantity) AS sold_quantity, 0 AS final_quantity
      FROM sale_items si
      JOIN sales s ON s.id = si.sale_id
      WHERE s.caja_id = ?
      GROUP BY si.product_id
    ''', [sessionId]);
    return InventoryLine.merge(
      snapshot: snapshot,
      sold: soldRows.map(InventoryLine.fromDbMap).toList(),
      products: await _productsOf(txn),
    );
  }

  /// Closes the session with the counted cash. The expectation is recomputed
  /// here, inside the transaction, and stored as the closing snapshot together
  /// with the final inventory. A difference in the total requires [notes].
  /// The [handover] is taken from the counted cash, after the comparison.
  Future<CashSession> closeCashSession({
    required String id,
    required Map<int, int> countedBills,
    required double countedCoins,
    required DateTime closedAt,
    required String closedBy,
    String? notes,
    CashHandover? handover,
  }) async {
    final problem = handover?.problem(countedBills: countedBills, countedCoins: countedCoins);
    if (problem != null) throw CashSessionException(problem);
    final db = await database;
    return db.transaction((txn) async {
      final session = await _openSession(txn);
      if (session == null || session.id != id) {
        throw const CashSessionException('Esta caja ya está cerrada.');
      }
      final trimmed = notes?.trim() ?? '';
      final closed = session.close(
        expectation: await _expectationOf(txn, session),
        countedBills: countedBills,
        countedCoins: countedCoins,
        closedAt: closedAt,
        closedBy: closedBy,
        notes: trimmed.isEmpty ? null : trimmed,
        handover: handover,
      );
      if (toCents(closed.difference!) != 0 && closed.notes == null) {
        throw const CashSessionException('La caja no cuadra: escriba una observación para cerrarla.');
      }
      final inventory = await _inventoryOf(txn, id);
      if (inventory != null) await _saveInventory(txn, id, inventory);
      await txn.update('cash_sessions', closed.toDbMap(), where: 'id = ?', whereArgs: [id]);
      return closed;
    });
  }

  /// Closed sessions, newest first.
  Future<List<CashSession>> getClosedCashSessions({int? limit}) async {
    final db = await database;
    final rows = await db.query(
      'cash_sessions',
      where: 'status = ?',
      whereArgs: [CashSession.statusClosed],
      orderBy: 'closed_at DESC',
      limit: limit,
    );
    return rows.map(CashSession.fromDbMap).toList();
  }

  // ============ TEST TOOLS ============

  /// The open caja and the ones opened on the day of [now].
  static const String _testSessions =
      "SELECT id FROM cash_sessions WHERE status = '${CashSession.statusOpen}' "
      'OR (opened_at >= ? AND opened_at < ?)';

  /// Sales of the day plus every sale of those cajas.
  static const String _testSales =
      '((created_at >= ? AND created_at < ?) OR caja_id IN ($_testSessions))';

  /// What [resetTestDay] would delete; [synced] sales stay on the server.
  Future<({int sales, int synced, int sessions})> getTestDayCounts({DateTime? now}) async {
    final db = await database;
    final day = _rangeArgs(DayRange.today(now));
    final sales = (await db.rawQuery(
            "SELECT COUNT(*) AS total, COALESCE(SUM(sync_status = 'synced'), 0) AS synced "
            'FROM sales WHERE $_testSales',
            [...day, ...day]))
        .single;
    final sessions = await db.rawQuery(_testSessions, day);
    return (sales: sales['total'] as int, synced: sales['synced'] as int, sessions: sessions.length);
  }

  /// Only for test builds: deletes the sales of the day and its cajas, even an
  /// open one. The stock of unsynced sales goes back to the products; synced
  /// ones were already deducted by the server, which is never changed.
  Future<void> resetTestDay({DateTime? now}) async {
    final db = await database;
    final day = _rangeArgs(DayRange.today(now));
    final args = [...day, ...day];
    await db.transaction((txn) async {
      final sold = await txn.rawQuery(
          'SELECT product_id, SUM(quantity) AS quantity FROM sale_items '
          'WHERE sale_id IN (SELECT id FROM sales WHERE $_testSales AND $_unsyncedWhere) GROUP BY product_id',
          args);
      for (final row in sold) {
        await txn.rawUpdate(
            'UPDATE products SET stock = stock + ? WHERE id = ?', [row['quantity'], row['product_id']]);
      }
      await txn.rawDelete('DELETE FROM sale_items WHERE sale_id IN (SELECT id FROM sales WHERE $_testSales)', args);
      await txn.rawDelete('DELETE FROM sales WHERE $_testSales', args);
      await txn.rawDelete('DELETE FROM cobros WHERE id NOT IN '
          '(SELECT cobro_id FROM sales WHERE cobro_id IS NOT NULL) '
          'AND ((created_at >= ? AND created_at < ?) OR caja_id IN ($_testSessions))', args);
      await txn.rawDelete('DELETE FROM cash_session_inventory WHERE session_id IN ($_testSessions)', day);
      await txn.rawDelete('DELETE FROM cash_sessions WHERE id IN ($_testSessions)', day);
    });
  }

  // ============ SYNC LOG ============

  Future<void> logSync({
    required int totalSales,
    required int syncedSales,
    required int failedSales,
    required String status,
  }) async {
    final db = await database;
    await db.insert('sync_log', {
      'sync_date': DateTime.now().toIso8601String(),
      'total_sales': totalSales,
      'synced_sales': syncedSales,
      'failed_sales': failedSales,
      'status': status,
    });
  }

  // ============ STATS / REPORTS ============
  //
  // created_at is stored as a local ISO-8601 string without offset
  // (DateTime.now().toIso8601String(), e.g. 2026-12-21T23:59:59.123456).
  // The bounds are written as 'yyyy-MM-ddTHH:mm:ss' with no fraction, so the
  // text comparison is chronological whether or not the stored value has a
  // fraction: 23:59:59.999 of the last day is < next-day 00:00:00, and the
  // next day's 00:00:00(.000) is >= that bound and therefore excluded.

  static const String _rangeWhere = 's.created_at >= ? AND s.created_at < ?';

  static List<String> _rangeArgs(DayRange range) =>
      [_isoSeconds(range.start), _isoSeconds(range.endExclusive)];

  static String _isoSeconds(DateTime localTime) =>
      localTime.toIso8601String().substring(0, 19);

  /// Amount of every sale, so sales are counted once even with many items.
  static const String _saleAmounts = '''
    LEFT JOIN (
      SELECT sale_id, SUM(quantity * price) AS amount
      FROM sale_items
      GROUP BY sale_id
    ) t ON t.sale_id = s.id
  ''';

  /// Cost columns of a line aggregate. Lines without cost (NULL) are left out
  /// of the cost and of its sale base; they are never counted as cost 0.
  static const String _costColumns = '''
    COALESCE(SUM(CASE WHEN si.cost IS NOT NULL THEN si.quantity * si.price END), 0) AS costed_amount,
    SUM(si.quantity * si.cost) AS total_cost,
    COALESCE(SUM(CASE WHEN si.cost IS NOT NULL THEN 1 ELSE 0 END), 0) AS costed_lines,
    COALESCE(SUM(CASE WHEN si.cost IS NULL THEN 1 ELSE 0 END), 0) AS uncosted_lines
  ''';

  /// Number of sales, total amount, unsynced (pending + error) sales and the
  /// cost comparison of the lines that have a cost.
  Future<SalesSummary> getSalesSummary(DayRange range) async {
    final db = await database;
    final row = (await db.rawQuery('''
      SELECT COUNT(*) AS sales_count,
             COALESCE(SUM(t.amount), 0) AS total_amount,
             COALESCE(SUM(CASE WHEN s.$_unsyncedWhere THEN 1 ELSE 0 END), 0) AS unsynced_count
      FROM sales s
      $_saleAmounts
      WHERE $_rangeWhere
    ''', _rangeArgs(range))).first;

    final costRow = (await db.rawQuery('''
      SELECT $_costColumns,
             COUNT(DISTINCT CASE WHEN si.cost IS NULL THEN si.product_id END) AS uncosted_products
      FROM sales s
      JOIN sale_items si ON s.id = si.sale_id
      WHERE $_rangeWhere
    ''', _rangeArgs(range))).first;

    return SalesSummary(
      salesCount: row['sales_count'] as int,
      totalAmount: (row['total_amount'] as num).toDouble(),
      unsyncedCount: row['unsynced_count'] as int,
      costedAmount: (costRow['costed_amount'] as num).toDouble(),
      costAmount: (costRow['total_cost'] as num? ?? 0).toDouble(),
      costedLines: costRow['costed_lines'] as int,
      uncostedProducts: costRow['uncosted_products'] as int,
    );
  }

  /// Count and amount per destino, highest amount first.
  Future<List<DestinoTotal>> getDestinoTotals(DayRange range) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT s.destino AS destino,
             COUNT(*) AS sales_count,
             COALESCE(SUM(t.amount), 0) AS total_amount
      FROM sales s
      $_saleAmounts
      WHERE $_rangeWhere
      GROUP BY s.destino
      ORDER BY total_amount DESC
    ''', _rangeArgs(range));

    return rows
        .map((row) => DestinoTotal(
              destino: DestinoSalida.fromString(row['destino'] as String),
              salesCount: row['sales_count'] as int,
              totalAmount: (row['total_amount'] as num).toDouble(),
            ))
        .toList();
  }

  /// Count and amount of the sales per payment method: Efectivo, Transferencia
  /// and "Sin forma de pago" (no cobro), always in that order. Amounts are the
  /// sales' own amounts, so a split checkout adds up per sale.
  Future<List<PaymentMethodTotal>> getPaymentMethodTotals(DayRange range) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT c.forma_pago AS forma_pago,
             COUNT(*) AS sales_count,
             COALESCE(SUM(t.amount), 0) AS total_amount
      FROM sales s
      $_saleAmounts
      LEFT JOIN cobros c ON c.id = s.cobro_id
      WHERE $_rangeWhere
      GROUP BY c.forma_pago
    ''', _rangeArgs(range));

    final byMethod = {
      for (final row in rows) FormaPago.fromApi(row['forma_pago'] as String?): row,
    };
    return [...FormaPago.values, null].map((forma) {
      final row = byMethod[forma];
      return PaymentMethodTotal(
        formaPago: forma,
        salesCount: row?['sales_count'] as int? ?? 0,
        totalAmount: (row?['total_amount'] as num? ?? 0).toDouble(),
      );
    }).toList();
  }

  /// Quantity and amount per product sold, highest quantity first, with
  /// costed_amount (sale of the lines with cost), total_cost (NULL when no line
  /// of the product has a cost) and uncosted_lines.
  Future<List<Map<String, dynamic>>> getProductSummary(DayRange range) async {
    final db = await database;
    return db.rawQuery('''
      SELECT
        si.product_id,
        si.product_name,
        si.unidad_medida,
        SUM(si.quantity) as total_quantity,
        SUM(si.quantity * si.price) as total_amount,
        $_costColumns
      FROM sales s
      JOIN sale_items si ON s.id = si.sale_id
      WHERE $_rangeWhere
      GROUP BY si.product_id, si.product_name, si.unidad_medida
      ORDER BY total_quantity DESC
    ''', _rangeArgs(range));
  }

  /// Sales of the range (newest first) with their items and worker names.
  /// Workers not in the local cache are shown by id.
  Future<List<SalesReportEntry>> getSalesReport(DayRange range) async {
    final db = await database;
    final saleMaps = await db.rawQuery('''
      SELECT s.* FROM sales s
      WHERE $_rangeWhere
      ORDER BY s.created_at DESC
    ''', _rangeArgs(range));

    final itemRows = await db.rawQuery('''
      SELECT si.*, w.nombre AS trabajador_nombre
      FROM sale_items si
      JOIN sales s ON s.id = si.sale_id
      LEFT JOIN trabajadores w ON w.id = si.trabajador_id
      WHERE $_rangeWhere
      ORDER BY si.rowid
    ''', _rangeArgs(range));

    final cobroRows = await db.rawQuery('''
      SELECT DISTINCT c.* FROM cobros c
      JOIN sales s ON s.cobro_id = c.id
      WHERE $_rangeWhere
    ''', _rangeArgs(range));
    final cobros = {for (final row in cobroRows) row['id'] as String: Cobro.fromDbMap(row)};

    final itemsBySale = <String, List<SaleItem>>{};
    final workerNames = <String, String>{};
    for (final row in itemRows) {
      itemsBySale.putIfAbsent(row['sale_id'] as String, () => []).add(SaleItem.fromDbMap(row));
      final trabajadorId = row['trabajador_id'] as String?;
      if (trabajadorId != null) {
        workerNames[trabajadorId] = row['trabajador_nombre'] as String? ?? trabajadorId;
      }
    }

    return saleMaps.map((saleMap) {
      final items = itemsBySale[saleMap['id']] ?? [];
      final names = {
        for (final item in items)
          if (item.trabajadorId != null) item.trabajadorId!: workerNames[item.trabajadorId]!,
      };
      return SalesReportEntry(
        sale: Sale.fromDbMap(saleMap, items: items, cobro: cobros[saleMap['cobro_id']]),
        workerNames: names,
      );
    }).toList();
  }

  /// Today's stats for the home and sync screens; 'pendingSync' counts every
  /// unsynced sale, not only today's.
  Future<Map<String, dynamic>> getTodayStats() async {
    final summary = await getSalesSummary(DayRange.today());
    return {
      'salesCount': summary.salesCount,
      'totalAmount': summary.totalAmount,
      'pendingSync': await getPendingSalesCount(),
    };
  }

  /// Product summary for today's sales (quantity per product).
  Future<List<Map<String, dynamic>>> getTodayProductSummary() {
    return getProductSummary(DayRange.today());
  }

  // ============ CLEANUP ============

  /// Removes uploaded sales, except those of the open cash session: its
  /// closing is computed from its sales and cobros.
  Future<void> clearSyncedSales() async {
    final db = await database;
    await db.transaction((txn) async {
      final openId = (await _openSession(txn))?.id ?? '';
      const removable = "sync_status = 'synced' AND (caja_id IS NULL OR caja_id <> ?)";
      await txn.rawDelete(
          'DELETE FROM sale_items WHERE sale_id IN (SELECT id FROM sales WHERE $removable)', [openId]);
      await txn.delete('sales', where: removable, whereArgs: [openId]);
      await txn.rawDelete('DELETE FROM cobros WHERE id NOT IN '
          '(SELECT cobro_id FROM sales WHERE cobro_id IS NOT NULL) '
          'AND (caja_id IS NULL OR caja_id <> ?)', [openId]);
    });
  }

  /// Refused while a cash session is open, so its balance is never lost.
  Future<void> clearAllData() async {
    final db = await database;
    await db.transaction((txn) async {
      if (await _openSession(txn) != null) {
        throw const CashSessionException('Cierre la caja antes de borrar los datos.');
      }
      await txn.delete('cash_sessions');
      await txn.delete('cash_session_inventory');
      await txn.delete('sale_items');
      await txn.delete('sales');
      await txn.delete('cobros');
      await txn.delete('products');
      await txn.delete('sync_log');
    });
  }
}
