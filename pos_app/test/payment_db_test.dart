import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/providers/cart_provider.dart';
import 'package:pos_offline/services/api_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_http_adapter.dart';
import 'support/caja.dart';

final _db = DatabaseService();
final _day = DateTime(2026, 12, 20, 10);
final _range = DayRange(_day, _day);

Product _product(String id, String fincaProductoId) => Product(
      id: id,
      code: id.toUpperCase(),
      name: 'Producto $id',
      price: 10,
      stock: 100,
      fincaProductoId: fincaProductoId,
      almacenFincaProductoId: id,
    );

Sale _sale({DestinoSalida destino = DestinoSalida.poblacion, double price = 10, Cobro? cobro}) {
  final sale = Sale(destino: destino, createdAt: _day, cobroId: cobro?.id);
  return sale.copyWith(items: [
    SaleItem(saleId: sale.id, productId: 'p1', productCode: 'P1', productName: 'P1', quantity: 1, price: price),
  ]);
}

/// POS database at version 3 (cost columns, no cobros).
Future<void> _createV3Schema(Database db) async {
  await db.execute('''
    CREATE TABLE products (
      id TEXT PRIMARY KEY, code TEXT NOT NULL, name TEXT NOT NULL, price REAL NOT NULL,
      price_trabajador REAL DEFAULT 0, price_comedor REAL DEFAULT 0, unidad_medida TEXT,
      tipo_producto TEXT, stock REAL DEFAULT 0, finca_producto_id TEXT,
      almacen_finca_producto_id TEXT, updated_at TEXT DEFAULT CURRENT_TIMESTAMP, precio_costo REAL)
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
      trabajador_id TEXT, pagado INTEGER DEFAULT 0, cost REAL,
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

  group('with a fresh database', () {
    late CashSession caja;
    setUp(() async {
      await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
      caja = await openTestCaja();
    });

    test('a split checkout creates one cobro shared by every sale', () async {
      await _db.replaceCatalog([_product('a1', 'fp-1'), _product('a2', 'fp-2')], []);
      final products = await _db.getProducts();
      final cart = CartProvider();
      for (final product in products) {
        cart.addProduct(product, quantity: 2);
      }
      final cobro = Cobro.transfer(total: cart.total, referencia: 'REF-0001');

      final sales = await cart.checkout(cobro: cobro);

      expect(sales, hasLength(2));
      expect(sales.map((s) => s.cobroId).toSet(), {cobro.id});
      final stored = await _db.getPendingSales();
      expect(stored, hasLength(2));
      for (final sale in stored) {
        expect(sale.cobroId, cobro.id);
        expect(sale.cobro!.referencia, 'REF-0001');
        expect(sale.cobro!.total, 40);
      }
      final db = await _db.database;
      expect(await db.query('cobros'), hasLength(1));
    });

    test('a checkout without cobro (Trabajadores) keeps working', () async {
      await _db.replaceCatalog([_product('a1', 'fp-1')], [Trabajador(id: 'w1', nombre: 'Ana')]);
      final cart = CartProvider(enabledDestinos: DestinoSalida.values.toSet())
        ..setDestino(DestinoSalida.trabajadores);
      cart.addProductWithWorker((await _db.getProducts()).single, quantity: 1, trabajadorId: 'w1');

      final sales = await cart.checkout();

      expect(sales.single.cobroId, isNull);
      expect((await _db.getPendingSales()).single.cobro, isNull);
    });

    test('a cobro is only accepted for Población sales', () async {
      await _db.replaceCatalog([_product('a1', 'fp-1')], [Trabajador(id: 'w1', nombre: 'Ana')]);
      final cart = CartProvider(enabledDestinos: DestinoSalida.values.toSet())
        ..setDestino(DestinoSalida.trabajadores);
      cart.addProductWithWorker((await _db.getProducts()).single, quantity: 1, trabajadorId: 'w1');

      await expectLater(cart.checkout(cobro: Cobro.transfer(total: 10, referencia: 'REF1')), throwsArgumentError);
    });

    test('the sync payload carries the cobro of each sale', () async {
      final cash = Cobro.cash(total: 20, cash: const CashCount().withCount(20, 1));
      await _db.insertSales([_sale(cobro: cash), _sale(cobro: cash), _sale(destino: DestinoSalida.trabajadores)],
          cobro: cash);
      final adapter = FakeHttpAdapter((_) => const FakeReply.ok({'synced': 3, 'failed': 0, 'results': []}));
      final api = ApiService()..configure(baseUrl: 'http://pos.test/api');
      api.httpClientAdapter = adapter;

      await api.syncSales(await _db.getPendingSales());

      final sent = (adapter.requests.single.json['sales'] as List).cast<Map<String, dynamic>>();
      final withCobro = sent.where((s) => s['cobro'] != null).toList();
      expect(withCobro, hasLength(2));
      for (final sale in withCobro) {
        expect(sale['cobro'], {
          'id': cash.id,
          'formaPago': 'EFECTIVO',
          'total': 20.0,
          'recibido': 20.0,
          'cambio': 0.0,
          'desglose': {'20': 1},
        });
        // Paid at sale time, but the Caja liquidation flow is unchanged.
        expect((sale['items'] as List).every((i) => i['pagado'] == false), isTrue);
      }
      expect(sent.where((s) => !s.containsKey('cobro')), hasLength(1));
    });

    test('the sync payload carries the change breakdown', () async {
      final cash = Cobro.cash(
        total: 30,
        cash: const CashCount().withCount(50, 1),
        vuelto: const CashCount().withCount(10, 2),
      );
      await _db.insertSales([_sale(cobro: cash, price: 30)], cobro: cash);
      final adapter = FakeHttpAdapter((_) => const FakeReply.ok({'synced': 1, 'failed': 0, 'results': []}));
      final api = ApiService()..configure(baseUrl: 'http://pos.test/api');
      api.httpClientAdapter = adapter;

      await api.syncSales(await _db.getPendingSales());

      final sent = (adapter.requests.single.json['sales'] as List).single as Map<String, dynamic>;
      expect(sent['cobro']['desgloseVuelto'], {'10': 2});
      expect(sent['cobro']['desglose'], {'50': 1});
    });

    test('report totals per payment method', () async {
      final cash = Cobro.cash(total: 30, cash: const CashCount().withCount(50, 1));
      final transfer = Cobro.transfer(total: 15, referencia: 'REF-9');
      await _db.insertSales([_sale(cobro: cash, price: 10), _sale(cobro: cash, price: 20)], cobro: cash);
      await _db.insertSales([_sale(cobro: transfer, price: 15)], cobro: transfer);
      await _db.insertSales([_sale(destino: DestinoSalida.trabajadores, price: 7), _sale(price: 3)]);

      final totals = await _db.getPaymentMethodTotals(_range);
      final byMethod = {for (final t in totals) t.formaPago: t};

      expect(totals.map((t) => t.formaPago), [FormaPago.efectivo, FormaPago.transferencia, null]);
      expect(byMethod[FormaPago.efectivo]!.salesCount, 2);
      expect(byMethod[FormaPago.efectivo]!.totalAmount, 30);
      expect(byMethod[FormaPago.transferencia]!.salesCount, 1);
      expect(byMethod[FormaPago.transferencia]!.totalAmount, 15);
      expect(byMethod[null]!.salesCount, 2);
      expect(byMethod[null]!.totalAmount, 10);
      expect(byMethod[null]!.label, 'Sin forma de pago');
    });

    test('the sales report attaches the cobro to each sale', () async {
      final transfer = Cobro.transfer(total: 10, referencia: 'REF-77');
      await _db.insertSales([_sale(cobro: transfer)], cobro: transfer);

      final entry = (await _db.getSalesReport(_range)).single;

      expect(entry.sale.cobro!.formaPago, FormaPago.transferencia);
      expect(entry.sale.cobro!.referencia, 'REF-77');
    });

    test('clearing synced sales removes cobros no sale references', () async {
      final cobro = Cobro.transfer(total: 10, referencia: 'REF-1');
      final sale = _sale(cobro: cobro);
      await _db.insertSales([sale], cobro: cobro);
      await _db.updateSaleStatus(sale.id, SyncStatus.synced);

      await closeTestCaja(caja.id); // an open caja keeps its sales
      await _db.clearSyncedSales();

      final db = await _db.database;
      expect(await db.query('cobros'), isEmpty);
    });
  });

  test('migration from v3 adds cobros and keeps existing data', () async {
    final dir = await Directory.systemTemp.createTemp('pos_migration_v3_');
    final path = p.join(dir.path, 'pos_v3.db');
    try {
      final v3 = await databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(version: 3, onCreate: (db, _) => _createV3Schema(db)));
      await v3.insert('products',
          {'id': 'p1', 'code': 'P1', 'name': 'Arroz', 'price': 10.0, 'stock': 4.0, 'precio_costo': 6.0});
      await v3.insert('sales', {
        'id': 's1', 'destino': 'POBLACION', 'created_at': _day.toIso8601String(), 'sync_status': 'pending',
      });
      await v3.insert('sale_items', {
        'id': 'i1', 'sale_id': 's1', 'product_id': 'p1', 'product_code': 'P1', 'product_name': 'Arroz',
        'quantity': 2.0, 'price': 10.0, 'cost': 6.0,
      });
      await v3.close();

      await _db.openForTesting(databaseFactoryFfi, path);

      final db = await _db.database;
      expect(await db.getVersion(), DatabaseService.schemaVersion);
      expect((await _db.getProducts()).single.precioCosto, 6);
      final pending = (await _db.getPendingSales()).single;
      expect(pending.cobroId, isNull);
      expect(pending.cobro, isNull);
      expect(pending.items.single.cost, 6);
      final totals = await _db.getPaymentMethodTotals(_range);
      expect(totals.last.salesCount, 1);
      expect(totals.last.totalAmount, 20);

      final cobro = Cobro.transfer(total: 10, referencia: 'REF-1');
      await openTestCaja();
      await _db.insertSales([_sale(cobro: cobro)], cobro: cobro);
      expect((await _db.getPaymentMethodTotals(_range))[1].salesCount, 1);
    } finally {
      await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
      await dir.delete(recursive: true);
    }
  });

  test('migration from v4 adds the change breakdown and keeps cobros', () async {
    final dir = await Directory.systemTemp.createTemp('pos_migration_v4_');
    final path = p.join(dir.path, 'pos_v4.db');
    try {
      final v4 = await databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(
            version: 4,
            onCreate: (db, _) async {
              await _createV3Schema(db);
              await db.execute('ALTER TABLE sales ADD COLUMN cobro_id TEXT');
              await db.execute('''
                CREATE TABLE cobros (
                  id TEXT PRIMARY KEY, forma_pago TEXT NOT NULL, referencia TEXT, total REAL NOT NULL,
                  recibido REAL, cambio REAL, desglose TEXT, created_at TEXT NOT NULL)
              ''');
            },
          ));
      await v4.insert('cobros', {
        'id': 'c1', 'forma_pago': 'EFECTIVO', 'total': 30.0, 'recibido': 50.0, 'cambio': 20.0,
        'desglose': '{"50":1}', 'created_at': _day.toIso8601String(),
      });
      await v4.insert('sales', {
        'id': 's1', 'destino': 'POBLACION', 'created_at': _day.toIso8601String(), 'sync_status': 'pending',
        'cobro_id': 'c1',
      });
      await v4.insert('sale_items', {
        'id': 'i1', 'sale_id': 's1', 'product_id': 'p1', 'product_code': 'P1', 'product_name': 'Arroz',
        'quantity': 3.0, 'price': 10.0,
      });
      await v4.close();

      await _db.openForTesting(databaseFactoryFfi, path);

      final db = await _db.database;
      expect(await db.getVersion(), DatabaseService.schemaVersion);
      final cobro = (await _db.getPendingSales()).single.cobro!;
      expect(cobro.recibido, 50);
      expect(cobro.desglose, {50: 1});
      expect(cobro.desgloseVuelto, isNull);

      final withChange = Cobro.cash(
        total: 10, cash: const CashCount().withCount(20, 1), vuelto: const CashCount().withCount(10, 1));
      await openTestCaja();
      await _db.insertSales([_sale(cobro: withChange)], cobro: withChange);
      final stored = await db.query('cobros', where: 'id = ?', whereArgs: [withChange.id]);
      expect(stored.single['desglose_vuelto'], '{"10":1}');
    } finally {
      await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
      await dir.delete(recursive: true);
    }
  });
}
