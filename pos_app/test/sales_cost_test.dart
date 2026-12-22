import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/providers/cart_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/caja.dart';

final _db = DatabaseService();
final _dec20 = DateTime(2026, 12, 20, 10);
final _range = DayRange(_dec20, _dec20);

/// (product, quantity, price, cost)
Sale _sale(List<(String, double, double, double?)> items) {
  final sale = Sale(destino: DestinoSalida.poblacion, createdAt: _dec20);
  return sale.copyWith(items: [
    for (final (product, qty, price, cost) in items)
      SaleItem(
        saleId: sale.id,
        productId: product,
        productCode: product.toUpperCase(),
        productName: 'Producto $product',
        unidadMedida: 'KG',
        quantity: qty,
        price: price,
        cost: cost,
      ),
  ]);
}

/// Schema of the POS database at version 2 (before cost columns).
Future<void> _createV2Schema(Database db) async {
  await db.execute('''
    CREATE TABLE products (
      id TEXT PRIMARY KEY, code TEXT NOT NULL, name TEXT NOT NULL, price REAL NOT NULL,
      price_trabajador REAL DEFAULT 0, price_comedor REAL DEFAULT 0, unidad_medida TEXT,
      tipo_producto TEXT, stock REAL DEFAULT 0, finca_producto_id TEXT,
      almacen_finca_producto_id TEXT, updated_at TEXT DEFAULT CURRENT_TIMESTAMP)
  ''');
  await db.execute('''
    CREATE TABLE sales (
      id TEXT PRIMARY KEY, destino TEXT NOT NULL, finca_producto_id TEXT,
      almacen_finca_producto_id TEXT, observaciones TEXT, created_at TEXT NOT NULL,
      sync_status TEXT DEFAULT 'pending', sync_error TEXT)
  ''');
  await db.execute('''
    CREATE TABLE sale_items (
      id TEXT PRIMARY KEY, sale_id TEXT NOT NULL, product_id TEXT NOT NULL,
      finca_producto_id TEXT, almacen_finca_producto_id TEXT, product_code TEXT NOT NULL,
      product_name TEXT NOT NULL, unidad_medida TEXT, quantity REAL NOT NULL, price REAL NOT NULL,
      trabajador_id TEXT, pagado INTEGER DEFAULT 0,
      FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE CASCADE)
  ''');
  await db.execute('''
    CREATE TABLE sync_log (
      id INTEGER PRIMARY KEY AUTOINCREMENT, sync_date TEXT NOT NULL, total_sales INTEGER NOT NULL,
      synced_sales INTEGER NOT NULL, failed_sales INTEGER NOT NULL, status TEXT NOT NULL)
  ''');
  await db.execute(
      'CREATE TABLE trabajadores (id TEXT PRIMARY KEY, nombre TEXT NOT NULL, ci TEXT, cargo TEXT, grupo TEXT)');
}

void main() {
  sqfliteFfiInit();

  group('cost aggregation', () {
    setUp(() async {
      await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
      await openTestCaja();
    });

    test('summary aggregates sale, cost, utility and margin', () async {
      await _db.insertSales([
        _sale([('p1', 2, 10, 6), ('p2', 1, 5, 2)]),
        _sale([('p1', 1, 10, 7)]),
      ]);

      final summary = await _db.getSalesSummary(_range);

      expect(summary.totalAmount, 35);
      expect(summary.costedAmount, 35);
      expect(summary.costAmount, 21);
      expect(summary.utility, 14);
      expect(summary.marginPercent, closeTo(40, 1e-9));
      expect(summary.uncostedProducts, 0);
    });

    test('lines without cost are excluded from cost, utility and margin and counted', () async {
      await _db.insertSales([
        _sale([('p1', 2, 10, 6), ('p2', 4, 5, null)]),
        _sale([('p3', 1, 3, null), ('p2', 1, 5, null)]),
      ]);

      final summary = await _db.getSalesSummary(_range);

      // Venta keeps every line.
      expect(summary.totalAmount, 48);
      // Cost, utility and margin only over the costed line (2 x 10, cost 2 x 6).
      expect(summary.costedAmount, 20);
      expect(summary.costAmount, 12);
      expect(summary.utility, 8);
      expect(summary.marginPercent, closeTo(40, 1e-9));
      // p2 and p3 have no cost (counted once per product).
      expect(summary.uncostedProducts, 2);
    });

    test('no line with cost: no utility and no margin (no division by zero)', () async {
      await _db.insertSales([
        _sale([('p1', 2, 10, null), ('p2', 1, 5, null)]),
      ]);

      final summary = await _db.getSalesSummary(_range);

      expect(summary.totalAmount, 25);
      expect(summary.hasCost, isFalse);
      expect(summary.costAmount, 0);
      expect(summary.utility, isNull);
      expect(summary.marginPercent, isNull);
      expect(summary.uncostedProducts, 2);
    });

    test('a zero cost is a real cost, not a missing one', () async {
      await _db.insertSales([_sale([('p1', 1, 10, 0)])]);

      final summary = await _db.getSalesSummary(_range);

      expect(summary.hasCost, isTrue);
      expect(summary.utility, 10);
      expect(summary.marginPercent, 100);
      expect(summary.uncostedProducts, 0);
    });

    test('products sold carry sale, cost and utility per product', () async {
      await _db.insertSales([
        _sale([('p1', 2, 10, 6), ('p2', 1, 5, null)]),
        _sale([('p1', 1, 10, null)]),
      ]);

      final products = await _db.getProductSummary(_range);
      final p1 = products.firstWhere((row) => row['product_id'] == 'p1');
      final p2 = products.firstWhere((row) => row['product_id'] == 'p2');

      expect(p1['total_amount'], 30);
      expect(p1['costed_amount'], 20);
      expect(p1['total_cost'], 12);
      expect(p1['uncosted_lines'], 1);
      expect(p2['total_amount'], 5);
      expect(p2['total_cost'], isNull);
      expect(p2['costed_amount'], 0);
      expect(p2['uncosted_lines'], 1);
    });
  });

  group('catalog and checkout', () {
    setUp(() async {
      await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
      await openTestCaja();
    });

    test('stock response cost is cached and copied to the sale item at checkout', () async {
      final withCost = Product.fromAlmacenJson({
        'id': 'afp-1', 'productoCode': 'ARZ', 'productoName': 'Arroz', 'productoPrice': 10,
        'productoPrecioCosto': 6.5, 'stock': 5, 'fincaProductoId': 'fp-1',
      });
      // An old backend does not send the field at all.
      final withoutCost = Product.fromAlmacenJson({
        'id': 'afp-2', 'productoCode': 'FRJ', 'productoName': 'Frijol', 'productoPrice': 8,
        'stock': 5, 'fincaProductoId': 'fp-2',
      });
      await _db.replaceCatalog([withCost, withoutCost], []);

      final cached = await _db.getProducts();
      expect(cached.firstWhere((p) => p.id == 'afp-1').precioCosto, 6.5);
      expect(cached.firstWhere((p) => p.id == 'afp-2').precioCosto, isNull);

      final cart = CartProvider();
      for (final product in cached) {
        cart.addProduct(product, quantity: 1);
      }
      final sales = await cart.checkout();
      final items = {for (final s in sales) for (final i in s.items) i.productId: i};
      expect(items['afp-1']!.cost, 6.5);
      expect(items['afp-2']!.cost, isNull);

      final stored = await _db.getPendingSales();
      final storedItems = {for (final s in stored) for (final i in s.items) i.productId: i};
      expect(storedItems['afp-1']!.cost, 6.5);
      expect(storedItems['afp-2']!.cost, isNull);
    });

    test('the sync payload never sends the cost', () {
      final item = _sale([('p1', 1, 10, 6)]).items.single;
      expect(item.toApiJson().containsKey('cost'), isFalse);
      expect(item.toApiJson().containsKey('costo'), isFalse);
    });
  });

  test('migration from v2 adds the cost columns and keeps existing data', () async {
    final dir = await Directory.systemTemp.createTemp('pos_migration_');
    final path = p.join(dir.path, 'pos_v2.db');
    try {
      final v2 = await databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(version: 2, onCreate: (db, _) => _createV2Schema(db)));
      await v2.insert('products', {'id': 'afp-1', 'code': 'ARZ', 'name': 'Arroz', 'price': 10.0, 'stock': 4.0});
      await v2.insert('sales', {
        'id': 's1', 'destino': 'POBLACION', 'created_at': _dec20.toIso8601String(), 'sync_status': 'pending',
      });
      await v2.insert('sale_items', {
        'id': 'i1', 'sale_id': 's1', 'product_id': 'afp-1', 'product_code': 'ARZ',
        'product_name': 'Arroz', 'quantity': 2.0, 'price': 10.0,
      });
      await v2.insert('trabajadores', {'id': 'w1', 'nombre': 'Juan'});
      await v2.close();

      await _db.openForTesting(databaseFactoryFfi, path);

      final db = await _db.database;
      expect(await db.getVersion(), DatabaseService.schemaVersion);
      final products = await _db.getProducts();
      expect(products.single.name, 'Arroz');
      expect(products.single.stock, 4);
      expect(products.single.precioCosto, isNull);
      final pending = await _db.getPendingSales();
      expect(pending.single.items.single.quantity, 2);
      expect(pending.single.items.single.cost, isNull);
      expect((await _db.getTrabajadores()).single.nombre, 'Juan');

      final summary = await _db.getSalesSummary(_range);
      expect(summary.totalAmount, 20);
      expect(summary.marginPercent, isNull);
      expect(summary.uncostedProducts, 1);

      // New sales with cost work on the migrated database.
      await openTestCaja();
      await _db.insertSales([_sale([('afp-1', 1, 10, 4)])]);
      final after = await _db.getSalesSummary(_range);
      expect(after.costAmount, 4);
      expect(after.utility, 6);
    } finally {
      await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
      await dir.delete(recursive: true);
    }
  });
}
